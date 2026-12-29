// Real-browser checks of the built site, and of the sync screens on the development server. Needs `npm run build` first.
import assert from "node:assert/strict";
import { existsSync, mkdirSync, readdirSync, readFileSync, statSync } from "node:fs";
import { createServer } from "node:http";
import { extname, join } from "node:path";
import { chromium } from "playwright";
import { createServer as createVite } from "vite";
import { englishEpub } from "../../web/e2e/fixtures.mjs";

const root = join(import.meta.dirname, "..");
const DIST = join(root, "dist");
const OUT = join(import.meta.dirname, "out");
mkdirSync(OUT, { recursive: true });
const TYPES = { ".html": "text/html; charset=utf-8", ".js": "text/javascript", ".mjs": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml", ".png": "image/png", ".webp": "image/webp", ".woff2": "font/woff2", ".webmanifest": "application/manifest+json", ".wasm": "application/wasm" };
const fileOf = (path) => { const f = join(DIST, decodeURIComponent(path)); return path.endsWith("/") ? join(f, "index.html") : f; };
const server = createServer((req, res) => {
  const f = fileOf(new URL(req.url, "http://x").pathname);
  const found = f.startsWith(DIST) && existsSync(f) && statSync(f).isFile();
  res.writeHead(found ? 200 : 404, { "Content-Type": found ? TYPES[extname(f)] ?? "application/octet-stream" : TYPES[".html"] });
  res.end(readFileSync(found ? f : join(DIST, "404.html")));
});
await new Promise((ok) => server.listen(0, "localhost", ok));
const URL_ = `http://localhost:${server.address().port}`;
const vite = await createVite({ root, logLevel: "error", server: { port: 0, host: "localhost" } });
await vite.listen();
const DEV = `http://localhost:${vite.httpServer.address().port}`;
// FOLIO_CHROMIUM: a Chromium that is already here, instead of the build Playwright would download.
const browser = await chromium.launch({ executablePath: process.env.FOLIO_CHROMIUM });
console.log("Chromium", browser.version());

const files = readdirSync(DIST, { recursive: true, withFileTypes: true }).filter((f) => f.isFile()).map((f) => join(f.parentPath, f.name));
const own = files.filter((f) => !f.startsWith(join(DIST, "read")));
const html = own.filter((f) => f.endsWith(".html"));
const PATHS = html.map((f) => f.slice(DIST.length).replace(/index\.html$/, "")).sort();
const contexts = [];
async function open(path, options = {}, base = URL_) {
  const context = await browser.newContext({ viewport: { width: 1280, height: 800 }, locale: "en-CA", ...options });
  contexts.push(context);
  const page = await context.newPage();
  page.problems = [];
  page.on("console", (m) => ["error", "warning"].includes(m.type()) && page.problems.push(m.text()));
  page.on("pageerror", (e) => page.problems.push(String(e)));
  page.on("request", (r) => !r.url().startsWith(base) && !/^(blob|data):/.test(r.url()) && page.problems.push(`outside: ${r.url()}`));
  await page.goto(base + path);
  await page.evaluate(() => document.fonts.ready.then(() => undefined));
  return page;
}
const button = (page, name) => page.getByRole("button", { name, exact: true });
const pagesLabel = (page) => page.locator("[data-pages]").innerText();
/** Waits until the smooth scrolling has stopped. */
const still = (page) => page.evaluate(async () => { let y = -1; for (let n = 0; n < 3;) { await new Promise((r) => setTimeout(r, 120)); n = scrollY === y ? n + 1 : 0; y = scrollY; } });
const sideways = (page) => page.evaluate(() => document.documentElement.scrollWidth - innerWidth);
/** Text whose contrast with the nearest painted background is below WCAG AA. */
const faint = (page) => page.evaluate(() => {
  const canvas = Object.assign(document.createElement("canvas"), { width: 1, height: 1 }).getContext("2d", { willReadFrequently: true });
  const rgba = (c) => { canvas.clearRect(0, 0, 1, 1); canvas.fillStyle = c; canvas.fillRect(0, 0, 1, 1); return canvas.getImageData(0, 0, 1, 1).data; };
  const light = ([r, g, b]) => { const f = (v) => ((v /= 255) <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4); return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b); };
  const bad = [];
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (walk.nextNode()) {
    const e = walk.currentNode.parentElement;
    if (!walk.currentNode.data.trim() || e.closest("script,[disabled]") || !e.checkVisibility()) continue;
    let b = e;
    while (b && rgba(getComputedStyle(b).backgroundColor)[3] === 0) b = b.parentElement;
    const [x, y] = [light(rgba(getComputedStyle(e).color)), light(rgba(getComputedStyle(b ?? document.documentElement).backgroundColor))].sort((p, q) => q - p);
    const s = getComputedStyle(e);
    const large = parseFloat(s.fontSize) >= 24 || (parseFloat(s.fontSize) >= 18.66 && +s.fontWeight >= 700);
    const ratio = (x + 0.05) / (y + 0.05);
    if (ratio < (large ? 3 : 4.5)) bad.push(`${ratio.toFixed(2)} ${walk.currentNode.data.trim().slice(0, 30)}`);
  }
  return bad;
});

