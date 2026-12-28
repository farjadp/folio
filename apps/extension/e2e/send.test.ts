import { readFileSync, mkdirSync } from "node:fs";
import { afterAll, beforeAll, expect, it } from "vitest";
import { start, type Chrome } from "./browser";
import { epub, library, pdf, serve, sha, website, zip } from "./world";

/** The built extension in Chromium, the real server on this computer, and a website with books. */
export const SHOTS = new URL("./out/", import.meta.url).pathname;
mkdirSync(SHOTS, { recursive: true });
const books = { plain: pdf(300_000), secret: pdf(9_000_000), hidden: pdf(), large: pdf(60_000_000), epub: epub(), blob: pdf(7_000_000) };
let site: Awaited<ReturnType<typeof website>>;
let other: Awaited<ReturnType<typeof website>>;
let lib: Awaited<ReturnType<typeof library>>;
let c: Chrome;
beforeAll(async () => {
  other = await website({ "/far/book.epub": serve(books.epub, "application/epub+zip", { "access-control-allow-origin": "null" }) });
  site = await website({
    "/login": (_, res) => res.writeHead(200, { "set-cookie": "in=1; SameSite=Strict; HttpOnly", "content-type": "text/html" }).end("ok"),
    "/book.pdf": serve(books.plain),
    "/private": (req, res) => (req.headers.cookie === "in=1" ? serve(books.secret, "application/pdf", { "content-disposition": "inline; filename*=UTF-8''%D8%A2%DB%8C%DB%8C%D9%86%20%D8%AE%D9%88%D8%A7%D9%86%D8%AF%D9%86.pdf" })(req, res) : res.writeHead(403).end("no")),
    "/item/42": serve(books.hidden),
    "/large.pdf": serve(books.large),
    "/huge.pdf": (_, res) => {
      res.writeHead(200, { "content-type": "application/pdf", "content-length": 600_000_000 });
      res.write(books.plain);
    },
    "/page": serve(`<title>A page</title><a href="/dl/novel.epub">x</a>`, "text/html"),
    "/lie.pdf": serve("<!doctype html><title>Please sign in</title>", "application/pdf"),
    "/dl/novel.epub": serve(books.epub, "application/octet-stream", { "content-disposition": 'attachment; filename="My Novel.epub"' }),
    "/dl/office.epub": serve(zip(), "application/epub+zip"),
    "/blob": serve(`<script>fetch("/blobbed").then((r) => r.blob()).then((b) => (window.address = URL.createObjectURL(b)))</script>`, "text/html"),
    "/blobbed": serve(books.blob),
  });
  lib = await library();
  c = await start("fa");
  const s = await c.settings();
  await s.fill("#code", await lib.addCode());
  await s.click("button.main");
  await s.waitForSelector(".server");
  await s.close();
});
afterAll(async () => {
  await c?.stop();
  await lib?.stop();
  site?.stop();
  other?.stop();
});
const collect = async () => {
  await lib.ipad.syncNow();
  return lib.received.splice(0);
};
/** The menu itself belongs to the system and cannot be pressed from a test. A press on the button first gives the same access. */
async function menu(link: string) {
  await (await c.press()).until("notABook", "sent"); // For some seconds after a link the button still shows that link.
  await c.inWorker(async (linkUrl) => {
    await chrome.storage.session.clear();
    const [tab] = await chrome.tabs.query({ active: true });
    (chrome.contextMenus.onClicked as any).dispatch({ menuItemId: "send-link", linkUrl, pageUrl: tab!.url }, tab);
  }, link);
}
const result = async () => {
  for (let i = 0; i < 200; i++) {
    const jobs = Object.entries(await c.inWorker(() => chrome.storage.session.get())).filter(([k]) => k.startsWith("job/link/")).map(([, v]) => v as any);
    if (jobs[0] && !["fetching", "sending"].includes(jobs[0].step.is)) return jobs[0];
    await new Promise((r) => setTimeout(r, 50));
  }
  throw new Error("no result");
};

