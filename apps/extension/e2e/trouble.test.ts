import { mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { pathToFileURL } from "node:url";
import { afterAll, beforeAll, expect, it } from "vitest";
import { start, type Chrome } from "./browser";
import { library, pdf, serve, sha, website } from "./world";

const SHOTS = new URL("./out/", import.meta.url).pathname;
mkdirSync(SHOTS, { recursive: true });
const books = { a: pdf(14_000_000), b: pdf(), c: pdf(), d: pdf(), e: pdf(17_000_000) };
let site: Awaited<ReturnType<typeof website>>;
let lib: Awaited<ReturnType<typeof library>>;
let c: Chrome;
const folder = mkdtempSync(join(tmpdir(), "folio-saved-"));
beforeAll(async () => {
  site = await website(Object.fromEntries(Object.entries(books).map(([k, b]) => [`/${k}.pdf`, serve(b)])));
  lib = await library();
  c = await start("en");
});
afterAll(async () => {
  await c?.stop();
  await lib?.stop();
  site?.stop();
  rmSync(folder, { recursive: true, force: true });
});
const go = (name: string) => c.page.goto(`${site.url}/${name}.pdf`);
async function connect(code: string, lookFor = ".server") {
  const s = await c.settings();
  await s.fill("#code", code);
  await s.click("button.main");
  await s.waitForSelector(lookFor);
  return s;
}
const collect = async () => {
  await lib.ipad.syncNow();
  return lib.received.splice(0).map((r) => sha(r.file));
};

it("without a server keeps the book, saves it as a file, and forgets it then", async () => {
  await go("b");
  const p = await c.press();
  expect((await p.until("notConnected")).buttons).toEqual(["Connect", "Save the file"]);
  await p.picture(`${SHOTS}not-connected-en.png`);
  const cdp = await c.page.context().browser()!.newBrowserCDPSession();
  await cdp.send("Browser.setDownloadBehavior", { behavior: "allow", downloadPath: folder });
  await p.press("Save the file");
  await expect.poll(() => readdirSync(folder), { timeout: 5000 }).toEqual(["b.pdf"]);
  await expect.poll(() => sha(readFileSync(join(folder, "b.pdf")))).toBe(sha(books.b));
  await expect.poll(() => c.inWorker(() => chrome.action.getBadgeText({}))).toBe("");
});
it("refuses the library's own code and other text, and says so", async () => {
  const s = await connect(lib.libraryCode, ".note.bad");
  expect(await s.textContent(".note")).toContain("whole library");
  await s.fill("#code", "hello");
  await s.click("button.main");
  await s.getByText("This is not an add code").waitFor();
  lib.wire.cut = true;
  await s.fill("#code", await lib.addCode());
  await s.click("button.main");
  await s.getByText("The server did not answer").waitFor();
  lib.reopen();
  expect(await s.locator(".server").count()).toBe(0);
  await s.close();
});
it("sends what was waiting as soon as it is connected, and shows which server", async () => {
  await go("c");
  await (await c.press()).until("notConnected");
  const s = await connect(await lib.addCode());
  expect(await s.textContent(".server")).toContain(lib.host);
  await s.setViewportSize({ width: 900, height: 700 });
  await s.screenshot({ path: `${SHOTS}settings-en.png` });
  await s.close();
  await expect.poll(collect, { timeout: 10_000 }).toEqual([sha(books.c)]);
});
it("keeps the book when the connection breaks, and goes on with the missing part", async () => {
  await go("a");
  lib.wire.cutAfter = 2;
  const p = await c.press();
  const cut = await p.until("waiting");
  expect(cut.text).toContain("cannot be reached");
  await p.picture(`${SHOTS}offline-en.png`);
  expect(await c.inWorker(() => chrome.action.getBadgeText({}))).toBe("1");
  expect(await c.inWorker(async () => !!(await chrome.alarms.get("retry")))).toBe(true);
  const sent = (await lib.server.partNames()).filter((n) => n.startsWith("arrivals")).length;
  expect(sent).toBeGreaterThan(0);
  lib.reopen();
  await p.press("Try again");
  await p.until("sent");
  expect(lib.wire.puts).toBe(4 - sent);
  expect(await collect()).toEqual([sha(books.a)]);
});
it("goes on after the browser stopped the extension in the middle", async () => {
  await go("e");
  lib.wire.slow = 15;
  const p = await c.press();
  // Before the first part the book may not be safe in the extension yet.
  await expect.poll(async () => (await p.until("sending")).bar, { timeout: 10_000 }).toBeGreaterThan(0);
  const cdp = await c.page.context().browser()!.newBrowserCDPSession();
  const { targetInfos } = await cdp.send("Target.getTargets");
  await cdp.send("Target.closeTarget", { targetId: targetInfos.find((t) => t.type === "service_worker" && t.url.includes(c.id))!.targetId });
  lib.reopen();
  const s = await c.settings(); // Any page of the extension wakes it. In daily use the alarm does.
  await s.getByText("Waiting books").waitFor();
  expect(await s.evaluate(async () => !!(await chrome.alarms.get("retry")))).toBe(true);
  await s.getByRole("button", { name: "Try again" }).click();
  await s.getByText("Waiting books").waitFor({ state: "detached" });
  await s.close();
  expect(await collect()).toEqual([sha(books.e)]);
});
it("says when the owner removed it, keeps the book, and goes on with a new code", async () => {
  const device = (await lib.ipad.devices()).filter((d) => d.role === "add");
  for (const d of device) await lib.ipad.removeDevice(d.id);
  await go("d");
  const p = await c.press();
  const end = await p.until("notConnected");
  expect(end.text).toContain("This browser was disconnected");
  await p.picture(`${SHOTS}removed-en.png`);
  expect(await collect()).toEqual([]);
  await (await connect(await lib.addCode())).close();
  await expect.poll(collect).toEqual([sha(books.d)]);
});
it("opens a file from the disk, and explains the switch when it is off", async () => {
  const path = join(folder, "از دیسک.pdf");
  const bytes = pdf();
  writeFileSync(path, bytes);
  await c.page.goto(pathToFileURL(path).href);
  const ask = await c.press();
  expect((await ask.until("fileAsk")).buttons).toEqual(["Read this file"]);
  await ask.picture(`${SHOTS}file-ask-en.png`);
  await ask.press("Read this file");
  await ask.until("sent");
  expect((await c.inWorker(() => chrome.permissions.getAll())).origins).toEqual([]); // Given back at once.
  await lib.ipad.syncNow();
  const [got] = lib.received.splice(0);
  expect(sha(got!.file)).toBe(sha(bytes));
  expect(got!.arrival.source).toBeUndefined(); // The path on the disk stays private.

  const admin = await c.page.context().newPage();
  await admin.goto("chrome://extensions");
  // Without developer mode Chrome keeps an unpacked extension off after this change.
  await admin.evaluate(() => (chrome as any).developerPrivate.updateProfileConfiguration({ inDeveloperMode: true }));
  await admin.evaluate((id) => (chrome as any).developerPrivate.updateExtensionConfiguration({ extensionId: id, fileAccess: false }), c.id);
  await admin.close();
  // Chrome starts the extension again after this change.
  await expect.poll(async () => {
    const s = await c.settings().catch(() => undefined);
    const on = await s?.evaluate(() => chrome.extension.isAllowedFileSchemeAccess());
    await s?.close();
    return on;
  }, { timeout: 20_000 }).toBe(false);
  await c.page.reload();
  const p = await c.press();
  const end = await p.until("fileSwitch");
  expect(end.buttons).toEqual(["Open that page"]);
  await p.picture(`${SHOTS}file-switch-en.png`);
});
it("warns before it disconnects, and its key is dead afterwards", async () => {
  await go("b");
  await (await c.press()).until("sent");
  const s = await c.settings();
  await s.getByRole("button", { name: "Disconnect", exact: true }).click();
  await s.getByText("no device has picked up yet").waitFor();
  await s.getByRole("button", { name: "Disconnect and delete them" }).click();
  await s.getByText("Disconnected.").waitFor();
  await s.waitForSelector("#code");
  expect((await lib.ipad.devices()).filter((d) => d.role === "add")).toEqual([]);
  expect((await lib.server.partNames()).filter((n) => n.startsWith("arrivals"))).toEqual([]);
});