const tests = [];
const test = (name, run) => tests.push([name, run]);

test("The build holds no fake sync service and no form for real data", async () => {
  for (const f of own.filter((f) => /\.(html|js|css)$/.test(f))) {
    const text = readFileSync(f, "utf8");
    assert.ok(!/FOLIO_FAKE_SYNC_SERVICE|folio\.example|fakeSyncService/.test(text), `fake in ${f}`);
  }
  for (const f of html) assert.ok(!/<(input|form|textarea)\b/.test(readFileSync(f, "utf8")), `form in ${f}`);
});

test("Every page: strict policy, nothing inline, nothing remote, every link leads somewhere", async () => {
  assert.equal(PATHS.length, 24);
  for (const f of html) {
    const text = readFileSync(f, "utf8");
    assert.match(text, /Content-Security-Policy" content="default-src &#x27;none&#x27;; script-src &#x27;self&#x27;; style-src &#x27;self&#x27;/);
    assert.ok(!/ style="| on\w+="|<style|<script(?![^>]* src=)/.test(text), `inline code in ${f}`);
    for (const [, to] of text.matchAll(/(?:href|src)="([^"]+)"/g)) {
      if (to.startsWith("#") || to.startsWith("mailto:")) continue;
      assert.ok(to.startsWith("/") && !to.startsWith("//"), `outside address ${to} in ${f}`);
      assert.ok(existsSync(fileOf(to)), `dead link ${to} in ${f}`);
    }
  }
});

for (const [size, width, height] of [["phone", 390, 844], ["desktop", 1280, 800]]) for (const colorScheme of ["light", "dark"]) {
  test(`Every page, ${size}, ${colorScheme}: fits, readable, one title, pictures described`, async () => {
    const page = await open("/404.html", { viewport: { width, height }, colorScheme });
    for (const path of PATHS) {
      await page.goto(URL_ + path);
      await page.evaluate(() => document.fonts.ready.then(() => undefined));
      const lang = path.startsWith("/fa/") ? "fa" : "en";
      assert.deepEqual(await page.evaluate(() => [document.documentElement.lang, document.documentElement.dir]), [lang, lang === "fa" ? "rtl" : "ltr"], path);
      assert.ok((await sideways(page)) <= 0, `${path} scrolls sideways`);
      assert.equal(await page.locator("h1").count(), 1, path);
      assert.equal(await page.locator("main").count(), 1, path);
      assert.equal(await page.locator("img:not([alt]), img[alt='']").count(), 0, path);
      assert.deepEqual(await faint(page), [], path);
      const small = await page.evaluate(() => [...document.querySelectorAll("a, button")].filter((e) => e.checkVisibility() && !e.closest("p") && e.getBoundingClientRect().height < 43).map((e) => e.outerHTML.slice(0, 80)));
      assert.deepEqual(small, [], `${path}: too small to touch`);
    }
    assert.deepEqual(page.problems, []);
  });
}

