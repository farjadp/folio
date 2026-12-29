import { afterEach, expect, it } from "vitest";
import { start, type Chrome } from "./browser";
import { library, pdf, serve, website } from "./world";

const SHOTS = new URL("./out/", import.meta.url).pathname;
let stops: (() => unknown)[] = [];
afterEach(async () => {
  for (const s of stops.reverse()) await s();
  stops = [];
});
async function against(options: Parameters<typeof library>[0]) {
  const [lib, site, c] = await Promise.all([library(options), website({ "/a.pdf": serve(pdf(3_000_000)) }), start("fa")]);
  stops.push(lib.stop, site.stop, c.stop);
  const s = await c.settings();
  await s.fill("#code", await lib.addCode());
  await s.click("button.main");
  await s.waitForSelector(".server");
  await c.page.goto(`${site.url}/a.pdf`);
  return { s, p: await (c as Chrome).press() };
}
it("says that a server without R2 keeps no books, already when connecting", async () => {
  const { s, p } = await against({ files: false });
  expect(await s.textContent(".note")).toContain("R2 خاموش است");
  expect((await p.until("waiting")).text).toContain("R2 خاموش است");
  await p.picture(`${SHOTS}no-r2-fa.png`);
  await s.reload();
  await s.setViewportSize({ width: 900, height: 860 });
  await s.waitForSelector("li");
  await s.screenshot({ path: `${SHOTS}settings-fa.png` });
});
it("says when the server is full, and keeps the book", async () => {
  const { p } = await against({ vars: { MAX_FILE_GB: "0.001" } });
  const end = await p.until("waiting");
  expect(end.text).toContain("سرور پر است");
  expect(end.buttons).toEqual(["دوباره امتحان کن", "ذخیرهٔ فایل"]);
  await p.picture(`${SHOTS}full-fa.png`);
});
