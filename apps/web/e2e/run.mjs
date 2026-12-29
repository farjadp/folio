// Real-browser checks against the production build. Needs `npm run build` first.
import assert from "node:assert/strict";
import { AsyncLocalStorage } from "node:async_hooks";
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { createServer } from "node:net";
import { strFromU8, unzipSync, zipSync } from "fflate";
import * as fx from "./fixtures.mjs";

const require = createRequire(import.meta.url);
const { chromium } = require("playwright");
// A free port of our own. With a fixed one, a preview left open from another copy of Folio would be tested instead of this build.
const port = await new Promise((ok) => {
  const probe = createServer().listen(0, "localhost", () => {
    const { port } = probe.address();
    probe.close(() => ok(port));
  });
});
const URL_ = `http://localhost:${port}/`;
const OUT = new URL("./out/", import.meta.url).pathname;
mkdirSync(OUT, { recursive: true });

const server = spawn("npx", ["vite", "preview", "--port", String(port), "--strictPort"], { cwd: new URL("..", import.meta.url).pathname, stdio: "ignore", detached: true });
process.on("exit", () => { try { process.kill(-server.pid); } catch { /* already gone */ } });
for (let i = 0; ; i++) {
  if (await fetch(URL_).then((r) => r.ok, () => false)) break;
  assert.ok(i < 200 && server.exitCode === null, "preview server did not start");
  await new Promise((r) => setTimeout(r, 100));
}
// FOLIO_CHROMIUM: a Chromium that is already here, instead of the build Playwright would download.
const browser = await chromium.launch({ executablePath: process.env.FOLIO_CHROMIUM });
console.log("Chromium", browser.version());
const pdf = await fx.pdfs(browser);
const F = {
  fa: { name: "persian.epub", mimeType: "application/epub+zip", buffer: fx.persianEpub() },
  en: { name: "english.epub", mimeType: "application/epub+zip", buffer: fx.englishEpub() },
  hostile: { name: "hostile.epub", mimeType: "application/epub+zip", buffer: fx.hostileEpub() },
  drm: { name: "drm.epub", mimeType: "application/epub+zip", buffer: fx.drmEpub() },
  pdfEn: { name: "margins.pdf", mimeType: "application/pdf", buffer: pdf.english },
  pdfFa: { name: "hashiye.pdf", mimeType: "application/pdf", buffer: pdf.persian },
  ligature: { name: "ligature.pdf", mimeType: "application/pdf", buffer: fx.ligaturePdf() },
  scan: { name: "scan.pdf", mimeType: "application/pdf", buffer: pdf.scanned },
  broken: { name: "broken.pdf", mimeType: "application/pdf", buffer: Buffer.from("%PDF-1.7 not really") },
  brokenEpub: { name: "broken.epub", mimeType: "application/epub+zip", buffer: Buffer.from("PK\x03\x04 nope") },
  text: { name: "a.txt", mimeType: "text/plain", buffer: Buffer.from("hello") },
};

// Each test has its own browser profile, so tests run side by side. The store knows which contexts belong to which test.
const own = new AsyncLocalStorage();
async function open(options = {}) {
  const context = await browser.newContext({ viewport: { width: 1180, height: 820 }, acceptDownloads: true, ...options });
  context.setDefaultTimeout(8000);
  own.getStore().push(context);
  const page = await context.newPage();
  page.problems = [];
  page.outside = [];
  page.on("pageerror", (e) => page.problems.push(String(e)));
  page.on("console", (m) => m.type() === "error" && page.problems.push(m.text()));
  page.on("request", (r) => /^https?:/.test(r.url()) && !r.url().startsWith(URL_) && page.outside.push(r.url()));
  await page.goto(URL_);
  return page;
}
const add = async (page, ...files) => {
  for (const f of files) {
    await page.getByTestId("import").setInputFiles(f);
    await page.getByRole("button", { name: "افزودن کتاب" }).waitFor();
    await page.locator(".toast").last().waitFor();
  }
};
const read = async (page, title) => {
  await page.goto(URL_ + "#/");
  await page.getByRole("button", { name: `خواندن ${title}` }).click();
  await page.locator(".reader-foot").waitFor();
  await page.waitForFunction(() => {
    const e = document.querySelector("[data-testid=epub]");
    return e ? e.children.length && e.style.visibility !== "hidden" : document.querySelector(".sheet canvas") && document.querySelector(".textLayer");
  });
  await page.waitForTimeout(250);
};
/** Selects text the way a reader does: with the mouse. */
const select = async (page, words, root) => {
  const box = await page.evaluate(([words, root]) => {
    const w = document.createTreeWalker(document.querySelector(root), NodeFilter.SHOW_TEXT);
    while (w.nextNode()) {
      const i = w.currentNode.data.indexOf(words);
      if (i < 0) continue;
      const r = document.createRange();
      r.setStart(w.currentNode, i);
      r.setEnd(w.currentNode, i + words.length);
      const b = r.getClientRects()[0];
      return { l: b.left, r: b.right, y: b.top + b.height / 2, rtl: getComputedStyle(w.currentNode.parentElement).direction === "rtl" };
    }
  }, [words, root]);
  assert.ok(box, `text not on page: ${words}`);
  await page.mouse.move(box.rtl ? box.r - 1 : box.l + 1, box.y);
  await page.mouse.down();
  await page.mouse.move((box.l + box.r) / 2, box.y, { steps: 4 });
  await page.mouse.move(box.rtl ? box.l + 1 : box.r - 1, box.y, { steps: 4 });
  await page.mouse.up();
  await page.locator(".selection-bar").waitFor();
  return box;
};
const rows = (page, store) =>
  page.evaluate((s) => new Promise((ok, no) => {
    const r = indexedDB.open("folio");
    const stuck = setTimeout(() => no(new Error(`IndexedDB did not answer for ${s}: ${r.readyState}`)), 8000);
    r.onerror = () => no(r.error);
    // The app has not made its database yet. Opening it here would create an empty one, so back out.
    r.onupgradeneeded = () => { r.transaction.abort(); clearTimeout(stuck); ok([]); };
    r.onsuccess = () => {
      try {
        const q = r.result.transaction(s).objectStore(s).getAll();
        q.onsuccess = () => { clearTimeout(stuck); r.result.close(); ok(q.result); };
        q.onerror = () => no(q.error);
      } catch (e) {
        no(e);
      }
    };
  }), store);
const foot = (page) => page.locator(".reader-foot").innerText();
const button = (page, name) => page.getByRole("button", { name, exact: true });
const clean = (page) => {
  assert.deepEqual(page.problems, [], "console or page errors");
  assert.deepEqual(page.outside, [], "requests outside the app");
};

