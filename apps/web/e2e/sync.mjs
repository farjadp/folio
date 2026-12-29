// Real browsers against the real server of services/sync, both on this computer. No account, nothing on the internet.
// It builds the reader itself, with the address of its own proxy. One test: node e2e/sync.mjs Revoked
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createServer, request } from "node:http";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { extname, join } from "node:path";
import { pathToFileURL } from "node:url";
import { build } from "esbuild";
import { chromium } from "playwright";
import { startServer } from "../../../packages/sync/test/server.ts";
import { SERVER_WORDS } from "../src/serverWords.ts";
import * as fx from "./fixtures.mjs";

const APP = new URL("..", import.meta.url).pathname;
const OUT = new URL("./out/", import.meta.url).pathname;
mkdirSync(OUT, { recursive: true });
const { fa, en } = SERVER_WORDS;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
async function until(what, check, ms = 30_000) {
  for (const end = Date.now() + ms; ; await sleep(150)) {
    const r = await check();
    if (r) return r;
    assert.ok(Date.now() < end, `never happened: ${what}`);
  }
}

// The one address of the build. Behind it the servers change, connections break and everything sent is written down.
const net = { target: "", traffic: [], lose: undefined };
const proxy = createServer((req, res) => {
  const body = [];
  req.on("data", (d) => body.push(d));
  req.on("end", () => {
    const sent = Buffer.concat(body);
    net.traffic.push({ method: req.method, url: req.url, head: JSON.stringify(req.headers), body: sent.toString("latin1") });
    if (!net.target) return req.socket.destroy();
    const to = new URL(req.url, net.target);
    const out = request(to, { method: req.method, headers: { ...req.headers, host: to.host } }, (back) => {
      // The server did it, but the answer never arrives.
      if (net.lose?.(req)) return void back.resume().on("end", () => req.socket.destroy());
      res.writeHead(back.statusCode, back.headers);
      back.pipe(res);
    });
    out.on("error", () => req.socket.destroy());
    out.end(sent);
  });
});
await new Promise((ok) => proxy.listen(0, "127.0.0.1", ok));
const SERVER = `http://127.0.0.1:${proxy.address().port}`;

const run = (args, env = {}) => {
  const r = spawnSync("npx", args, { cwd: APP, env: { ...process.env, FOLIO_SYNC_SERVER: "", ...env }, encoding: "utf8" });
  assert.equal(r.status, 0, r.stderr || r.stdout);
};
spawnSync("node", ["scripts/copy-pdf-assets.mjs"], { cwd: APP });
run(["vite", "build", "--logLevel", "error", "--outDir", `${OUT}with`, "--emptyOutDir"], { FOLIO_SYNC_SERVER: SERVER });
run(["vite", "build", "--logLevel", "error", "--outDir", `${OUT}without`, "--emptyOutDir"]);
// Its own small file server keeps the port it is given. A free port looked up first can be gone a moment later.
const TYPES = { ".html": "text/html", ".js": "text/javascript", ".mjs": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".wasm": "application/wasm", ".webmanifest": "application/manifest+json", ".png": "image/png" };
const sites = [];
async function serve(dir) {
  const site = createServer((req, res) => {
    const path = join(dir, decodeURIComponent(new URL(req.url, "http://x").pathname));
    const file = path.endsWith("/") ? `${path}index.html` : path;
    if (!file.startsWith(dir) || !existsSync(file)) return void res.writeHead(404).end();
    res.writeHead(200, { "content-type": TYPES[extname(file)] ?? "application/octet-stream" }).end(readFileSync(file));
  });
  sites.push(site);
  await new Promise((ok) => site.listen(0, "127.0.0.1", ok));
  return `http://127.0.0.1:${site.address().port}/`;
}
const [WITH, WITHOUT] = [await serve(`${OUT}with`), await serve(`${OUT}without`)];

// The same client in Node plays the iPad, with sheets and notebooks, and the extension.
await build({
  stdin: { contents: `export * from "@folio/core"; export * from "@folio/sync"; export * from "../../../packages/sync/src/testing"; export { hashFile } from "../../../packages/sync/src/files";`, resolveDir: new URL(".", import.meta.url).pathname },
  bundle: true, format: "esm", platform: "node", outfile: `${OUT}node.mjs`, logLevel: "error",
});
const F = await import(pathToFileURL(`${OUT}node.mjs`));

const browser = await chromium.launch({ executablePath: process.env.FOLIO_CHROMIUM });
console.log("Chromium", browser.version());
const pdfs = await fx.pdfs(browser);
const MARGINS = { name: "margins.pdf", mimeType: "application/pdf", buffer: pdfs.english };
const QUIET = { name: "english.epub", mimeType: "application/epub+zip", buffer: fx.englishEpub() };

const setupCode = F.newRecoveryCode();
const owner = await F.setupValue(setupCode);
const servers = { files: await startServer(owner), noFiles: await startServer(owner, { files: false }) };