test("Pictures load when they are reached", async () => {
  const page = await open("/fa/web/", { viewport: { width: 390, height: 844 } });
  for (const img of await page.locator("img").all()) {
    await img.scrollIntoViewIfNeeded();
    await img.evaluate((e) => e.decode());
    assert.ok(await img.evaluate((e) => Math.abs(e.naturalWidth / e.naturalHeight - e.width / e.height) < 0.02), "wrong shape");
  }
});

test("Without JavaScript the whole text is there, in both languages", async () => {
  for (const [lang, last] of [["fa", "فولیو امروز کجاست"], ["en", "Where Folio is today"]]) for (const width of [390, 1280]) {
    const context = await browser.newContext({ javaScriptEnabled: false, viewport: { width, height: 800 } });
    contexts.push(context);
    const page = await context.newPage();
    await page.goto(`${URL_}/${lang}/`);
    assert.equal(await page.locator(".leaf").count(), 10);
    await page.getByRole("heading", { name: last }).click(); // Playwright clicks only what is visible and not covered.
    assert.equal(await page.locator("[data-theme-button]").isVisible(), false);
    assert.equal(await page.locator(".book-tools").isVisible(), false);
  }
});

for (const [lang, next, prev, label] of [["en", "ArrowRight", "ArrowLeft", (a, b) => `Pages ${a} and ${b} of 10`], ["fa", "ArrowLeft", "ArrowRight", (a, b) => `صفحه‌های ${a} و ${b} از 10`.replace(/\d/g, (d) => "۰۱۲۳۴۵۶۷۸۹"[d])]]) {
  test(`The book turns by scroll, key, button and focus (${lang})`, async () => {
    const page = await open(`/${lang}/`);
    const says = async (a) => { await still(page); assert.equal(await pagesLabel(page), label(a, a + 1)); };
    assert.ok(await page.evaluate(() => document.documentElement.classList.contains("turn")), "the text of a page does not fit at 1280 by 800");
    await says(1);
    await page.keyboard.press(next); await says(3);
    await page.keyboard.press(prev); await says(1);
    await page.locator("[data-next]").click(); await says(3);
    // Let go early: back it falls. Past the middle: it goes over.
    const step = await page.evaluate(() => (document.querySelector("[data-book]").offsetHeight - (innerHeight - 72)) / 4);
    await page.evaluate((y) => scrollTo(0, y), step * 1.4);
    await page.waitForTimeout(80);
    const middle = await page.evaluate(() => [...document.querySelectorAll(".leaf")].map((l) => l.style.transform));
    assert.ok(middle[4].startsWith("rotateY("), "the back of the page is not on its way");
    await page.screenshot({ path: join(OUT, `turn-${lang}.png`) });
    await says(3);
    await page.evaluate((y) => scrollTo(0, y), step * 1.6);
    await says(5);
    // Only one page can be clicked at a place, and it is the one that shows.
    const top = await page.evaluate(() => { const b = document.querySelector(".book").getBoundingClientRect(); return [0.25, 0.75].map((x) => [...document.querySelectorAll(".leaf")].indexOf(document.elementFromPoint(b.left + b.width * x, b.top + 60).closest(".leaf"))); });
    assert.deepEqual(top, lang === "en" ? [4, 5] : [5, 4]);
    // Links on the last page are reached with Tab, and the book opens there.
    await page.locator(".leaf").last().locator("a").first().focus();
    await says(9);
    assert.deepEqual(page.problems, []);
  });
}

test("A low laptop window still gets the open book, with nothing cut off", async () => {
  for (const lang of ["fa", "en"]) for (const [width, height] of [[1366, 650], [1280, 720], [1024, 768]]) {
    const page = await open(`/${lang}/`, { viewport: { width, height } });
    await page.waitForTimeout(150);
    assert.ok(await page.evaluate(() => document.documentElement.classList.contains("turn")), `${lang} ${width} by ${height}`);
    assert.equal(await page.evaluate(() => [...document.querySelectorAll(".leaf")].some((l) => l.scrollHeight > l.clientHeight + 1)), false, `${lang} ${width} by ${height}`);
  }
});

