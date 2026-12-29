import { newSenderKey, newToken, writeConnection } from "@folio/core";
import { beforeEach, describe, expect, it } from "vitest";
import { MemorySecrets } from "../../../packages/sync/src/testing";
import { GetError, type Got } from "../src/get";
import { Jobs, type Step } from "../src/jobs";
import { texts, type Texts } from "../src/text";

/** The state machine alone. What the real server answers is tested end to end. */
const url = "https://folio.example.org";
const code = () => writeConnection({ kind: "add", url, device: crypto.randomUUID(), token: newToken(), key: newSenderKey() });
const got = (text: string): Got => ({ file: new Blob([`%PDF-1.7 ${text}`]), format: "pdf", header: null, url: "https://example.org/a.pdf?key=1" });
const from = { url: "https://example.org/a.pdf?key=1", title: "A" };
let refuse: { status: number; error: string } | "offline" | undefined;
let store: MemorySecrets;
let steps: Step["is"][];
let alarm: { ms: number | undefined; waiting: number } | undefined;
let asked: string[];
let onAsk: (() => void) | undefined;
const make = () =>
  new Jobs({
    store, show: (j) => steps.push(j.step.is), later: (ms, waiting) => (alarm = { ms, waiting }),
    fetch: async (address, init) => {
      onAsk?.();
      asked.push(`${init?.method} ${address}`);
      if (refuse === "offline") throw new TypeError();
      if (refuse) return Response.json({ error: refuse.error }, { status: refuse.status });
      return init?.method === "GET" ? Response.json({ waiting: false, parts: [] }) : new Response(null, { status: 204 });
    },
  });
beforeEach(() => {
  [store, steps, asked, refuse, alarm] = [new MemorySecrets(), [], [], undefined, undefined];
});

describe("a press", () => {
  it("goes through its steps and leaves nothing behind", async () => {
    const jobs = make();
    expect(await jobs.connect(code())).toBe("connected");
    expect(await jobs.run("tab/1", from, async () => got("x"))).toEqual({ is: "sent" });
    expect(steps.filter((s, i) => s !== steps[i - 1])).toEqual(["fetching", "sending", "sent"]);
    expect(alarm).toEqual({ ms: undefined, waiting: 0 });
    expect(asked.join()).not.toContain("key=1");
    expect(await jobs.run("tab/1", from, async () => got("x"))).toEqual({ is: "already" });
    expect(await jobs.send("tab/1")).toBe(true);
    expect(steps.at(-1)).toBe("sent");
    expect(await jobs.send("tab/1")).toBe(false); // The file is not kept.
  });
  it.each([
    ["offline", "offline"], [{ status: 507, error: "filesFull" }, "filesFull"], [{ status: 501, error: "noFiles" }, "noFiles"],
    [{ status: 429, error: "dayLimit" }, "dayLimit"], [{ status: 502, error: "?" }, "busy"],
  ] as const)("keeps the book when the server says %j, and sets the alarm", async (answer, why) => {
    const jobs = make();
    await jobs.connect(code());
    refuse = answer;
    expect(await jobs.run("tab/1", from, async () => got("x"))).toEqual({ is: "waiting", why });
    expect(alarm).toMatchObject({ ms: 300_000, waiting: 1 });
    refuse = undefined;
    await make().flush(); // The browser had stopped the extension meanwhile.
    expect(await jobs.waiting()).toEqual([]);
    expect(await jobs.run("tab/2", from, async () => got("x"))).toEqual({ is: "already" });
  });
  it("without a server keeps the book and does not ask anyone", async () => {
    const jobs = make();
    expect(await jobs.run("tab/1", from, async () => got("x"))).toEqual({ is: "notConnected" });
    expect(asked).toEqual([]);
    expect(alarm).toEqual({ ms: undefined, waiting: 1 });
    await jobs.drop((await jobs.waiting())[0]!.sha256);
    expect(alarm).toEqual({ ms: undefined, waiting: 0 });
  });
  it("sets the alarm before it sends, in case the browser stops it", async () => {
    const jobs = make();
    await jobs.connect(code());
    alarm = undefined;
    const seen: ({ ms: number | undefined } | undefined)[] = [];
    onAsk = () => seen.push(alarm);
    await jobs.run("tab/1", from, async () => got("x"));
    onAsk = undefined;
    expect(seen[0]).toMatchObject({ ms: 300_000 });
  });
  it("shows why a file was not read", async () => {
    for (const trouble of ["notABook", "tooLarge", "noAccess", "fileSwitch", "offline"] as const) {
      expect(await make().run("tab/1", from, () => Promise.reject(new GetError(trouble)))).toEqual({ is: trouble });
    }
    expect(await make().run("tab/1", from, () => Promise.reject(new Error("?")))).toEqual({ is: "stopped" });
  });
});
describe("connecting", () => {
  it("takes only an add code that the server knows", async () => {
    const jobs = make();
    expect(await jobs.connect("hello")).toBe("notACode");
    expect(await jobs.connect(`${url}/#add.1.2.3`)).toBe("notACode");
    expect(await jobs.connect(`${url}/#ABCDE-ABCDE-ABCDE-ABCDE-ABCDE`)).toBe("libraryCode");
    expect(asked).toEqual([]);
    refuse = { status: 401, error: "notConnected" };
    expect(await jobs.connect(code())).toBe("removed");
    refuse = "offline";
    expect(await jobs.connect(code())).toBe("unreachable");
    expect(await jobs.server()).toBeUndefined();
    refuse = { status: 501, error: "noFiles" };
    expect(await jobs.connect(code())).toBe("noFiles");
    expect(await jobs.server()).toBe(url);
  });
  it("when the owner removed it, forgets what it sent and keeps the book", async () => {
    const jobs = make();
    await jobs.connect(code());
    await jobs.run("tab/1", from, async () => got("x"));
    refuse = { status: 401, error: "notConnected" };
    expect(await jobs.run("tab/1", from, async () => got("y"))).toEqual({ is: "notConnected", removed: true });
    expect([await jobs.server(), (await jobs.waiting()).length, await store.get("sent")]).toEqual([undefined, 1, undefined]);
  });
  it("tells whether the server heard that it leaves", async () => {
    const jobs = make();
    await jobs.connect(code());
    refuse = "offline";
    expect(await jobs.disconnect()).toBe(false);
    await store.set("sender", undefined);
    refuse = undefined;
    await jobs.connect(code());
    refuse = { status: 401, error: "notConnected" };
    expect(await jobs.disconnect()).toBe(true);
    expect(await jobs.server()).toBeUndefined();
  });
});
it("has every text in both languages, with Persian digits and letters", () => {
  const all = (t: Texts) => JSON.stringify(t);
  expect(Object.keys(texts.fa)).toEqual(Object.keys(texts.en));
  expect(all(texts.fa)).not.toMatch(/[يك٠-٩—]/);
  expect(texts.fa.size(1_250_000)).toBe("۱٫۳ مگابایت");
  expect(texts.fa.size(7200)).toBe("۷ کیلوبایت");
  expect(texts.en.size(300)).toBe("1 KB");
});