let contexts = [];
async function open({ url = WITH, lang = "fa", ...options } = {}) {
  const context = await browser.newContext({ viewport: { width: 1180, height: 900 }, acceptDownloads: true, ...options });
  context.setDefaultTimeout(20_000);
  contexts.push(context);
  const page = await context.newPage();
  page.home = url;
  page.w = SERVER_WORDS[lang];
  page.problems = [];
  page.outside = [];
  page.on("pageerror", (e) => page.problems.push(String(e)));
  // A refused request is news of the network, not a fault of the page.
  page.on("console", (m) => m.type() === "error" && !/Failed to load resource/.test(m.text()) && page.problems.push(m.text()));
  page.on("request", (r) => /^https?:/.test(r.url()) && !r.url().startsWith(url) && !r.url().startsWith(SERVER) && page.outside.push(r.url()));
  await page.goto(url);
  return page;
}
const clean = (...pages) => pages.forEach((p) => {
  assert.deepEqual(p.problems, [], "console or page errors");
  assert.deepEqual(p.outside, [], "requests outside the app and its server");
});
const button = (page, name) => page.getByRole("button", { name, exact: true });
async function settings(page) {
  await page.goto(`${page.home}#/settings/server`);
  await button(page, page.w === fa ? "فارسی" : "English").click();
}
async function connect(page, code) {
  await settings(page);
  await page.getByLabel(page.w.haveCode).fill(code);
  await button(page, page.w.connect).click();
  await button(page, page.w.syncNow).waitFor();
  return settle(page);
}
/** Presses "sync now" until nothing waits. Twice, because the first may join a run that began before. */
async function settle(page) {
  await settings(page);
  const now = button(page, page.w.syncNow);
  for (let i = 0; i < 2; i++) {
    await now.click();
    await sleep(100);
    await until("sync ends", () => now.isEnabled());
  }
  await until("everything is sent", async () => (await page.getByTestId("to-send").innerText()) === page.w.nothing);
  return page;
}
const rows = (page, store) =>
  page.evaluate((s) => new Promise((ok, no) => {
    const r = indexedDB.open("folio");
    r.onerror = () => no(r.error);
    r.onsuccess = () => {
      const q = r.result.transaction(s).objectStore(s).getAll();
      q.onsuccess = () => { r.result.close(); ok(q.result); };
      q.onerror = () => no(q.error);
    };
  }), store);
const TABLES = ["books", "positions", "bookmarks", "annotations", "ink"];
const picture = async (page) => F.canonical(await Promise.all(TABLES.map((t) => rows(page, t))));
const add = async (page, f) => {
  await page.goto(`${page.home}#/`);
  await page.getByTestId("import").setInputFiles(f);
  await page.locator(".toast").last().waitFor();
};
async function read(page, title) {
  await page.goto(`${page.home}#/`);
  await page.getByRole("button", { name: `خواندن ${title}` }).click();
  await page.locator(".reader-foot").waitFor();
  await page.waitForFunction(() => {
    const e = document.querySelector("[data-testid=epub]");
    return e ? e.children.length && e.style.visibility !== "hidden" : document.querySelector(".sheet canvas");
  });
  await sleep(300);
}
/** Writes in the note that is there, the way a reader does. */
async function rewrite(page, title, text, was = "") {
  await read(page, title);
  await button(page, "یادداشت‌ها").click();
  await page.locator("li", { hasText: was }).getByRole("button", { name: "ویرایش", exact: true }).first().click();
  await page.getByLabel("نوشتهٔ من").fill(text);
  await button(page, "تمام").click();
  await until("the note is stored", async () => (await rows(page, "annotations")).some((a) => a.personalText === text));
}
const texts = async (page) => (await rows(page, "annotations")).map((a) => a.personalText).sort();

/** An iPad of the owner that set the server up. Its library has one PDF with a note. */
async function ipad({ withBook = true } = {}) {
  const [library, files, secrets] = [new F.MemoryLibrary(), new F.MemoryFiles(), new F.MemorySecrets()];
  await secrets.set("setupCode", setupCode);
  const sync = new F.FolioSync({ library, files, secrets, deviceName: "iPad", exclusive: (w) => w() });
  if (withBook) {
    const file = new Blob([MARGINS.buffer], { type: "application/pdf" });
    const sha = await F.hashFile(file);
    library.put("book", F.makeBook("b1", { title: "Margins", direction: "ltr" }, sha, file.size));
    library.put("annotation", F.makeNote("n1", "e-b1", "a thought"));
    files.files.set(sha, file);
  }
  await sync.connect(SERVER);
  const now = async () => {
    const s = await sync.syncNow();
    assert.equal(s.phase, "idle", JSON.stringify(s));
    return s;
  };
  await now();
  return { sync, library, files, now, code: await sync.connectionCode() };
}

const tests = [];
const test = (name, work, { r2 = true } = {}) => tests.push({ name, work, r2 });

