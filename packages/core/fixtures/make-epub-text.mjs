// Writes epub-text-v1.json: the text and the places the web reader itself finds in EPUB chapters. The iPad must find the same.
// Run from the repository root after a change in apps/web/src/epub.ts: node packages/core/fixtures/make-epub-text.mjs
// CHROMIUM may name another Chromium than the one Playwright expects.
import { spawn } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { makeTextAnchor } from "../src/locator.ts";

const root = fileURLToPath(new URL("../../../", import.meta.url));
const { chromium } = createRequire(root + "apps/web/package.json")("playwright");
const { zipSync, strToU8 } = createRequire(root + "apps/web/package.json")("fflate");

const xhtml = (body, head = "") => `<?xml version="1.0" encoding="utf-8"?>\n<!DOCTYPE html>\n<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops"><head><title>T</title>${head}</head><body>${body}</body></html>`;
const odd = {
  "line ends": xhtml("<p>one\r\ntwo\rthree\nfour</p>\r\n<p>five</p>"),
  "cdata and comments": xhtml("<p>a<!-- not here --><![CDATA[ <b>kept as text</b> & ]]>z</p><?note not here?>"),
  "dropped parts": xhtml("<p>in</p><script>out()</script><style>p{}</style><template><p>out</p></template><noscript>out</noscript><form><input value='out'/><p>in a form</p></form><select><option>out</option></select><textarea>out</textarea><p>end</p>"),
  "unknown tags": xhtml("<p>a <foo>kept <bar>inside</bar></foo> b</p><epub:switch><epub:case>one</epub:case><epub:default>two</epub:default></epub:switch>"),
  "svg and math": xhtml(`<p>x<svg xmlns="http://www.w3.org/2000/svg"><title>out</title><text>out</text></svg>y <math xmlns="http://www.w3.org/1998/Math/MathML"><semantics><mrow><mi>a</mi><mo>=</mo><mn>2</mn></mrow><annotation>out</annotation></semantics></math> z</p>`),
  "ruby and tables": xhtml("<p><ruby>漢<rp>(</rp><rt>kan</rt><rp>)</rp></ruby></p><table><caption>c</caption><tr><td>1</td><td>2</td></tr></table>"),
  "wide letters": xhtml("<p>🙂 family 👩‍👩‍👧 e\u0301 \u00a0nbsp &#x1F4D6; &amp; &lt;tag&gt;</p>"),
  "Persian": xhtml(`<p dir="rtl">می‌خواهم «کتاب» را در ۱۴۰۴ (2025) بخوانم؛ كتاب عربي هم هست.</p>`),
  "broken XML": `<html><head><title>t</title></head><body><p>first<p>second &nbsp; <b>bold<i>both</b>italic</i><br>line<table><tr><td>cell</table><div>after`,
  "named entity in XML": xhtml("<p>caf&eacute; &mdash; end</p>"),
  "no body": `<html xmlns="http://www.w3.org/1999/xhtml"><p>loose</p></html>`,
  "white space": xhtml("\n\n  <p>  a\t b </p>\n<pre>\n x\n  y</pre>\n"),
};
// The odd chapters as one book, so both readers go through their whole path.
const names = Object.keys(odd);
const files = {
  mimetype: "application/epub+zip",
  "META-INF/container.xml": `<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="b.opf" media-type="application/oebps-package+xml"/></rootfiles></container>`,
  "b.opf": `<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Odd</dc:title><dc:language>en</dc:language></metadata><manifest>${names.map((_, i) => `<item id="c${i}" href="c${i}.xhtml" media-type="application/xhtml+xml"/>`).join("")}</manifest><spine>${names.map((_, i) => `<itemref idref="c${i}"/>`).join("")}</spine></package>`,
  ...Object.fromEntries(names.map((n, i) => [`c${i}.xhtml`, odd[n]])),
};
const books = { odd: Buffer.from(zipSync(Object.fromEntries(Object.entries(files).map(([k, v]) => [k, strToU8(v)])), { mtime: "2026-01-01" })) };
for (const b of ["english", "persian", "rich", "old", "hostile"]) books[b] = readFileSync(`${root}apple/UITests/${b}.epub`);

const port = 4300 + (process.pid % 400);
const server = spawn("npx", ["vite", "--port", String(port), "--strictPort"], { cwd: root + "apps/web", stdio: "ignore", detached: true });
process.on("exit", () => { try { process.kill(-server.pid); } catch { /* already gone */ } });
const url = `http://localhost:${port}/`;
for (let i = 0; !(await fetch(url).then((r) => r.ok, () => false)); i++) {
  if (i > 200 || server.exitCode !== null) throw new Error("the web reader did not start");
  await new Promise((r) => setTimeout(r, 100));
}
const browser = await chromium.launch({ executablePath: process.env.CHROMIUM });
const page = await browser.newPage();
await page.goto(url);
const out = { note: "Made by make-epub-text.mjs with the web reader. Do not edit.", version: 1, books: [] };
for (const [name, bytes] of Object.entries(books)) {
  const { chapters, ...facts } = await page.evaluate(async (base64) => {
    const { Epub } = await import("/src/epub.ts");
    const book = new Epub(Uint8Array.from(atob(base64), (c) => c.charCodeAt(0)));
    const { title, author, language, toc, spine } = book;
    return { title, author, language, direction: book.direction ?? null, toc, chapters: spine.map((s, i) => ({ href: s.href, text: book.chapter(i).body.textContent })) };
  }, bytes.toString("base64"));
  out.books.push({
    name, ...facts,
    chapters: chapters.map(({ href, text }, i) => {
      // Highlights over the whole chapter, some across paragraphs, as the web reader saves them. Not half an emoji: JSON readers other than JavaScript refuse that.
      const places = [0.02, 0.31, 0.64, 0.97].map((at) => Math.floor(at * text.length)).map((start, k) => makeTextAnchor(text, start, Math.min(text.length, start + [3, 40, 200, 12][k]))).filter((a) => a.quote.trim() && [a.prefix, a.quote, a.suffix].every((s) => s.isWellFormed()));
      return { href, ...(name === "odd" ? { about: names[i], text } : {}), length: text.length, sha256: createHash("sha256").update(text).digest("hex"), places };
    }),
  });
}
await browser.close();
const path = fileURLToPath(new URL("epub-text-v1.json", import.meta.url));
writeFileSync(path, JSON.stringify(out, null, 1) + "\n");
writeFileSync(root + "apple/UITests/odd.epub", books.odd);
console.log(out.books.map((b) => `${b.name}: ${b.chapters.length} chapters`).join("\n"));
process.exit(0);
