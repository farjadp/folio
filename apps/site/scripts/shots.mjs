// Takes the web reader's screenshots for the site, from the sample books in apps/web/e2e/fixtures.mjs.
// Needs `npm run build -w @folio/web`. Writes PNG files to the folder given as the first argument; docs/14 says how they become WebP.
import { spawn } from "node:child_process";
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { chromium } from "playwright";
import * as fx from "../../web/e2e/fixtures.mjs";

const out = process.argv[2];
if (!out) throw new Error("usage: node scripts/shots.mjs <folder>");
mkdirSync(out, { recursive: true });
const port = 4617;
const url = `http://localhost:${port}/`;
const server = spawn("npx", ["vite", "preview", "--port", String(port), "--strictPort"], { cwd: join(import.meta.dirname, "../../web"), stdio: "ignore", detached: true });
process.on("exit", () => { try { process.kill(-server.pid); } catch { /* already gone */ } });
for (let i = 0; !(await fetch(url).then((r) => r.ok, () => false)); i++) {
  if (i > 200 || server.exitCode !== null) throw new Error("the web reader's preview did not start");
  await new Promise((r) => setTimeout(r, 100));
}
const browser = await chromium.launch();
const pdf = await fx.pdfs(browser);
const books = { "persian.epub": fx.persianEpub(), "english.epub": fx.englishEpub(), "margins.pdf": pdf.english, "حاشیه‌نویسی.pdf": pdf.persian };
const context = await browser.newContext({ viewport: { width: 1180, height: 820 }, deviceScaleFactor: 2 });
const page = await context.newPage();
const button = (name) => page.getByRole("button", { name, exact: true });
const shot = (name) => page.screenshot({ path: join(out, `${name}.png`) });
const open = async (title) => {
  await page.goto(url + "#/");
  await button(`خواندن ${title}`).click();
  await page.locator(".reader-foot").waitFor();
  await page.waitForTimeout(800);
};
const mark = async (words, root) => {
  const at = await page.evaluate(([words, root]) => {
    const w = document.createTreeWalker(document.querySelector(root), NodeFilter.SHOW_TEXT);
    while (w.nextNode()) {
      const i = w.currentNode.data.indexOf(words);
      if (i < 0) continue;
      const r = document.createRange();
      r.setStart(w.currentNode, i);
      r.setEnd(w.currentNode, i + words.length);
      const b = r.getClientRects()[0];
      return [b.left, b.right, b.top + b.height / 2];
    }
  }, [words, root]);
  if (!at) throw new Error(`not on the page: ${words}`);
  await page.mouse.move(at[1] - 1, at[2]);
  await page.mouse.down();
  await page.mouse.move(at[0] + 1, at[2], { steps: 6 });
  await page.mouse.up();
  await page.locator(".selection-bar").waitFor();
};

await page.goto(url);
// The public pictures show what everyone gets: notes without the bought handwriting fonts.
await page.evaluate(() => localStorage.setItem("folio-settings", JSON.stringify({ noteFont: "plain" })));
await page.reload();
for (const [name, buffer] of Object.entries(books)) {
  await page.getByTestId("import").setInputFiles({ name, buffer, mimeType: "application/octet-stream" });
  await page.locator(".toast", { hasText: "اضافه شد" }).last().waitFor();
  await page.waitForTimeout(300);
}
await open("آیین خواندن");
await mark("گفت‌وگویی آرام", ".book-doc");
await button("یادداشت").click();
await page.getByLabel("نوشتهٔ من").fill("برای همین آهسته می‌خوانم.");
await button("تمام").click();
await page.waitForTimeout(300);
await shot("web-epub");
await button("یادداشت‌ها").click();
await page.waitForTimeout(500);
await shot("web-notes");
await page.goto(url + "#/");
await page.reload();
await page.waitForTimeout(700);
await shot("web-library");
await page.setViewportSize({ width: 390, height: 844 });
await open("آیین خواندن");
await shot("web-phone");
await browser.close();
process.exit(0);