test("Set up: a new server from the page, then a second browser with the same library", async () => {
  net.target = "";
  const a = await open();
  await add(a, QUIET);
  await add(a, MARGINS);
  await settings(a);
  await a.screenshot({ path: `${OUT}server-fa-new.png`, fullPage: true });
  await button(a, fa.makeSetup).click();
  const value = await a.locator(".code").innerText();
  assert.equal(net.traffic.length, 0, "something was sent before connecting");
  // OWNER is not there yet.
  const empty = await startServer("");
  net.target = empty.url;
  await button(a, fa.setupDone).click();
  await a.getByText(fa.problems.notSetUp).waitFor();
  await empty.stop();
  const mine = await startServer(value);
  try {
    net.target = mine.url;
    await button(a, fa.setupDone).click();
    const code = await a.locator(".keep .code").innerText();
    await a.locator(".keep").getByRole("textbox", { name: fa.saveCheck }).fill("AAAAA");
    await button(a, fa.saveDone).click();
    await a.getByText(fa.saveWrong).waitFor();
    // Closing the page does not count as having kept it.
    await a.reload();
    await a.locator(".keep .code").waitFor();
    await a.screenshot({ path: `${OUT}server-fa-code.png`, fullPage: true });
    await a.locator(".keep").getByRole("textbox", { name: fa.saveCheck }).fill(code.slice(-5).toLowerCase());
    await button(a, fa.saveDone).click();
    await a.locator(".keep").waitFor({ state: "detached" });
    await settle(a);

    const b = await open({ lang: "en" });
    await settings(b);
    await b.screenshot({ path: `${OUT}server-en-new.png`, fullPage: true });
    await connect(b, code);
    await settle(a);
    assert.equal(await picture(b), await picture(a));
    assert.equal((await rows(b, "books")).length, 2);
    assert.equal((await rows(b, "files")).length, 0, "files come when a book is opened");
    await b.getByText(en.noFileHere("2")).waitFor();
    await b.locator(".devices li").nth(1).waitFor();
    await b.screenshot({ path: `${OUT}server-en-connected.png`, fullPage: true });
    await button(b, en.showCode).click();
    await b.locator(".qr").waitFor();
    assert.equal(await b.locator(".share .code").innerText(), code);
    await b.locator(".share").screenshot({ path: `${OUT}server-en-qr.png` });
    await read(b, "The Quiet Page");
    await read(b, "Margins");
    assert.equal((await rows(b, "files")).length, 2);
    await a.reload();
    await a.locator(".devices li").nth(1).waitFor();
    await a.screenshot({ path: `${OUT}server-fa-connected.png`, fullPage: true });
    await a.setViewportSize({ width: 390, height: 844 });
    assert.ok(await a.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "scrolls sideways on a phone");
    await a.screenshot({ path: `${OUT}server-fa-phone.png`, fullPage: true });
    // Nothing readable left this computer, and no secret is in an address.
    const everything = JSON.stringify(net.traffic) + (await mine.everything());
    const secret = code.slice(code.indexOf("#") + 1);
    for (const word of [secret, secret.replaceAll("-", ""), "Quiet Page", "Margins", "margins.pdf", "english.epub"]) assert.ok(!everything.includes(word), `sent in the clear: ${word}`);
    for (const page of [a, b]) assert.ok(!(await page.evaluate(() => JSON.stringify(localStorage) + location.href)).includes(secret));
    clean(a, b);
  } finally {
    net.target = "";
    await mine.stop();
  }
});

test("Migration: a library of the version before sync", async () => {
  const context = await browser.newContext();
  contexts.push(context);
  await context.route(`${WITH}blank`, (r) => r.fulfill({ contentType: "text/html", body: "" }));
  const page = await context.newPage();
  Object.assign(page, { home: WITH, w: fa });
  await page.goto(`${WITH}blank`);
  const [book, note] = [F.makeBook("old", { title: "Margins" }, await F.hashFile(new Blob([MARGINS.buffer])), MARGINS.buffer.length), F.makeNote("on", "e-old", "از قبل")];
  await page.evaluate(([book, note, stroke, position, bytes]) => new Promise((ok, no) => {
    const r = indexedDB.open("folio", 1);
    r.onupgradeneeded = () => {
      const d = r.result;
      d.createObjectStore("books", { keyPath: "id" }).put(book);
      d.createObjectStore("files").put(new Blob([Uint8Array.from(atob(bytes), (c) => c.charCodeAt(0))], { type: "application/pdf" }), book.edition.sha256);
      d.createObjectStore("positions", { keyPath: "editionId" }).put(position);
      for (const [name, row] of [["bookmarks"], ["annotations", note], ["ink", stroke]]) {
        const s = d.createObjectStore(name, { keyPath: "id" });
        s.createIndex("edition", "editionId");
        if (row) s.put(row);
      }
    };
    r.onsuccess = () => { r.result.close(); ok(); };
    r.onerror = () => no(r.error);
  }), [book, note, F.makeStroke("so", "e-old"), F.makePosition("e-old", 2, 3), MARGINS.buffer.toString("base64")]);
  await page.goto(WITH);
  await page.getByRole("button", { name: "خواندن Margins" }).waitFor();
  assert.deepEqual(await rows(page, "books"), [book]);
  assert.deepEqual(await rows(page, "annotations"), [note]);
  assert.equal((await rows(page, "ink")).length, 1);
  assert.equal((await rows(page, "syncEntries")).length, 0);
  assert.equal(await page.evaluate(async () => (await indexedDB.databases()).find((d) => d.name === "folio").version), 2);
  const pad = await ipad({ withBook: false });
  await connect(page, pad.code);
  await pad.now();
  assert.deepEqual(pad.library.get("book", "old"), book);
  assert.equal(pad.library.all("annotation")[0].personalText, "از قبل");
  await read(page, "Margins");
  assert.match(await page.locator(".reader-foot").innerText(), /۳/);
});