test("Reduced motion, a low window or very large letters: loose sheets, nothing cut off", async () => {
  const loose = async (page, why) => {
    await page.waitForTimeout(150);
    assert.equal(await page.evaluate(() => document.documentElement.classList.contains("turn")), false, why);
    assert.equal(await page.evaluate(() => [...document.querySelectorAll(".leaf")].some((l) => l.style.clipPath || l.scrollHeight > l.clientHeight + 1)), false, why);
  };
  await loose(await open("/fa/", { reducedMotion: "reduce" }), "reduced motion");
  await loose(await open("/en/", { viewport: { width: 1280, height: 500 } }), "low window");
  const page = await open("/en/");
  await page.addStyleTag({ url: "data:text/css,html{font-size:26px}" }).catch(() => undefined); // The policy refuses it; the next line does the same.
  await page.evaluate(() => { document.documentElement.style.fontSize = "28px"; dispatchEvent(new Event("resize")); });
  await loose(page, "large letters");
});

test("Theme and language are remembered, and the cover opens only once", async () => {
  const page = await open("/", { colorScheme: "light" });
  const paper = () => page.evaluate(() => getComputedStyle(document.documentElement).backgroundColor);
  await page.getByRole("link", { name: "فارسی" }).click();
  await page.waitForURL("**/fa/");
  const day = await paper();
  await button(page, "حالت شب").click();
  const night = await paper();
  assert.notEqual(day, night);
  await page.goto(URL_ + "/");
  await page.waitForURL("**/fa/");
  assert.equal(await paper(), night);
  await page.goto(URL_ + "/fa/privacy/");
  await page.getByRole("link", { name: "English" }).click();
  await page.waitForURL("**/en/privacy/");
  assert.equal(await button(page, "Day mode").count(), 1);
  assert.deepEqual(await page.evaluate(() => Object.keys(localStorage).sort()), ["folio-site-lang", "folio-site-theme"]);
  assert.equal((await page.context().cookies()).length, 0);
});

test("The reader opens from the site without signing in, and reads a book", async () => {
  const page = await open("/en/web/");
  await page.locator("main").getByRole("link", { name: "Open the reader" }).click();
  await page.waitForURL("**/read/");
  await page.getByTestId("import").setInputFiles({ name: "english.epub", mimeType: "application/epub+zip", buffer: englishEpub() });
  await button(page, "خواندن The Quiet Page").click();
  await page.locator(".reader-foot").waitFor();
  assert.deepEqual(page.problems, []);
  // The site says that the reader then opens without a connection, so it must also do so under /read/.
  await page.evaluate(() => navigator.serviceWorker.ready.then(() => undefined));
  await page.waitForTimeout(1500);
  await page.context().setOffline(true);
  await page.goto(URL_ + "/read/");
  await button(page, "خواندن The Quiet Page").waitFor();
});

test("The reader opens on the development server too", async () => {
  const page = await open("/fa/", {}, DEV);
  await page.locator(".leaf").first().getByRole("link", { name: "باز کردن خواننده" }).click();
  await page.waitForURL("**/read/");
  await page.getByTestId("import").waitFor({ state: "attached" });
  assert.equal((await page.request.get(DEV + "/read/..%2f..%2fpackage.json")).status(), 404);
  assert.deepEqual(page.problems, []);
});

test("In the build, the server pages say that sync is coming", async () => {
  for (const screen of ["connect", "devices", "storage", "export", "erase"]) {
    const page = await open(`/en/sync/${screen}/`);
    await page.waitForTimeout(100);
    assert.equal(await page.locator("h1").innerText(), "Sync is coming");
    assert.equal(await page.locator("input, form").count(), 0);
    assert.deepEqual(page.problems, []);
  }
});