const results = [];
const queue = [];
const only = process.argv[2];
/** Playwright does not time these waits itself. Name the one that got stuck. */
const within = (promise, what) => {
  let timer;
  return Promise.race([promise, new Promise((_, no) => { timer = setTimeout(() => no(new Error(`stuck: ${what}`)), 10_000); })]).finally(() => clearTimeout(timer));
};
// node e2e/run.mjs Backup 20   runs one test many times, to catch a flaky one.
const times = Number(process.argv[3] ?? 1);
const test = (name, run) => { if (!only || name.includes(only)) for (let i = 0; i < times; i++) queue.push([name, run]); };
async function worker() {
  for (let next = queue.shift(); next; next = queue.shift()) {
    const [name, run] = next;
    const contexts = [];
    let timer;
    const limit = new Promise((_, no) => (timer = setTimeout(() => no(new Error("test took over 60 s")), 60_000)));
    try {
      await Promise.race([own.run(contexts, run), limit]);
      results.push([true, name]);
      console.log("ok   ", name);
    } catch (e) {
      results.push([false, name]);
      console.log("FAIL ", name, "\n", e.stack ?? e);
      await contexts.at(-1)?.pages()[0]?.screenshot({ path: `${OUT}fail-${results.length}.png`, timeout: 3000 }).catch(() => undefined);
    }
    clearTimeout(timer);
    for (const c of contexts) await c.close();
  }
}

test("EPUB fa: import, turn right-to-left, resume after reload", async () => {
  const page = await open();
  await add(page, F.fa);
  await read(page, "آیین خواندن");
  const first = await foot(page);
  await page.keyboard.press("ArrowLeft");
  await page.keyboard.press("ArrowLeft");
  const second = await foot(page);
  assert.notEqual(first, second);
  await page.keyboard.press("ArrowRight");
  await page.keyboard.press("ArrowLeft");
  assert.equal(await foot(page), second, "back and forward returns to the same page");
  const before = (await rows(page, "positions"))[0].locator.start;
  assert.ok(before > 0);
  await page.reload();
  await page.waitForTimeout(700);
  assert.equal(await foot(page), second);
  assert.equal((await rows(page, "positions"))[0].locator.start, before);
  // Turn through the whole book: every chapter must be reached and the end must read 100%.
  for (let i = 0; i < 60; i++) { await page.keyboard.press("PageDown"); await page.waitForTimeout(40); }
  assert.match(await foot(page), /فصل سوم[\s\S]*۱۰۰٪/);
  clean(page);
});

test("EPUB: highlight and note survive reload, font change and rotation", async () => {
  const page = await open();
  await add(page, F.fa);
  await read(page, "آیین خواندن");
  await select(page, "جملهٔ نشان‌دار آغاز", ".book-doc");
  await button(page, "هایلایت سبز").click();
  await select(page, "گفت‌وگویی آرام", ".book-doc");
  await button(page, "یادداشت").click();
  await page.getByLabel("نوشتهٔ من").fill("این با تجربهٔ من می‌خواند.");
  await button(page, "تمام").click();
  await page.waitForTimeout(200);
  const notes = await rows(page, "annotations");
  assert.deepEqual(notes.map((n) => n.quote).sort(), ["جملهٔ نشان‌دار آغاز", "گفت‌وگویی آرام"].sort());
  assert.equal(notes.find((n) => n.type === "note").personalText, "این با تجربهٔ من می‌خواند.");
  await page.screenshot({ path: OUT + "epub-notes.png" });
  await page.reload();
  await page.waitForTimeout(700);
  const marked = () => page.evaluate(() => [...CSS.highlights.get("folio-sage")].map(String));
  // The last highlight colour is kept for the next mark, as on the iPad, so the note is green too.
  assert.deepEqual((await marked()).sort(), ["جملهٔ نشان‌دار آغاز", "گفت‌وگویی آرام"].sort());
  await page.keyboard.press("ArrowLeft");
  await page.keyboard.press("ArrowLeft");
  const at = (await rows(page, "positions"))[0].locator;
  await button(page, "ظاهر").click();
  for (let i = 0; i < 4; i++) await button(page, "متن بزرگ‌تر").click();
  await page.setViewportSize({ width: 820, height: 1180 });
  await page.waitForTimeout(300);
  assert.equal((await rows(page, "positions"))[0].locator.start, at.start, "position moved");
  await button(page, "بستن پنل").click();
  const visible = await page.evaluate((quote) => {
    const v = document.querySelector(".epub-viewport").getBoundingClientRect();
    const w = document.createTreeWalker(document.querySelector(".book-doc"), NodeFilter.SHOW_TEXT);
    let base = 0;
    while (w.nextNode()) {
      const n = w.currentNode;
      if (quote >= base && quote < base + n.length) {
        const r = document.createRange();
        r.setStart(n, quote - base);
        r.setEnd(n, quote - base + 1);
        const b = r.getBoundingClientRect();
        return b.left >= v.left - 2 && b.right <= v.right + 2;
      }
      base += n.length;
    }
  }, at.start);
  assert.ok(visible, "the sentence being read left the screen");
  clean(page);
});

test("Notes: search, jump to source, delete with undo, export", async () => {
  const page = await open();
  await add(page, F.fa, F.en);
  await read(page, "آیین خواندن");
  await page.locator(".turn").last().click();
  await button(page, "فهرست").click();
  await button(page, "فصل سوم").click();
  await page.waitForTimeout(500);
  await button(page, "نشانه‌گذاری این صفحه").click();
  await select(page, "phenomenology", ".book-doc");
  await button(page, "یادداشت").click();
  await page.getByLabel("نوشتهٔ من").fill("پدیدارشناسی — کلمهٔ كليدي");
  await page.keyboard.press("Escape");
  await page.goto(URL_ + "#/notes");
  await page.getByLabel("جستجو در یادداشت‌ها").fill("کلیدی");
  assert.equal(await page.locator(".note-group li").count(), 1, "Arabic and Persian letters should match; text kept after Escape");
  const [file] = await Promise.all([page.waitForEvent("download"), button(page, "خروجی Markdown").click()]);
  const md = readFileSync(await file.path(), "utf8");
  assert.match(md, /> phenomenology\n\nپدیدارشناسی/);
  await page.screenshot({ path: OUT + "notes.png" });
  await button(page, "برو به صفحه").click();
  await page.waitForTimeout(900);
  assert.deepEqual(await page.evaluate(() => [...CSS.highlights.get("folio-flash")].map(String)), ["phenomenology"]);
  await button(page, "یادداشت‌ها").click();
  await button(page, "ویرایش").click();
  await button(page, "حذف").click();
  await page.waitForTimeout(150);
  assert.equal((await rows(page, "annotations")).length, 0);
  await button(page, "برگرداندن").click();
  await page.waitForTimeout(150);
  assert.equal((await rows(page, "annotations"))[0].personalText, "پدیدارشناسی — کلمهٔ كليدي");
  assert.equal((await rows(page, "bookmarks")).length, 1);
  clean(page);
});