test("Offline: both write, both come back, nothing is lost", async () => {
  const pad = await ipad();
  const [a, b] = [await open(), await open()];
  await connect(a, pad.code);
  await connect(b, pad.code);
  await read(a, "Margins");
  await read(b, "Margins");
  for (const p of [a, b]) await p.context().setOffline(true);
  await rewrite(a, "Margins", "از اولی");
  await rewrite(b, "Margins", "از دومی");
  await settings(a);
  await until("the change is counted", async () => (await a.getByTestId("to-send").innerText()) === fa.changes("۱"));
  await button(a, fa.syncNow).click();
  await a.getByText(fa.problems.offline).waitFor();
  await a.screenshot({ path: `${OUT}server-fa-offline.png`, fullPage: true });
  for (const p of [a, b]) await p.context().setOffline(false);
  await settle(a);
  await settle(b);
  await settle(a);
  await settle(b);
  assert.deepEqual(await texts(a), ["از اولی", "از دومی"].sort());
  assert.equal(await picture(a), await picture(b));
  await a.goto(`${WITH}#/notes`);
  await a.getByText("روی دو دستگاه با هم عوض شده بود").waitFor();
  clean(a, b);
});

test("Edit against delete: the book comes back whole; a plain delete reaches everyone", async () => {
  const pad = await ipad();
  const [a, b] = [await open(), await open()];
  await connect(a, pad.code);
  await connect(b, pad.code);
  await read(a, "Margins");
  await read(b, "Margins");
  for (const p of [a, b]) await p.context().setOffline(true);
  await a.goto(`${WITH}#/`);
  await button(a, "مشخصات Margins").click();
  await button(a, "حذف کتاب").click();
  await a.getByText("از دستگاه‌های دیگرت هم حذف می‌شود").waitFor();
  await button(a, "حذف برای همیشه").click();
  await until("the book is gone", async () => (await rows(a, "books")).length === 0);
  await rewrite(b, "Margins", "هنوز لازمش دارم");
  for (const p of [a, b]) await p.context().setOffline(false);
  await settle(a);
  await settle(b);
  await settle(a);
  assert.deepEqual(await texts(a), ["هنوز لازمش دارم"]);
  await read(a, "Margins");
  await settle(b);
  assert.equal(await picture(a), await picture(b));
  await read(b, "Margins");
  await button(b, "یادداشت‌ها").click();
  await button(b, "ویرایش").click();
  await button(b, "حذف").click();
  await until("the note is gone", async () => (await rows(b, "annotations")).length === 0);
  await settle(b);
  await settle(a);
  assert.deepEqual(await texts(a), []);
  await pad.now();
  assert.equal(pad.library.all("annotation").length, 0);
  clean(a, b);
});

test("Same note open in two places: untouched it follows, half written it is kept", async () => {
  const pad = await ipad();
  const a = await open();
  await connect(a, pad.code);
  await read(a, "Margins");
  await button(a, "یادداشت‌ها").click();
  await button(a, "ویرایش").click();
  const words = a.getByLabel("نوشتهٔ من");
  const other = async (text, minute) => {
    pad.library.put("annotation", { ...pad.library.get("annotation", "n1"), personalText: text, revision: minute, updatedAt: new Date(Date.now() + minute * 1000).toISOString() });
    await pad.now();
    // What a return to the tab does.
    await a.evaluate(() => dispatchEvent(new Event("online")));
  };
  await other("from the iPad", 2);
  await until("the open note follows", async () => (await words.inputValue()) === "from the iPad");
  await a.context().setOffline(true);
  await words.fill("my own words");
  await until("it is stored", async () => (await texts(a)).includes("my own words"));
  await a.context().setOffline(false);
  await other("again from the iPad", 4);
  await until("both are here", async () => (await texts(a)).length === 2);
  await until("the open note shows what is stored", async () => (await words.inputValue()) === (await rows(a, "annotations")).find((n) => n.id === "n1").personalText);
  assert.deepEqual(await texts(a), ["again from the iPad", "my own words"]);
  clean(a);
});