it("sends a PDF behind a sign-in with one press, showing how far it is, and the bytes stay the same", async () => {
  await c.page.goto(`${site.url}/login`);
  await c.page.goto(`${site.url}/private?token=very-secret`);
  lib.wire.slow = 6;
  const p = await c.press();
  const sending = await p.until("sending");
  expect(sending.text).toContain("در حال فرستادن");
  expect(sending.text).toContain("آیین خواندن");
  await p.picture(`${SHOTS}sending-fa.png`);
  const end = await p.until("sent");
  lib.reopen();
  expect(end.dir).toBe("rtl");
  await p.picture(`${SHOTS}sent-fa.png`);
  const [got, ...more] = await collect();
  expect(more).toEqual([]);
  expect(sha(got!.file)).toBe(sha(books.secret));
  expect(got!.arrival).toMatchObject({ title: "آیین خواندن", fileName: "آیین خواندن.pdf", format: "pdf", source: `${site.url}/private` });
  expect(await lib.server.everything()).not.toContain("very-secret");
  expect(p.problems).toEqual([]);
});
it("says when a book was sent before, and sends it again only when asked", async () => {
  await c.page.goto(`${site.url}/book.pdf`);
  await (await c.press()).until("sent");
  expect(await collect()).toHaveLength(1);
  const p = await c.press();
  expect((await p.until("already")).buttons).toEqual(["دوباره بفرست"]);
  await p.picture(`${SHOTS}already-fa.png`);
  await p.picture(`${SHOTS}already-fa-dark.png`, "dark");
  await p.press("دوباره بفرست");
  await p.until("sent");
  expect(await collect()).toEqual([]); // The library has it and drops the second one.
  expect(lib.books.all("book")).toHaveLength(2);
});
it("knows a book without any ending in its address", async () => {
  await c.page.goto(`${site.url}/item/42`);
  await (await c.press()).until("sent");
  expect((await collect())[0]!.arrival).toMatchObject({ format: "pdf", fileName: "42.pdf" });
});
it("refuses a web page without loading it again, and a page that only calls itself a PDF", async () => {
  await c.page.goto(`${site.url}/page`);
  site.asked.length = 0;
  const p = await c.press();
  await p.until("notABook");
  await p.picture(`${SHOTS}not-a-book-fa.png`);
  expect(site.asked.filter((a) => a === "/page")).toEqual([]);
  await c.page.goto(`${site.url}/lie.pdf`);
  await (await c.press()).until("notABook");
  await c.page.goto("chrome://version");
  await (await c.press()).until("notABook");
  expect(await collect()).toEqual([]);
});
it("sends a large book in parts, unchanged, and refuses one over the limit before loading it", async () => {
  await c.page.goto(`${site.url}/large.pdf`);
  const p = await c.press();
  const bars = new Set<number>();
  for (;;) {
    const { step, bar } = await p.look();
    if (step === "sending" && bar !== null) bars.add(bar);
    if (step === "sent") break;
    expect([undefined, "fetching", "sending"]).toContain(step);
  }
  expect(bars.size).toBeGreaterThan(3);
  const [got] = await collect();
  expect(sha(got!.file)).toBe(sha(books.large));
  await c.page.goto(`${site.url}/huge.pdf`, { waitUntil: "commit" });
  const big = await c.press();
  await big.until("tooLarge");
  await big.picture(`${SHOTS}too-large-fa.png`);
});
it("asks before it reads a file that a page made itself (blob:)", async () => {
  await c.page.goto(`${site.url}/blob`);
  await c.page.waitForFunction("window.address");
  const [tab] = await Promise.all([c.page.context().waitForEvent("page"), c.page.evaluate("void window.open(window.address)")]);
  await tab.waitForLoadState();
  const before = c.page;
  c.page = tab;
  try {
    const p = await c.press();
    expect((await p.until("siteAsk")).buttons).toEqual(["خواندن این فایل"]);
    await p.picture(`${SHOTS}site-ask-fa.png`);
  } finally {
    c.page = before;
    await tab.close();
  }
});
it("sends the EPUB behind a link from the menu, and not another zip", async () => {
  await c.page.goto(`${site.url}/page`);
  await menu(`${site.url}/dl/novel.epub`);
  expect((await result()).step.is).toBe("sent");
  const [got] = await collect();
  expect(got!.arrival).toMatchObject({ title: "My Novel", fileName: "My Novel.epub", format: "epub" });
  expect(sha(got!.file)).toBe(sha(books.epub));
  await menu(`${site.url}/dl/office.epub`);
  expect((await result()).step.is).toBe("notABook");
});
it("does not get a link on another site without the reader's yes", async () => {
  await c.page.goto(`${site.url}/page`);
  await c.inWorker(() => void ((chrome.permissions as any).request = async () => false));
  await menu(`${other.url}/far/book.epub`);
  expect((await result()).step.is).toBe("noAccess");
});
it("asks for no more than it needs, and holds no site afterwards", async () => {
  const m = JSON.parse(readFileSync(new URL("../dist/manifest.json", import.meta.url), "utf8"));
  expect(m.permissions).toEqual(["activeTab", "alarms", "contextMenus", "scripting", "storage", "unlimitedStorage"]);
  expect([m.host_permissions, m.content_scripts, m.web_accessible_resources, m.externally_connectable]).toEqual([undefined, undefined, undefined, undefined]);
  expect((await c.inWorker(() => chrome.permissions.getAll())).origins).toEqual([]);
  // Names of books are not kept on the disk after they are sent.
  expect(await c.inWorker(() => chrome.storage.local.get())).toEqual({ language: "fa" });
});