test("Search inside EPUB and PDF, honest message for a scan", async () => {
  const page = await open();
  await add(page, F.fa, F.pdfEn, F.pdfFa, F.ligature, F.scan);
  await read(page, "آیین خواندن");
  await button(page, "جستجو در کتاب").click();
  await page.getByLabel("عبارت").fill("کتابهای تاریخی");
  await page.locator(".links mark").first().waitFor();
  assert.equal(await page.locator(".links mark").count(), 1);
  await page.locator(".links button").click();
  await page.waitForTimeout(600);
  assert.deepEqual(await page.evaluate(() => [...CSS.highlights.get("folio-flash")].map(String)), ["كتاب‌هاي تاريخي"]);
  await read(page, "Margins");
  await button(page, "جستجو در کتاب").click();
  await page.getByLabel("عبارت").fill("sentence of page 3");
  await page.locator(".links button").first().click();
  await page.locator(".mark.flash").first().waitFor();
  assert.match(await foot(page), /صفحهٔ ۳/);
  await read(page, "حاشیه‌نویسی");
  await button(page, "جستجو در کتاب").click();
  await page.getByLabel("عبارت").fill("خواننده");
  await page.locator(".links mark").first().waitFor();
  await page.locator(".links button").first().click();
  await page.locator(".mark.flash").first().waitFor();
  await page.waitForTimeout(2500);
  await page.screenshot({ path: OUT + "pdf-fa-search.png" });
  // Drag across the first two lines of the paragraph, right to left, as a Persian reader does.
  await button(page, "بستن پنل").click();
  await page.waitForTimeout(700);
  const line = await page.evaluate(() => {
    const tops = new Map();
    for (const e of document.querySelectorAll(".textLayer span")) {
      if (!e.textContent.trim()) continue;
      const b = e.getBoundingClientRect();
      const k = Math.round((b.top + b.height / 2) / 6);
      const l = tops.get(k) ?? { left: 1e9, right: 0, y: b.top + b.height / 2 };
      tops.set(k, { left: Math.min(l.left, b.left), right: Math.max(l.right, b.right), y: l.y });
    }
    return [...tops.values()].sort((a, b) => a.y - b.y);
  });
  await page.mouse.move(line[1].right - 1, line[1].y);
  await page.mouse.down();
  await page.mouse.move(line[1].left + 1, line[1].y, { steps: 6 });
  await page.mouse.up();
  await button(page, "یادداشت").click();
  await page.waitForTimeout(200);
  const [quoted] = await rows(page, "annotations");
  assert.match(quoted.quote, /^کتاب خواندن فقط جمع کردن اطلاعات نیست/, "quote must be real Persian words");
  await page.keyboard.press("Escape");
  // One glyph can stand for two letters. They must come back in the order they are written.
  await read(page, "ligature");
  assert.equal(await page.locator(".textLayer").textContent(), "سلام کلاس");
  await button(page, "جستجو در کتاب").click();
  await page.getByLabel("عبارت").fill("سلام");
  await page.locator(".links mark").first().waitFor();
  await read(page, "scan");
  await button(page, "جستجو در کتاب").click();
  await page.getByLabel("عبارت").fill("scanned");
  await page.getByText("لایهٔ متن ندارد").waitFor();
  clean(page);
});

test("PDF: highlight stays on its words through zoom and rotation", async () => {
  const page = await open();
  await add(page, F.pdfEn);
  await read(page, "Margins");
  await select(page, "marked sentence", ".textLayer");
  await button(page, "هایلایت طلایی").click();
  const [note] = await rows(page, "annotations");
  assert.equal(note.quote, "marked sentence");
  const drift = async () => {
    await page.waitForTimeout(500);
    return page.evaluate(() => {
      const m = document.querySelector(".mark.sun").getBoundingClientRect();
      const s = document.querySelector(".sheet").getBoundingClientRect();
      const w = document.createTreeWalker(document.querySelector(".textLayer"), NodeFilter.SHOW_TEXT);
      while (w.nextNode()) {
        const i = w.currentNode.data.indexOf("marked sentence");
        if (i < 0) continue;
        const r = document.createRange();
        r.setStart(w.currentNode, i);
        r.setEnd(w.currentNode, i + 15);
        const b = r.getBoundingClientRect();
        return Math.max(Math.abs(b.left - m.left), Math.abs(b.right - m.right), Math.abs(b.top - m.top), Math.abs(b.bottom - m.bottom)) / Math.min(s.width, s.height);
      }
    });
  };
  assert.ok((await drift()) < 0.012, "at start");
  for (let i = 0; i < 4; i++) {
    await button(page, "چرخاندن صفحه").click();
    const d = await drift();
    assert.ok(d < 0.012, `turn ${i + 1}: off by ${d}`);
  }
  await button(page, "بزرگ‌تر").click();
  await button(page, "بزرگ‌تر").click();
  assert.ok((await drift()) < 0.012, "zoomed");
  await page.reload();
  await page.waitForTimeout(900);
  assert.ok((await drift()) < 0.012, "after reload");
  clean(page);
});