test("Reading place: opening a book sends nothing, a newer place is offered", async () => {
  const pad = await ipad();
  const far = (page, s) => pad.library.put("position", { ...F.makePosition("e-b1", page, 0), label: `صفحهٔ ${page + 1}`, updatedAt: new Date(Date.now() + s * 1000).toISOString() });
  far(1, -60);
  await pad.now();
  const a = await open();
  await connect(a, pad.code);
  await read(a, "Margins");
  await sleep(500);
  assert.deepEqual((await rows(a, "positions"))[0], pad.library.get("position", "e-b1"), "opening the book counted as reading on");
  far(3, 0);
  await pad.now();
  await a.evaluate(() => dispatchEvent(new Event("online")));
  await a.getByText("روی دستگاه دیگری تا صفحهٔ 4 خوانده‌ای").waitFor();
  assert.match(await a.locator(".reader-foot").innerText(), /۲/, "the page moved by itself");
  await button(a, "برو آن‌جا").click();
  await until("it goes there", async () => /۴/.test(await a.locator(".reader-foot span").first().innerText()));
  await a.keyboard.press("ArrowLeft");
  await until("reading on is stored", async () => (await rows(a, "positions"))[0].locator.pageIndex === 2);
  await settle(a);
  await pad.now();
  assert.equal(pad.library.get("position", "e-b1").locator.pageIndex, 2);
  clean(a);
});

test("Revoked: the removed browser stops and keeps its library", async () => {
  const pad = await ipad();
  const [a, b] = [await open(), await open()];
  await connect(a, pad.code);
  await connect(b, pad.code);
  await settings(a);
  await a.reload();
  await a.locator(".devices li").nth(2).waitFor();
  const other = a.locator(".devices li", { hasNotText: fa.me }).filter({ hasNotText: "iPad" });
  await other.getByRole("button").click();
  await button(a, fa.removeYes).click();
  await a.getByText(fa.removed).waitFor();
  assert.equal(await a.locator(".devices li").count(), 2);
  await button(b, fa.syncNow).click();
  await b.getByText(fa.problems.notConnected).waitFor();
  assert.equal((await rows(b, "books")).length, 1);
  await b.reload();
  await b.getByLabel(fa.haveCode).waitFor();
  const before = net.traffic.length;
  await b.evaluate(() => dispatchEvent(new Event("online")));
  await sleep(1500);
  assert.equal(net.traffic.length, before, "a removed browser still asks the server");
  clean(a, b);
});

test("Wrong code: said in plain words, and nothing leaves for another address", async () => {
  const pad = await ipad();
  const extension = await pad.sync.addExtension("x");
  const a = await open();
  await settings(a);
  const before = net.traffic.length;
  const secret = pad.code.split("#")[1];
  for (const [typed, problem] of [["hello", "notACode"], [extension, "addCode"], [`https://other.example.com/#${secret}`, "otherAddress"]]) {
    await a.getByLabel(fa.haveCode).fill(typed);
    await button(a, fa.connect).click();
    await a.getByText(fa.problems[problem]).waitFor();
  }
  assert.equal(net.traffic.length, before);
  await a.getByLabel(fa.haveCode).fill(F.newRecoveryCode());
  await button(a, fa.connect).click();
  await a.getByText(fa.problems.wrongCode).waitFor();
  assert.equal((await rows(a, "books")).length, 0);
  // The code alone is enough, in small letters too.
  await connect(a, secret.toLowerCase());
  assert.equal((await rows(a, "books")).length, 1);
  clean(a);
});

test("Lost connection: answers that never arrive make no doubles", async () => {
  const pad = await ipad();
  const a = await open();
  await connect(a, pad.code);
  await add(a, QUIET);
  let lost = 0;
  net.lose = (req) => req.method !== "GET" && req.method !== "OPTIONS" && lost++ < 3;
  await settings(a);
  await until("three answers were lost", async () => {
    await button(a, fa.syncNow).click({ timeout: 1000 }).catch(() => undefined);
    return lost >= 3;
  });
  net.lose = undefined;
  await settle(a);
  await pad.now();
  assert.deepEqual(pad.library.all("book").map((b) => b.title).sort(), ["Margins", "The Quiet Page"]);
  const b = await open();
  await connect(b, pad.code);
  await read(b, "The Quiet Page");
  assert.equal(await picture(b), await picture(a));
  clean(a, b);
});

test("No R2: everything but the files syncs, and the page says so", async () => {
  const pad = await ipad();
  const a = await open();
  await connect(a, pad.code);
  await a.getByText(fa.problems.noFiles).waitFor();
  await a.getByText(fa.extensionNoFiles).waitFor();
  await a.screenshot({ path: `${OUT}server-fa-nofiles.png`, fullPage: true });
  assert.deepEqual(await texts(a), ["a thought"]);
  await a.goto(`${WITH}#/`);
  await a.getByText("هنوز دانلود نشده").waitFor();
  await a.getByRole("button", { name: "خواندن Margins" }).click();
  await a.getByText("فایل این کتاب هنوز در این مرورگر نیست").waitFor();
  // The same file, picked by hand, belongs to the same book.
  await add(a, MARGINS);
  assert.equal((await rows(a, "books")).length, 1);
  await rewrite(a, "Margins", "بدون فایل");
  await settle(a);
  await pad.now();
  assert.equal(pad.library.get("annotation", "n1").personalText, "بدون فایل");
  clean(a);
}, { r2: false });