test("The commands to run Folio read from left to right and can be copied whole", async () => {
  for (const lang of ["fa", "en"]) {
    const page = await open(`/${lang}/run/`, { viewport: { width: 390, height: 844 } });
    const code = page.locator("pre").first();
    assert.equal(await code.evaluate((e) => getComputedStyle(e).direction), "ltr");
    assert.equal(await code.evaluate((e) => e.textContent), "git clone https://github.com/farjadp/folio.git\ncd folio\nnpm ci\nnpm start");
    const ends = await page.locator("article section").evaluateAll((all) => all.map((s) => Math.round(s.firstElementChild.getBoundingClientRect().width)));
    assert.equal(new Set(ends).size, 1, `a command makes its column wider: ${ends}`);
  }
});

for (const lang of ["fa", "en"]) test(`Server screens with the fake service (${lang})`, async () => {
  const page = await open(`/${lang}/sync/devices/`, {}, DEV);
  const { SCREEN_WORDS } = await vite.ssrLoadModule("/src/sync/words.ts");
  const w = SCREEN_WORDS[lang];
  await page.getByTestId("fake").waitFor();
  await page.getByRole("link", { name: w.goConnect }).click();
  const code = page.getByLabel(w.code);
  await code.fill("https://a-real-server.org");
  await page.keyboard.press("Enter");
  await page.getByRole("alert").filter({ hasText: w.problems.code }).waitFor(); // Anything real is refused.
  assert.deepEqual(await faint(page), []);
  await code.fill("folio-test-code");
  await page.keyboard.press("Enter");
  await page.waitForURL("**/devices/");
  await page.locator("main li").nth(1).getByRole("button", { name: w.remove }).click();
  assert.equal(await page.evaluate(() => document.activeElement.textContent), w.keep, "focus is not on the safe answer");
  await page.locator("main li").nth(1).getByRole("button", { name: w.remove }).click();
  await page.getByText(w.removed).waitFor();
  assert.equal(await page.locator("main li").count(), 2);
  await page.getByRole("link", { name: w.screens.storage.title }).click();
  await page.locator("progress").waitFor();
  await page.getByRole("link", { name: w.screens.export.title }).click();
  const [file] = await Promise.all([page.waitForEvent("download"), button(page, w.download).click()]);
  assert.equal(JSON.parse(readFileSync(await file.path(), "utf8")).fake, true);
  // Disconnecting asks first, and connecting again with the address finds the same server.
  await button(page, w.disconnect).click();
  await button(page, w.disconnect).click();
  await page.waitForURL("**/connect/");
  await code.fill("https://folio.example/");
  await page.keyboard.press("Enter");
  await page.waitForURL("**/devices/");
  await page.locator("main li").nth(1).waitFor();
  assert.equal(await page.locator("main li").count(), 2);
  await page.getByRole("link", { name: w.screens.erase.title }).click();
  await page.getByLabel(w.typeAddress).fill("other.example");
  await button(page, w.eraseForever).click();
  await page.getByRole("alert").filter({ hasText: w.addressDiffers }).waitFor();
  assert.deepEqual(await faint(page), []);
  await page.getByLabel(w.typeAddress).fill("folio.example");
  await button(page, w.eraseForever).click();
  await page.getByText(w.erasedText).waitFor();
  assert.equal(await page.evaluate(() => sessionStorage.length), 0);
  assert.deepEqual(page.problems, []);
});

let passed = 0;
const only = process.argv[2];
const queue = tests.filter(([n]) => !only || n.includes(only));
const total = queue.length;
await Promise.all(Array.from({ length: 4 }, async () => {
  for (let next = queue.shift(); next; next = queue.shift()) {
    const [name, run] = next;
    let timer;
    try {
      await Promise.race([run(), new Promise((_, no) => { timer = setTimeout(() => no(new Error("test took over 60 s")), 60_000); })]);
      passed++;
      console.log("ok   ", name);
    } catch (e) {
      console.log("FAIL ", name, "\n", e.stack ?? e);
    }
    clearTimeout(timer);
  }
}));
console.log(`${passed}/${total} passed`);
for (const c of contexts) await c.close();
await browser.close();
await vite.close();
server.close();
process.exit(passed === total ? 0 : 1);