test("Ink: pen writes without a tool, finger never does, undo, erase, reload", async () => {
  const page = await open({ hasTouch: true });
  await add(page, F.pdfEn);
  await read(page, "Margins");
  const box = await page.locator(".sheet").boundingBox();
  const at = (x, y) => [box.x + box.width * x, box.y + box.height * y];
  const cdp = await page.context().newCDPSession(page);
  const pen = async (points) => {
    const send = (type, [x, y], extra) => cdp.send("Input.dispatchMouseEvent", { type, x, y, button: "left", pointerType: "pen", force: 0.7, ...extra });
    await send("mousePressed", points[0], { buttons: 1, clickCount: 1 });
    for (const p of points.slice(1)) await send("mouseMoved", p, { buttons: 1 });
    await send("mouseReleased", points.at(-1), { buttons: 0, clickCount: 1 });
    await page.waitForTimeout(120);
  };
  const line = (y) => Array.from({ length: 12 }, (_, i) => at(0.2 + i * 0.05, y + Math.sin(i) * 0.01));
  await pen(line(0.7));
  assert.equal((await rows(page, "ink")).length, 1, "pen stroke saved at pen-up");
  await cdp.send("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [{ x: at(0.5, 0.8)[0], y: at(0.5, 0.8)[1] }] });
  await cdp.send("Input.dispatchTouchEvent", { type: "touchMove", touchPoints: [{ x: at(0.52, 0.85)[0], y: at(0.52, 0.85)[1] }] });
  await cdp.send("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
  assert.equal((await rows(page, "ink")).length, 1, "finger drew ink");
  await button(page, "نوشتن با قلم").click();
  await button(page, "ماژیک").click();
  const [a, b] = [at(0.2, 0.85), at(0.7, 0.85)];
  await page.mouse.move(...a); await page.mouse.down(); await page.mouse.move(...b, { steps: 10 }); await page.mouse.up();
  await page.waitForTimeout(120);
  assert.equal((await rows(page, "ink")).length, 2);
  await page.screenshot({ path: OUT + "pdf-ink.png" });
  await button(page, "واگرد").click();
  await page.waitForTimeout(100);
  assert.equal((await rows(page, "ink")).length, 1);
  await button(page, "انجام دوباره").click();
  await page.waitForTimeout(100);
  assert.equal((await rows(page, "ink")).length, 2);
  await button(page, "پاک‌کن").click();
  const [c, d] = [at(0.45, 0.8), at(0.45, 0.9)];
  await page.mouse.move(...c); await page.mouse.down(); await page.mouse.move(...d, { steps: 10 }); await page.mouse.up();
  await page.waitForTimeout(120);
  const left = await rows(page, "ink");
  assert.deepEqual(left.map((s) => s.tool), ["pen"], "eraser removes only the stroke it touched");
  // Ink must sit where it was drawn after reload, and turn with the page.
  await page.reload();
  await page.waitForTimeout(900);
  const where = () => page.evaluate(() => {
    const s = document.querySelector(".sheet").getBoundingClientRect();
    const p = document.querySelector(".ink path").getBoundingClientRect();
    return [(p.left + p.width / 2 - s.left) / s.width, (p.top + p.height / 2 - s.top) / s.height];
  });
  const [x, y] = await where();
  assert.ok(Math.abs(x - 0.475) < 0.02 && Math.abs(y - 0.7) < 0.02, `ink moved: ${x}, ${y}`);
  await button(page, "چرخاندن صفحه").click();
  await page.waitForTimeout(400);
  const [x2, y2] = await where();
  assert.ok(Math.abs(x2 - (1 - y)) < 0.02 && Math.abs(y2 - x) < 0.02, `ink did not turn with the page: ${x2}, ${y2}`);
  clean(page);
});

test("a scan takes its direction from its file name", async () => {
  const page = await open();
  await add(page, F.scan, { ...F.scan, name: "تاریخ یک شهر.pdf", buffer: Buffer.concat([F.scan.buffer, Buffer.from("\n%2\n")]) });
  const books = await rows(page, "books");
  assert.deepEqual(Object.fromEntries(books.map((b) => [b.edition.fileName, b.direction])), { "scan.pdf": "ltr", "تاریخ یک شهر.pdf": "rtl" });
  clean(page);
});

test("PRD 1, 4, 5, 6: PDF resumes, ink on a scan, English direction, JSON export", async () => {
  const page = await open();
  await add(page, F.pdfEn, F.scan, F.en);
  await read(page, "Margins");
  await page.keyboard.press("ArrowRight");
  await page.keyboard.press("ArrowRight");
  await page.waitForTimeout(300);
  await select(page, "marked sentence", ".textLayer");
  await button(page, "یادداشت").click();
  await page.getByLabel("نوشتهٔ من").fill("mine");
  await button(page, "تمام").click();
  await read(page, "The Quiet Page");
  await page.keyboard.press("ArrowRight");
  assert.equal(await page.locator("[data-testid=epub]").getAttribute("dir"), "ltr");
  assert.ok((await rows(page, "positions")).find((p) => p.locator.kind === "epub").locator.start > 0, "right arrow goes forward in English");
  await read(page, "scan");
  await button(page, "نوشتن با قلم").click();
  const box = await page.locator(".sheet").boundingBox();
  await page.mouse.move(box.x + 80, box.y + 200); await page.mouse.down(); await page.mouse.move(box.x + 240, box.y + 210, { steps: 6 }); await page.mouse.up();
  for (let n = 0; n < 50 && !(await rows(page, "ink")).length; n++) await page.waitForTimeout(100); // A busy computer saves later.
  assert.equal((await rows(page, "ink"))[0].pageIndex, 0);
  await page.goto("about:blank");
  await page.goto(URL_);
  await read(page, "Margins");
  assert.match(await foot(page), /صفحهٔ ۳ از ۴/);
  await page.goto(URL_ + "#/notes");
  const [file] = await Promise.all([page.waitForEvent("download"), button(page, "خروجی JSON").click()]);
  const out = JSON.parse(readFileSync(await file.path(), "utf8"));
  assert.equal(out.notes[0].locator.pageIndex, 2);
  assert.equal(out.notes[0].quote, "marked sentence");
  assert.equal(out.notes[0].personalText, "mine");
  assert.equal(out.books[0].title, "Margins");
  clean(page);
});

test("Hostile EPUB: nothing runs, nothing leaves, text stays", async () => {
  const page = await open();
  await add(page, F.hostile);
  await read(page, "Hostile");
  await page.locator("#js").click();
  await page.waitForTimeout(500);
  assert.equal(await page.evaluate(() => window.pwned), undefined);
  assert.ok((await page.locator(".book-doc").innerText()).includes("Text that must stay."));
  assert.equal(await page.locator(".book-doc :is(script, iframe, object, video, form, svg)").count(), 0);
  assert.ok(await page.locator(".reader-bar").isVisible(), "book CSS reached the app");
  const style = await page.locator("#styled").evaluate((e) => { const s = getComputedStyle(e); return [s.textAlign, s.position, s.backgroundImage]; });
  assert.deepEqual(style, ["center", "static", "none"], "keep harmless book styles, drop the rest");
  // Some Chromium runs report that the CSP blocked the book's style attribute in the throwaway parsed document.
  // That block is wanted. Any other message still fails the test.
  page.problems = page.problems.filter((m) => !m.startsWith("Applying inline style violates the following Content Security Policy directive 'style-src 'self''"));
  clean(page);
});

test("Import: duplicate, damaged, locked and foreign files", async () => {
  const page = await open();
  await add(page, F.fa);
  const refuse = async (f, text) => {
    await page.getByTestId("import").setInputFiles(f);
    await page.locator(".toast", { hasText: text }).last().waitFor();
    assert.equal((await rows(page, "books")).length, 1);
    assert.equal((await rows(page, "files")).length, 1);
  };
  await page.getByTestId("import").setInputFiles({ ...F.fa, name: "renamed.epub" });
  await page.getByRole("dialog", { name: "این فایل تکراری است" }).waitFor();
  await button(page, "بستن").click();
  assert.equal((await rows(page, "books")).length, 1, "closing the question must not add a copy");
  await refuse(F.broken, "سالم نیست");
  await refuse(F.brokenEpub, "سالم نیست");
  await refuse(F.drm, "DRM");
  await refuse(F.text, "فقط PDF و EPUB");
  assert.deepEqual(page.outside, []);
});

test("Backup restores into an empty browser; damaged backup changes nothing", async () => {
  const one = await open();
  await add(one, F.fa, F.pdfEn);
  await read(one, "Margins");
  await select(one, "marked sentence", ".textLayer");
  await button(one, "زیرخط").click();
  await button(one, "نوشتن با قلم").click();
  const box = await one.locator(".sheet").boundingBox();
  await one.mouse.move(box.x + 90, box.y + box.height * 0.8); await one.mouse.down(); await one.mouse.move(box.x + 260, box.y + box.height * 0.82, { steps: 8 }); await one.mouse.up();
  await one.waitForTimeout(150);
  await one.goto(URL_ + "#/settings");
  const [file] = await Promise.all([one.waitForEvent("download"), button(one, "ساخت پشتیبان").click()]);
  const bytes = readFileSync(await within(file.path(), "backup download"));
  const want = { books: await rows(one, "books"), annotations: await rows(one, "annotations"), ink: await rows(one, "ink"), positions: await rows(one, "positions") };

  const two = await open();
  await two.goto(URL_ + "#/settings");
  const parts = unzipSync(bytes);
  const data = JSON.parse(strFromU8(parts["data.json"]));
  data.annotations[0].quote = "changed";
  const forged = Buffer.from(zipSync({ ...parts, "data.json": new TextEncoder().encode(JSON.stringify(data)) }));
  await two.getByTestId("restore").setInputFiles({ name: "x.folio", mimeType: "application/zip", buffer: forged });
  await two.getByText("آسیب دیده").waitFor();
  assert.equal((await rows(two, "books")).length, 0);
  await two.getByTestId("restore").setInputFiles({ name: "x.folio", mimeType: "application/zip", buffer: bytes });
  await two.getByText("بازگردانی تمام شد").waitFor();
  for (const k of Object.keys(want)) assert.deepEqual(await rows(two, k), want[k], k);
  // The original file came back byte for byte.
  const hash = createHash("sha256").update(F.pdfEn.buffer).digest("hex");
  const stored = await within(two.evaluate((h) => new Promise((ok) => {
    indexedDB.open("folio").onsuccess = (e) => {
      e.target.result.transaction("files").objectStore("files").get(h).onsuccess = async (q) => {
        const d = await crypto.subtle.digest("SHA-256", await q.target.result.arrayBuffer());
        ok([...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join(""));
      };
    };
  }), hash), "stored original");
  assert.equal(stored, hash);
  await two.getByTestId("restore").setInputFiles({ name: "x.folio", mimeType: "application/zip", buffer: bytes });
  await two.waitForTimeout(500);
  assert.equal((await rows(two, "books")).length, 2, "restoring twice must not duplicate");
  await read(two, "Margins");
  assert.equal(await two.locator(".mark.underline").count(), 1);
  assert.equal(await two.locator(".ink path").count(), 2);
  clean(two);
});

test("LIB-05: a second copy is kept on purpose, with its own notes", async () => {
  const page = await open();
  await add(page, F.fa);
  await page.getByTestId("import").setInputFiles(F.fa);
  await button(page, "نگه داشتن نسخهٔ دوم").click();
  await page.locator(".toast", { hasText: "اضافه شد" }).last().waitFor();
  await page.getByRole("button", { name: "خواندن آیین خواندن (نسخهٔ ۲)" }).waitFor();
  assert.equal((await rows(page, "files")).length, 1, "the same bytes are stored once");
  await read(page, "آیین خواندن (نسخهٔ ۲)");
  await select(page, "جملهٔ نشان‌دار آغاز", ".book-doc");
  await button(page, "هایلایت سبز").click();
  await page.waitForTimeout(150);
  const books = await rows(page, "books");
  const second = books.find((b) => b.title.includes("۲"));
  assert.deepEqual((await rows(page, "annotations")).map((a) => a.editionId), [second.edition.id]);

  await page.goto(URL_ + "#/settings");
  const [file] = await Promise.all([page.waitForEvent("download"), button(page, "ساخت پشتیبان").click()]);
  const backup = { name: "x.folio", mimeType: "application/zip", buffer: readFileSync(await within(file.path(), "backup download")) };
  const two = await open();
  await add(two, F.fa); // Same book, other id: takes one of the two copies.
  await two.goto(URL_ + "#/settings");
  for (let i = 1; i <= 2; i++) {
    await two.getByTestId("restore").setInputFiles(backup);
    await two.getByText("بازگردانی تمام شد").nth(i - 1).waitFor();
    assert.equal((await rows(two, "books")).length, 2, `restore ${i} changed the number of copies`);
    assert.equal((await rows(two, "annotations")).length, 1);
  }

  await page.goto(URL_ + "#/");
  await button(page, "مشخصات آیین خواندن").click();
  await button(page, "حذف کتاب").click();
  await button(page, "حذف برای همیشه").click();
  await page.waitForTimeout(200);
  const left = await rows(page, "books");
  assert.equal(left.length, 1);
  assert.equal((await rows(page, "files")).length, 1, "deleting one copy took the file from the other");
  await read(page, left[0].title);
  clean(page);
  clean(two);
});

test("The reader's own words are in the chosen handwriting, or plain in a build without those fonts", async () => {
  const fonts = readdirSync(new URL("../dist/assets/", import.meta.url)).filter((f) => f.endsWith(".ttf"));
  console.log("      handwriting fonts in this build:", fonts.length);
  const page = await open();
  await add(page, F.fa);
  await read(page, "آیین خواندن");
  await select(page, "گفت‌وگویی آرام", ".book-doc");
  await button(page, "یادداشت").click();
  await page.getByLabel("نوشتهٔ من").fill("برای همین آهسته می‌خوانم. Read this again.");
  await button(page, "تمام").click();
  await button(page, "یادداشت‌ها").click();
  const face = () => page.locator(".mine").first().evaluate((e) => getComputedStyle(e).fontFamily.split(",")[0].replaceAll('"', ""));
  const loaded = (name) => page.evaluate((n) => [...document.fonts].some((f) => f.family.replaceAll('"', "") === n && f.status === "loaded"), name);
  await page.locator(".mine").first().waitFor();
  const first = fonts.some((f) => f.startsWith("hilda")) ? "Folio hilda" : "Vazirmatn Variable";
  assert.equal(await face(), first);
  await page.evaluate(() => document.fonts.ready.then(() => undefined));
  assert.ok(await loaded(first), `${first} is not loaded`);
  await page.goto(URL_ + "#/settings");
  const choice = page.getByRole("group", { name: "دست‌خط یادداشت‌ها" });
  await page.getByRole("heading", { name: "فونت", exact: true }).waitFor();
  assert.equal(await choice.count(), fonts.length ? 1 : 0);
  if (!fonts.length) return clean(page);
  assert.equal(await choice.getByRole("button").count(), fonts.length + 1);
  for (const [name, family] of [["گوهر", "Folio gohar"], ["مانلی", "Folio maneli"], ["ساده", "Vazirmatn Variable"]]) {
    await page.goto(URL_ + "#/settings");
    await choice.getByRole("button", { name }).click();
    await page.goto(URL_ + "#/notes");
    await page.reload(); // The choice is kept.
    await page.locator(".mine").first().waitFor();
    assert.equal(await face(), family);
    await page.evaluate(() => document.fonts.ready.then(() => undefined));
    assert.ok(await loaded(family), `${family} is not loaded`);
  }
  clean(page);
});

test("INK-01: strokes are chosen and moved, with undo, on a turned page too", async () => {
  const page = await open();
  await add(page, F.pdfEn);
  await read(page, "Margins");
  const at = async (x, y) => { const b = await page.locator(".sheet").boundingBox(); return [b.x + b.width * x, b.y + b.height * y]; };
  const drag = async (...points) => {
    await page.mouse.move(...(await at(...points[0]))); await page.mouse.down();
    for (const p of points.slice(1)) await page.mouse.move(...(await at(...p)), { steps: 6 });
    await page.mouse.up(); await page.waitForTimeout(800); // Saved by then, also on a busy computer.
  };
  const first = async () => (await rows(page, "ink")).sort((a, b) => a.order - b.order).map((s) => s.points[0].slice(0, 2));
  const near = (a, b, why) => assert.ok(Math.hypot(a[0] - b[0], a[1] - b[1]) < 0.01, `${why}: ${a} / ${b}`);
  await button(page, "نوشتن با قلم").click();
  await drag([0.2, 0.6], [0.4, 0.6]);
  await drag([0.2, 0.65], [0.4, 0.65]);
  await drag([0.2, 0.9], [0.4, 0.9]);
  const before = await first();
  await button(page, "انتخاب و جابه‌جایی خط‌ها").click();
  await drag([0.15, 0.56], [0.45, 0.56], [0.45, 0.7], [0.15, 0.7]);
  await page.getByTestId("ink-frame").waitFor();
  await page.screenshot({ path: OUT + "ink-select.png" });
  await drag([0.3, 0.62], [0.5, 0.42]);
  let after = await first();
  near(after[0], [before[0][0] + 0.2, before[0][1] - 0.2], "first stroke");
  near(after[1], [before[1][0] + 0.2, before[1][1] - 0.2], "second stroke");
  assert.deepEqual(after[2], before[2], "a stroke outside the loop moved");
  await button(page, "واگرد").click();
  await page.waitForTimeout(150);
  assert.deepEqual(await first(), before, "undo");
  await button(page, "انجام دوباره").click();
  await page.waitForTimeout(150);
  assert.deepEqual(await first(), after, "redo");
  // A tap picks one stroke. It cannot be pushed off the page.
  await page.mouse.click(...(await at(0.3, 0.9)));
  await drag([0.3, 0.9], [0.3, 0.999], [0.99, 0.999]);
  const all = (await rows(page, "ink")).flatMap((s) => s.points);
  assert.equal((await rows(page, "ink")).length, 3);
  assert.ok(all.every(([x, y]) => x >= 0 && x <= 1 && y >= 0 && y <= 1), "ink left the page");
  assert.notDeepEqual((await first())[2], before[2], "tap and drag did not move the stroke");
  // On a page turned 90 degrees, the stroke follows the hand on the screen.
  await button(page, "چرخاندن صفحه").click();
  await page.waitForTimeout(400);
  after = await first();
  const [px, py] = [after[0][0] + 0.05, after[0][1]];
  await page.mouse.click(...(await at(1 - py, px)));
  await drag([1 - py, px], [1 - py - 0.1, px + 0.05]);
  near((await first())[0], [after[0][0] + 0.05, after[0][1] + 0.1], "turned page");
  await page.reload();
  await page.locator(".ink path[fill]").nth(3).waitFor({ state: "attached" }); // The fourth is the empty one for the next stroke.
  assert.equal(await page.locator(".ink path[fill]").count(), 4);
  clean(page);
});

test("INK-02: a stroke counts from the moment the ink bar shows", async () => {
  const page = await open();
  await add(page, F.pdfEn);
  await read(page, "Margins");
  // Press in the same task that shows the ink bar: the shortest time a hand can leave, on any computer.
  const seen = await page.evaluate(() => new Promise((done) => {
    const sheet = document.querySelector(".sheet");
    new MutationObserver((_, o) => {
      if (!document.querySelector(".pdf-tools .done")) return;
      o.disconnect();
      const b = sheet.getBoundingClientRect();
      const send = (type, x) => sheet.dispatchEvent(new PointerEvent(type, { bubbles: true, cancelable: true, pointerId: 1, pointerType: "mouse", button: 0, buttons: 1, clientX: b.x + b.width * x, clientY: b.y + b.height * 0.6 }));
      sheet.setPointerCapture = () => undefined; // There is no real pointer with this number.
      const tool = sheet.dataset.tool;
      send("pointerdown", 0.2); send("pointermove", 0.3); send("pointerup", 0.4);
      done(tool);
    }).observe(document.querySelector(".pdf"), { childList: true, subtree: true });
    document.querySelector('[aria-label="نوشتن با قلم"]').click();
  }));
  assert.equal(seen, "pen", "the bar shows before the pen is ready");
  for (let n = 0; n < 50 && !(await rows(page, "ink")).length; n++) await page.waitForTimeout(100);
  const ink = await rows(page, "ink");
  assert.equal(ink.length, 1, "the first stroke was lost");
  assert.ok(Math.abs(ink[0].points[0][1] - 0.6) < 0.01, "the first stroke moved");
  clean(page);
});

test("READ-02, READ-04: margins keep the place; full screen hides tools and one tap shows them", async () => {
  const page = await open({ hasTouch: true });
  await add(page, F.en, F.pdfEn);
  await read(page, "The Quiet Page");
  await page.keyboard.press("ArrowRight");
  await page.waitForTimeout(150);
  const place = async () => (await rows(page, "positions"))[0].locator.start;
  const start = await place();
  await button(page, "ظاهر").click();
  const width = () => page.locator(".epub-viewport").evaluate((e) => e.clientWidth);
  const widths = [];
  for (const v of ["narrow", "normal", "wide"]) {
    await page.getByLabel("حاشیهٔ صفحه").selectOption(v);
    await page.waitForTimeout(200);
    widths.push(await width());
    assert.equal(await place(), start, `position moved with ${v} margins`);
  }
  assert.ok(widths[0] > widths[1] && widths[1] > widths[2], `margins: ${widths}`);
  await button(page, "بستن پنل").click();
  await button(page, "تمرکز").click();
  const bar = page.locator(".reader-bar");
  await bar.waitFor({ state: "hidden" });
  await page.waitForFunction(() => document.fullscreenElement);
  await page.waitForTimeout(300);
  assert.equal(await place(), start, "position moved in full screen");
  await page.screenshot({ path: OUT + "full.png" });
  const size = await width();
  const tap = async (root) => { const b = await page.locator(root).boundingBox(); await page.mouse.click(b.x + b.width / 2, b.y + b.height * 0.8); };
  await tap(".epub-page");
  await bar.waitFor();
  assert.equal(await width(), size, "showing the tools moved the text");
  await tap(".epub-page");
  await bar.waitFor({ state: "hidden" });
  await page.keyboard.press("ArrowRight");
  await page.keyboard.press("Escape");
  await bar.waitFor();
  await page.waitForFunction(() => !document.fullscreenElement);
  await read(page, "Margins");
  await button(page, "تمرکز").click();
  await page.locator(".pdf-tools").waitFor({ state: "hidden" });
  await page.waitForTimeout(300);
  await tap(".sheet");
  await page.locator(".pdf-tools").waitFor();
  await page.screenshot({ path: OUT + "full-pdf.png" });
  await button(page, "نوشتن با قلم").click();
  const spot = await page.locator(".sheet").boundingBox();
  for (const state of ["hidden", "visible"]) {
    await page.touchscreen.tap(spot.x + spot.width / 2, spot.y + spot.height * 0.7);
    await page.locator(".pdf-tools").waitFor({ state });
  }
  assert.equal((await rows(page, "ink")).length, 0, "a finger tap drew ink");
  await button(page, "خروج از تمرکز").click();
  await page.waitForFunction(() => !document.fullscreenElement);
  clean(page);
});

test("W6: open book shows every word once, on two pages or one, and nothing spills sideways", async () => {
  const page = await open({ viewport: { width: 1366, height: 1024 } });
  await add(page, F.fa, F.en);
  /** Which words of this chapter are on screen now, by character offset, and whether each sits wholly inside the page. */
  const seen = () => page.evaluate(() => {
    const v = document.querySelector(".epub-viewport").getBoundingClientRect();
    const w = document.createTreeWalker(document.querySelector(".book-doc"), NodeFilter.SHOW_TEXT);
    const out = { total: 0, on: [], cut: 0, sides: new Set() };
    while (w.nextNode()) {
      for (const m of w.currentNode.data.matchAll(/\S+/g)) {
        const r = document.createRange();
        r.setStart(w.currentNode, m.index); r.setEnd(w.currentNode, m.index + m[0].length);
        const b = r.getClientRects()[0];
        const id = out.total++;
        if (!b || b.right <= v.left + 1 || b.left >= v.right - 1) continue;
        out.on.push(id);
        out.sides.add((b.left + b.right) / 2 < (v.left + v.right) / 2 ? "left" : "right");
        if (b.left < v.left - 2 || b.right > v.right + 2 || b.bottom > v.bottom + 2) out.cut++;
      }
    }
    return { ...out, sides: [...out.sides].sort() };
  });
  const two = () => page.locator(".leaves").evaluate((e) => e.hasAttribute("data-two"));
  const place = async () => (await rows(page, "positions")).sort((a, b) => b.updatedAt.localeCompare(a.updatedAt))[0].locator.start;
  for (const [title, forward] of [["The Quiet Page", "ArrowRight"], ["آیین خواندن", "ArrowLeft"]]) {
    await read(page, title);
    for (const spread of [true, false]) {
      await button(page, "ظاهر").click();
      await page.getByLabel("تک‌صفحه‌ای").setChecked(!spread);
      await button(page, "بستن پنل").click();
      await page.keyboard.press("Escape");
      await page.getByLabel("جای خواندن").fill("0");
      await page.getByLabel("جای خواندن").blur(); // In the slider, arrow keys belong to the slider.
      await page.waitForTimeout(200);
      assert.equal(await two(), spread, `${title}: two pages`);
      const words = [];
      let s;
      for (let i = 0; i < 40; i++) {
        s = await seen();
        assert.equal(s.cut, 0, `${title}: words cut at the edge of page ${i}`);
        words.push(...s.on);
        if (words.length >= s.total) break;
        if (spread) assert.deepEqual(s.sides, ["left", "right"], `${title}: both pages carry text`);
        await page.keyboard.press(forward);
        await page.waitForTimeout(60);
      }
      assert.deepEqual(words, [...Array(s.total).keys()], `${title}, ${spread ? "two pages" : "one page"}: a word is missing, repeated or out of order`);
    }
    await button(page, "ظاهر").click();
    await page.getByLabel("تک‌صفحه‌ای").setChecked(false);
    await button(page, "بستن پنل").click();
  }
  // Opening the margin or turning the device changes the pages, not the place.
  await page.getByLabel("جای خواندن").fill("200");
  await page.waitForTimeout(200);
  const start = await place();
  await page.getByRole("button", { name: /^حاشیه/ }).click();
  await page.waitForTimeout(400);
  assert.equal(await place(), start, "the margin moved the place");
  await page.goto(URL_ + "#/");
  await page.getByRole("link", { name: "در حال خواندن", exact: true }).click();
  await page.locator(".panel.notes").waitFor();
  for (const [width, height, pages] of [[820, 1180, false], [390, 844, false], [1180, 820, true]]) {
    await page.setViewportSize({ width, height });
    await page.waitForTimeout(300);
    if (width === 820) await button(page, "بستن پنل").click();
    await page.waitForTimeout(200);
    assert.equal(await two(), pages, `${width}px: two pages`);
    assert.equal(await place(), start, `${width}px moved the place`);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth && [...document.querySelectorAll(".reader, .leaves, .reader-foot")].every((e) => { const b = e.getBoundingClientRect(); return b.left >= 0 && b.right <= innerWidth; })), `${width}px: the reader spills sideways`);
  }
  await page.setViewportSize({ width: 1366, height: 1024 });
  await page.reload();
  await page.locator(".leaves").waitFor();
  assert.equal(await page.locator(".panel").count(), 0, "a closed margin must stay closed");
  clean(page);
});

test("W6: shelf order and list view are kept", async () => {
  const page = await open();
  await page.goto(URL_ + "#/reading");
  await page.getByText("هنوز کتابی باز نکرده‌ای").waitFor();
  await page.goto(URL_ + "#/");
  await add(page, F.en, F.fa, F.pdfEn);
  const titles = () => page.locator(".shelf .book > strong").allInnerTexts();
  await page.getByLabel("ترتیب").selectOption("title");
  const byTitle = await titles();
  assert.deepEqual(byTitle, [...byTitle].sort((a, b) => a.localeCompare(b, "fa")));
  await page.getByLabel("ترتیب").selectOption("author");
  assert.equal((await titles()).at(-1), "Margins", "no author goes last");
  await button(page, "فهرست").click();
  await page.reload();
  await page.locator(".shelf.list").waitFor();
  assert.equal(await page.getByLabel("ترتیب").inputValue(), "author");
  clean(page);
});

test("Older browser: PDF and EPUB still import, open, search and take ink", async () => {
  // Built-ins that reached Safari late. The PDF worker is a separate world, so it loses them too.
  const strip = `for (const C of [Map, WeakMap]) { delete C.prototype.getOrInsertComputed; delete C.prototype.getOrInsert; }
    delete Math.sumPrecise; delete Uint8Array.fromBase64; delete Uint8Array.prototype.toHex; delete Uint8Array.prototype.toBase64;
    delete Promise.try; delete ReadableStream.prototype[Symbol.asyncIterator]; delete ReadableStream.prototype.values;`;
  const page = await open({ serviceWorkers: "block" });
  await page.addInitScript(strip);
  let workers = 0;
  await page.context().route(/pdf\.worker/, async (r) => {
    workers++;
    const response = await r.fetch();
    await r.fulfill({ response, body: strip + "\n" + (await response.text()) });
  });
  await page.reload();
  assert.equal(await page.evaluate(() => typeof Promise.try), "undefined");
  await add(page, F.pdfEn, F.en);
  await read(page, "Margins");
  assert.ok(workers > 0, "the worker was not the stripped one");
  await button(page, "جستجو در کتاب").click();
  await page.getByLabel("عبارت").fill("marked sentence");
  await page.locator(".links mark").first().waitFor();
  await read(page, "The Quiet Page");
  assert.deepEqual(page.problems.filter((p) => !/service worker/i.test(p)), []);
});

test("Failed save is reported and can be retried", async () => {
  const page = await open();
  await add(page, F.fa);
  await read(page, "آیین خواندن");
  await page.evaluate(() => {
    const real = IDBObjectStore.prototype.put;
    window.heal = () => (IDBObjectStore.prototype.put = real);
    IDBObjectStore.prototype.put = () => { throw new DOMException("full", "QuotaExceededError"); };
  });
  await select(page, "جملهٔ نشان‌دار", ".book-doc");
  await button(page, "هایلایت طلایی").click();
  await page.getByText("یادداشت ذخیره نشد. فضای دستگاه را بررسی کن و دوباره تلاش کن.").waitFor();
  assert.equal((await rows(page, "annotations")).length, 0);
  await page.evaluate(() => window.heal());
  await button(page, "تلاش دوباره").click();
  await page.waitForTimeout(200);
  assert.equal((await rows(page, "annotations")).length, 1);
  clean(page);
});

test("Offline: the app and a PDF open with no network", async () => {
  const page = await open();
  await add(page, F.pdfFa);
  await page.evaluate(() => navigator.serviceWorker.ready);
  await page.waitForTimeout(500);
  await page.reload();
  await page.context().setOffline(true);
  await page.reload();
  await read(page, "حاشیه‌نویسی");
  assert.ok(await page.locator(".sheet canvas").isVisible());
  assert.deepEqual(page.outside, []);
});

test("Delete a book removes everything that belongs to it", async () => {
  const page = await open();
  await add(page, F.fa, F.en);
  await read(page, "آیین خواندن");
  await select(page, "جملهٔ نشان‌دار", ".book-doc");
  await button(page, "هایلایت طلایی").click();
  await page.goto(URL_ + "#/");
  await button(page, "مشخصات آیین خواندن").click();
  await button(page, "حذف کتاب").click();
  await page.getByText("با ۱ یادداشت").waitFor();
  await button(page, "حذف برای همیشه").click();
  await page.waitForTimeout(300);
  assert.equal((await rows(page, "books")).length, 1);
  for (const s of ["annotations", "positions"]) assert.equal((await rows(page, s)).length, 0, s);
  assert.equal((await rows(page, "files")).length, 1);
  clean(page);
});

test("Screens: phone width, dark, warm", async () => {
  const page = await open({ deviceScaleFactor: 2 });
  await add(page, F.fa, F.en, F.pdfEn, F.pdfFa);
  await read(page, "The Quiet Page");
  await page.keyboard.press("ArrowRight");
  await page.goto(URL_ + "#/");
  await page.waitForTimeout(8200);
  await page.screenshot({ path: OUT + "library.png" });
  await read(page, "آیین خواندن");
  await page.screenshot({ path: OUT + "reader.png" });
  await button(page, "ظاهر").click();
  await button(page, "شب").click();
  await page.screenshot({ path: OUT + "reader-dark.png" });
  await button(page, "سپیا").click();
  await button(page, "بستن پنل").click();
  await page.setViewportSize({ width: 390, height: 844 });
  await page.waitForTimeout(300);
  await page.screenshot({ path: OUT + "phone-reader.png" });
  for (const to of ["#/", "#/notes", "#/settings"]) {
    await page.goto(URL_ + to);
    await page.waitForTimeout(200);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), `${to} scrolls sideways on a phone`);
  }
  await page.goto(URL_ + "#/");
  await page.waitForTimeout(200);
  await page.screenshot({ path: OUT + "phone-library.png" });
  clean(page);
});

await Promise.all(Array.from({ length: 4 }, worker));
await browser.close();
writeFileSync(OUT + "result.txt", results.map(([ok, n]) => `${ok ? "ok  " : "FAIL"} ${n}`).join("\n") + "\n");
const failed = results.filter(([ok]) => !ok).length;
console.log(`${results.length - failed}/${results.length} passed`);
process.exit(failed ? 1 : 0);