test("Extension: a good book arrives, a damaged one is refused, a hostile one stays shut in", async () => {
  const pad = await ipad({ withBook: false });
  const a = await open();
  await connect(a, pad.code);
  await button(a, fa.addExtension).click();
  const code = await a.locator(".share .code").innerText();
  const sender = new F.Sender({ store: new F.MemorySecrets() });
  assert.ok(await sender.connect(code));
  // Everything that asks something of a server asks it of ours too.
  const hostile = Buffer.from(fx.epub({
    title: "Hostile", author: "x", lang: "en", dir: "ltr", head: `<link rel="stylesheet" href="${SERVER}/stolen.css"/><script src="${SERVER}/stolen.js"></script>`,
    chapters: [{ title: "Trap", body: `<p id="keep">Text that must stay.</p><img src="${SERVER}/stolen.gif"/><img src="http://evil.test/a.gif"/><script>fetch("${SERVER}/stolen")</script><iframe src="${SERVER}/stolen.html"></iframe><p style="background:url(${SERVER}/stolen.png)">x</p>` }],
    extra: { "OEBPS/bad.css": `@import url(${SERVER}/stolen-too.css); body{background:url(${SERVER}/stolen-bg.png)}` },
  }));
  for (const [bytes, fileName] of [[QUIET.buffer, "english.epub"], [Buffer.from("%PDF-1.7 not really"), "broken.pdf"], [hostile, "hostile.epub"]]) {
    const r = await sender.add(new Blob([bytes]), { title: fileName, fileName, source: "https://example.org/books?id=7" });
    assert.equal(r.added, "sent");
  }
  await settle(a);
  assert.deepEqual((await rows(a, "books")).map((b) => b.title).sort(), ["Hostile", "The Quiet Page"]);
  assert.equal((await rows(a, "files")).length, 2);
  await a.getByText("«broken.pdf» از افزونه رسید، ولی کتاب سالمی نبود").waitFor();
  assert.equal((await servers.files.db.prepare("SELECT * FROM arrivals").all()).results.length, 0);
  await read(a, "The Quiet Page");
  await read(a, "Hostile");
  await a.getByText("Text that must stay.").waitFor();
  await sleep(500);
  assert.ok(!net.traffic.some((t) => t.url.includes("stolen")), "a book reached the server");
  // The policy stops the book's own style attribute. Nothing else may be reported.
  a.problems = a.problems.filter((p) => !p.startsWith("Applying inline style violates"));
  clean(a);
  // The policy itself, also for code that somehow ran.
  const reach = (url) => a.evaluate((u) => fetch(u).then(() => "reached", () => "blocked"), url);
  for (const url of ["http://evil.test/", "https://example.com/", servers.files.url, `http://localhost:${new URL(SERVER).port}/`]) assert.equal(await reach(url), "blocked", url);
  // By hand inside this browser, without any server between.
  const handed = await a.evaluate(async ([bytes]) => {
    const file = new Blob([Uint8Array.from(atob(bytes), (c) => c.charCodeAt(0))]);
    return new Promise((ok) => {
      addEventListener("message", (e) => e.data?.type === "folio/offer-book/1/answer" && ok(e.data.answer));
      postMessage({ type: "folio/offer-book/1", id: "1", file, arrival: { v: 1, title: "Margins", fileName: "margins.pdf", format: "pdf", sha256: "", sizeBytes: file.size, at: "" } }, location.origin);
    });
  }, [MARGINS.buffer.toString("base64")]);
  assert.equal(handed, "added");
});

test("Unknown to the web: sheets, placed items and notebooks travel unharmed", async () => {
  const pad = await ipad();
  const put = [
    ["sheet", F.makeSheet("margin~1", "e-b1", "margin words")], ["sheet", F.makeSheet("s1", "e-b1", "sheet words")],
    ["sheetInk", F.makeSheetStroke("i1", "e-b1", "s1")], ["sheetItem", F.makeItem("t1", "e-b1", "s1", { text: "🌿" })],
    ["notebook", F.makeNotebook("nb1")], ["notebookPage", F.makePage("p1", "nb1", "page words")],
  ];
  for (const [type, row] of put) pad.library.put(type, row);
  assert.equal((await pad.now()).pending, 0);
  const hidden = () => F.canonical(put.map(([type, row]) => pad.library.get(type, row.id) ?? "missing"));
  const was = hidden();
  const a = await open();
  await connect(a, pad.code);
  await a.getByText(fa.hidden("۳")).waitFor();
  await rewrite(a, "Margins", "web words");
  await a.goto(`${WITH}#/`);
  await button(a, "مشخصات Margins").click();
  await a.getByRole("button", { name: "حذف کتاب" }).click();
  await a.getByText("۲ برگ حاشیه از آیپد هم حذف می‌شود").waitFor();
  await button(a, "نگه دار").click();
  await a.keyboard.press("Escape");
  await settle(a);
  await pad.now();
  assert.equal(pad.library.get("annotation", "n1").personalText, "web words");
  assert.equal(hidden(), was);
  // A third device gets them from the server, not from the iPad's memory.
  const third = new F.MemoryLibrary();
  const other = new F.FolioSync({ library: third, files: new F.MemoryFiles(), secrets: new F.MemorySecrets(), deviceName: "iPhone", exclusive: (w) => w() });
  await other.connect(pad.code);
  await other.syncNow();
  assert.equal(third.picture(), pad.library.picture());
  clean(a);
});

