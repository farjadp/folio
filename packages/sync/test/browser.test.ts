import { chromium, type Browser, type Page } from "playwright";
import { fileURLToPath } from "node:url";
import { build } from "vite";
import { afterAll, beforeAll, beforeEach, expect, it } from "vitest";

/** The IndexedDB part in a real browser. No server and no port: every request is answered here. */
const ORIGIN = "http://localhost:59331";
let browser: Browser;
let code: string;
let page: Page;
beforeAll(async () => {
  const out = await build({
    configFile: false, logLevel: "error",
    build: { write: false, minify: false, lib: { entry: fileURLToPath(new URL("page.ts", import.meta.url)), formats: ["es"], fileName: "page" } },
  });
  code = (Array.isArray(out) ? out[0]! : (out as Extract<typeof out, { output: unknown }>)).output[0].code;
  // FOLIO_CHROMIUM: a Chromium that is already here, instead of the build Playwright would download.
  browser = await chromium.launch({ executablePath: process.env.FOLIO_CHROMIUM });
}, 60_000);
afterAll(() => browser?.close());
beforeEach(async () => {
  // A new context has an empty database.
  const context = await browser.newContext();
  await context.route("**/*", (r) =>
    r.fulfill(r.request().url().endsWith("/page.js") ? { contentType: "text/javascript", body: code } : { contentType: "text/html", body: '<script type="module" src="/page.js"></script>' }),
  );
  page = await context.newPage();
  await page.goto(ORIGIN);
});
const run = (name: string, arg?: unknown) =>
  page.evaluate(([n, a]) => (window as unknown as { scenarios: Record<string, (a: unknown) => Promise<unknown>> }).scenarios[n as string]!(a), [name, arg]);

it("adds sync to an existing web library and syncs both ways", async () => {
  expect(await run("roundTrip")).toEqual({
    first: expect.objectContaining({ pushed: 2, pending: 0 }), arrived: ["یادداشت من"], here: ["n1", "n2"], there: ["n2"], original: "original", deletionsLeft: [],
  });
});
it("writes nothing when the reader changed a row meanwhile", async () => {
  expect(await run("allOrNothing")).toEqual({ ok: false, ids: ["b1", "n1"], cursor: 0, uploaded: 0 });
});
it("keeps keys across a reload without letting a script read them", async () => {
  await run("keepKeys");
  await page.reload();
  const r = (await run("useKeys")) as { size: number; exported: string[] };
  expect(r.size).toBe(3 + 28);
  expect(r.exported.length).toBeGreaterThan(0);
  expect(new Set(r.exported)).toEqual(new Set(["refused"]));
});
it("handles 20,000 strokes", async () => {
  const r = (await run("speed", 20_000)) as { equal: boolean };
  process.stdout.write(`20,000 strokes, times in ms: ${JSON.stringify(r)}\n`);
  expect(r.equal).toBe(true);
}, 60_000);