test("Pause and a new code: nothing is sent while paused, the old code dies", async () => {
  const pad = await ipad();
  const a = await open();
  await connect(a, pad.code);
  await button(a, fa.pause).click();
  await a.getByText(fa.off).waitFor();
  await until("quiet", async () => { const n = net.traffic.length; await sleep(500); return n === net.traffic.length; });
  const before = net.traffic.length;
  await add(a, QUIET);
  await sleep(3000);
  assert.equal(net.traffic.length, before);
  await settings(a);
  await button(a, fa.resume).click();
  await settle(a);
  await button(a, fa.changeCode).click();
  await button(a, fa.changeYes).click();
  const code = await a.locator(".keep .code").innerText();
  assert.notEqual(code, pad.code);
  const b = await open();
  await settings(b);
  await b.getByLabel(fa.haveCode).fill(pad.code);
  await button(b, fa.connect).click();
  await b.getByText(fa.problems.wrongCode).waitFor();
  await connect(b, code);
  await pad.now();
  assert.equal(pad.library.all("book").length, 2);
  clean(a, b);
});

test("Disconnect and erase: every library stays where it is", async () => {
  const pad = await ipad();
  const [a, b] = [await open(), await open()];
  await connect(a, pad.code);
  await connect(b, pad.code);
  await button(a, fa.disconnect).click();
  await a.getByText(fa.disconnectFiles("۱")).waitFor();
  await button(a, fa.disconnectYes).click();
  await a.getByText(fa.disconnected).waitFor();
  assert.equal((await rows(a, "books")).length, 1);
  await a.goto(`${WITH}#/notes`);
  await a.getByText("a thought").waitFor();
  await button(b, fa.erase).click();
  assert.ok(await button(b, fa.eraseYes).isDisabled(), "one click must not be enough");
  await b.screenshot({ path: `${OUT}server-fa-erase.png`, fullPage: true });
  await b.getByLabel(fa.eraseSure).check();
  await button(b, fa.eraseYes).click();
  await b.getByText(fa.erased).waitFor();
  assert.deepEqual(await texts(b), ["a thought"]);
  const { results } = await servers.files.db.prepare("SELECT * FROM records").all();
  assert.equal(results.length, 0);
  assert.deepEqual(await servers.files.partNames(), []);
  assert.equal((await pad.sync.syncNow()).problem, "notConnected");
  assert.equal(pad.library.all("book").length, 1);
  clean(a, b);
});

/** Another server at the same address: a build knows one address only. */
async function elsewhere(work) {
  const code = F.newRecoveryCode();
  const other = await startServer(await F.setupValue(code));
  try {
    await work(other, `${SERVER}/#${code}`);
  } finally {
    net.target = "";
    await other.stop();
  }
}
/** Connects a library that belonged to another server. The page has to ask first. */
async function moveTo(page, server, code) {
  net.target = server.url;
  await settings(page);
  await page.getByLabel(page.w.haveCode).fill(code);
  await button(page, page.w.connect).click();
  await page.getByText(page.w.takeOverAsk).waitFor();
  await button(page, page.w.takeOverYes).click();
  await button(page, page.w.syncNow).waitFor();
  return settle(page);
}
async function leave(page) {
  await settings(page);
  await button(page, page.w.disconnect).click();
  await button(page, page.w.disconnectYes).click();
  await page.getByText(page.w.disconnected).waitFor();
}
/** A device that knows only what the server has. */
async function newDevice(code) {
  const library = new F.MemoryLibrary();
  const sync = new F.FolioSync({ library, files: new F.MemoryFiles(), secrets: new F.MemorySecrets(), deviceName: "iPhone", exclusive: (w) => w() });
  await sync.connect(code);
  assert.equal((await sync.syncNow()).phase, "idle");
  return library;
}
const deviceId = (page) => page.evaluate(() => new Promise((ok, no) => {
  const r = indexedDB.open("folio");
  r.onerror = () => no(r.error);
  r.onsuccess = () => {
    const q = r.result.transaction("syncMeta").objectStore("syncMeta").get("state");
    q.onsuccess = () => { r.result.close(); ok(q.result.device); };
    q.onerror = () => no(q.error);
  };
}));

test("There and back: a note written at another server survives the return", async () => {
  const pad = await ipad();
  pad.library.put("annotation", F.makeNote("n2", "e-b1", "same everywhere"));
  await pad.now();
  const a = await open();
  await connect(a, pad.code);
  // The old server has counted several edits of this browser.
  for (const [was, text] of [["a thought", "second"], ["second", "third"]]) {
    await rewrite(a, "Margins", text, was);
    await settle(a);
  }
  const ids = [await deviceId(a)];
  await leave(a);
  await elsewhere(async (other, code) => {
    await moveTo(a, other, code);
    ids.push(await deviceId(a));
    await rewrite(a, "Margins", "written at the other server", "third");
    await settle(a);
    await leave(a);
    await moveTo(a, servers.files, pad.code);
    ids.push(await deviceId(a));
    // What did not change is not doubled.
    assert.deepEqual(await texts(a), ["same everywhere", "third", "written at the other server"]);
    assert.equal((await rows(a, "books")).length, 1);
    assert.equal(new Set(ids).size, 3, "a new device id for each move");
    const phone = await newDevice(pad.code);
    assert.deepEqual(phone.all("annotation").map((n) => n.personalText).sort(), await texts(a));
    clean(a);
  });
});

test("Another server: what the web cannot show goes along, a deleted book does not", async () => {
  const pad = await ipad();
  for (const [type, row] of [
    ["sheet", F.makeSheet("s1", "e-b1", "words on a sheet")], ["sheetInk", F.makeSheetStroke("i1", "e-b1", "s1")], ["sheetItem", F.makeItem("t1", "e-b1", "s1", { text: "in a box" })],
    ["notebook", F.makeNotebook("nb1")], ["notebookPage", F.makePage("p1", "nb1", "words in a notebook")],
    ["book", F.makeBook("b2", { title: "Second" }, "cd".repeat(32))], ["sheet", F.makeSheet("s2", "e-b2", "goes with its book")], ["annotation", F.makeNote("n3", "e-b2", "goes too")],
  ]) pad.library.put(type, row);
  await pad.now();
  const a = await open();
  await connect(a, pad.code);
  await a.getByText(fa.hidden("۳")).waitFor();
  await leave(a);
  await a.goto(`${WITH}#/`);
  await button(a, "مشخصات Second").click();
  await a.getByRole("button", { name: "حذف کتاب" }).click();
  await button(a, "حذف برای همیشه").click();
  await until("the book is gone", async () => (await rows(a, "books")).length === 1);
  await elsewhere(async (other, code) => {
    await moveTo(a, other, code);
    // Also after the page was closed.
    await a.reload();
    await settle(a);
    await a.getByText(fa.hidden("۲")).waitFor();
    const phone = await newDevice(code);
    assert.deepEqual([...phone.rows.keys()].sort(), ["annotation/n1", "book/b1", "notebook/nb1", "notebookPage/p1", "sheet/s1", "sheetInk/i1", "sheetItem/t1"]);
    for (const [type, id] of [["sheet", "s1"], ["sheetInk", "i1"], ["sheetItem", "t1"], ["notebook", "nb1"], ["notebookPage", "p1"]])
      assert.equal(F.canonical(phone.get(type, id)), F.canonical(pad.library.get(type, id)));
    // Seven records and no trace of the deleted book.
    assert.equal((await other.db.prepare("SELECT * FROM records").all()).results.length, 7);
    clean(a);
  });
});

test("Built without an address: no sync, and one line says how to get it", async () => {
  const before = net.traffic.length;
  const a = await open({ url: WITHOUT });
  await add(a, QUIET);
  await settings(a);
  await a.getByText(fa.unbuilt).waitFor();
  assert.equal(await a.locator(".server input").count(), 0);
  await a.screenshot({ path: `${OUT}server-fa-unbuilt.png`, fullPage: true });
  const policy = (dir) => /connect-src ([^;]*)/.exec(readFileSync(`${OUT}${dir}/index.html`, "utf8").replaceAll("&#39;", "'"))[1];
  assert.equal(policy("without"), "'self' blob:");
  assert.equal(policy("with"), `'self' blob: ${SERVER}`);
  assert.equal(await a.evaluate((u) => fetch(u).then(() => "reached", () => "blocked"), SERVER), "blocked");
  assert.equal(net.traffic.length, before);
});

const only = process.argv[2];
const results = [];
for (const { name, work, r2 } of tests.filter((t) => !only || t.name.includes(only))) {
  const server = r2 ? servers.files : servers.noFiles;
  await server.reset();
  Object.assign(net, { target: server.url, traffic: [], lose: undefined });
  const from = Date.now();
  let timer;
  try {
    await Promise.race([work(), new Promise((_, no) => (timer = setTimeout(() => no(new Error("test took over 150 s")), 150_000)))]);
    results.push([true, name]);
    console.log("ok   ", name, `${((Date.now() - from) / 1000).toFixed(1)} s`);
  } catch (e) {
    results.push([false, name]);
    console.log("FAIL ", name, "\n", e.stack ?? e);
    await contexts.at(-1)?.pages()[0]?.screenshot({ path: `${OUT}sync-fail-${results.length}.png` }).catch(() => undefined);
  }
  clearTimeout(timer);
  await Promise.all(contexts.map((c) => c.close().catch(() => undefined)));
  contexts = [];
}
await browser.close();
for (const s of [proxy, ...sites]) {
  s.closeAllConnections();
  s.close();
}
await Promise.all(Object.values(servers).map((s) => s.stop()));
writeFileSync(`${OUT}sync-result.txt`, results.map(([ok, n]) => `${ok ? "ok  " : "FAIL"} ${n}`).join("\n") + "\n");
const failed = results.filter(([ok]) => !ok).length;
console.log(`${results.length - failed}/${results.length} passed`);
process.exit(failed ? 1 : 0);
