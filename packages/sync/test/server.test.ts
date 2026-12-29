import { joinProof, newRecoveryCode, newToken, setupValue, tokenHash } from "@folio/core";
import { readFileSync } from "node:fs";
import { afterAll, beforeAll, beforeEach, describe, expect, it } from "vitest";
import { remote, type Change } from "../src/remote";
import { startServer, type Server } from "./server";

/** What the server does with requests that Folio itself would never send, and what its limits cost. */
const code = newRecoveryCode();
let server: Server;
beforeAll(async () => void (server = await startServer(await setupValue(code))));
afterAll(() => server.stop());
beforeEach(() => server.reset());

async function join(at = server) {
  const token = newToken();
  const asked = { proof: await joinProof(code), device: crypto.randomUUID(), tokenHash: await tokenHash(token), keyId: "a".repeat(16), wrappedKey: "AAAA" };
  const { info } = await remote(at.url, undefined).connect(asked);
  return { api: remote(at.url, token), token, info, library: info.library, asked };
}
const name = (i: number) => i.toString(16).padStart(64, "0");
const change = (i: number, base = 0, body = `1.x.${i}`): Change => ({ key: name(i), base, body });
const problem = (p: string) => expect.objectContaining({ problem: p });
const ask = (method: string, path: string, token?: string, body?: BodyInit) =>
  fetch(`${server.url}/${path}`, { method, headers: { ...(token && { authorization: `Bearer ${token}` }) }, ...(body !== undefined && { body }) });

describe("records", () => {
  it("are accepted together, each on its own merits, and a repeated request changes nothing", async () => {
    const { api, library } = await join();
    const three = [change(1), change(2), change(3)];
    const once = await api.push(library, three);
    expect(once).toEqual([1, 2, 3].map((i) => ({ key: name(i), ok: true, version: i })));
    expect(await api.push(library, three)).toEqual(once);
    const mixed = await api.push(library, [change(1, 1, "new"), change(2, 9, "stale"), change(3), change(4), change(5, 7, "of a record that is not here")]);
    expect(Object.fromEntries(mixed.map((r) => [Number.parseInt(r.key, 16), [r.ok, r.version]]))).toEqual({ 1: [true, 4], 2: [false, 2], 3: [true, 3], 4: [true, 5], 5: [false, 0] });
    const page = await api.pull(library, 0);
    expect(page.items.map((r) => [Number.parseInt(r.key, 16), r.version, r.body])).toEqual([[2, 2, "1.x.2"], [3, 3, "1.x.3"], [1, 4, "new"], [4, 5, "1.x.4"]]);
    expect([page.version, page.more]).toEqual([5, false]);
  });
  it("go in completely or not at all", async () => {
    const { api, library } = await join();
    await expect(api.push(library, [change(1), { key: "not a name", base: 0, body: "x" }])).rejects.toEqual(problem("failed"));
    expect((await api.pull(library, 0)).items).toEqual([]);
  });
  it("sent by many devices at once end in one order without gaps", async () => {
    const { api, library } = await join();
    const sent = await Promise.all(Array.from({ length: 12 }, (_, d) => api.push(library, Array.from({ length: 20 }, (_, i) => change(d * 20 + i)))));
    const versions = (await api.pull(library, 0)).items.map((r) => r.version);
    expect(versions).toEqual(Array.from({ length: 240 }, (_, i) => i + 1));
    // One record, twelve writers: exactly one wins.
    const { version } = sent[0]![0]!; // Not always 1: any of the devices can be first.
    const wins = (await Promise.all(Array.from({ length: 12 }, (_, d) => api.push(library, [change(0, version, `from ${d}`)])))).filter(([r]) => r!.ok);
    expect(wins).toHaveLength(1);
  });
  it("come in pages, large ones too", async () => {
    const { api, library } = await join();
    const big = "x".repeat(1_400_000);
    await api.push(library, [change(1, 0, big)]);
    await api.push(library, Array.from({ length: 400 }, (_, i) => change(i + 2)));
    const seen: number[] = [];
    let pages = 0;
    for (let after = 0, more = true; more; pages++) {
      const page = await api.pull(library, after);
      seen.push(...page.items.map((r) => r.version));
      after = seen.at(-1)!;
      more = page.more;
    }
    expect(seen).toEqual(Array.from({ length: 401 }, (_, i) => i + 1));
    expect(pages).toBe(3);
    await expect(api.push(library, [change(900, 0, "x".repeat(1_500_001))])).rejects.toEqual(problem("failed"));
  });
  it("of another library are not touched", async () => {
    const { api } = await join();
    await expect(api.push(crypto.randomUUID(), [change(1)])).rejects.toEqual(problem("libraryChanged"));
    await expect(api.pull(crypto.randomUUID(), 0)).rejects.toEqual(problem("libraryChanged"));
  });
});

describe("the door", () => {
  it("stays shut without a token, on every path", async () => {
    const { library } = await join();
    const before = await server.everything();
    const paths = ["library", "push", `pull?library=${library}&after=0`, "files", `files/${name(1)}`, `files/${name(1)}/0`, "devices", "devices/me", "arrivals", `arrivals/${name(1)}`, "code", "everything", "no-such-path"];
    for (const token of [undefined, "x", newToken(), "' OR 1=1 --"])
      for (const method of ["GET", "POST", "PUT", "DELETE"]) for (const p of paths) expect((await ask(method, `v1/${p}`, token, /P/.test(method) ? "{}" : undefined)).status, `${method} ${p}`).toBe(401);
    expect(await server.everything()).toBe(before);
  });
  it("answers a visitor without saying whose it is, and lets any website ask", async () => {
    const page = await ask("GET", "");
    expect([page.status, page.headers.get("access-control-allow-origin"), page.headers.get("access-control-allow-credentials")]).toEqual([200, "*", null]);
    const pre = await fetch(`${server.url}/v1/library`, { method: "OPTIONS", headers: { origin: "https://reader.example", "access-control-request-method": "GET", "access-control-request-headers": "authorization" } });
    expect([pre.status, pre.headers.get("access-control-allow-headers"), pre.headers.get("access-control-max-age")]).toEqual([204, "authorization, content-type", "86400"]);
  });
  it("refuses nonsense with a plain error", async () => {
    const { token, library } = await join();
    for (const [method, path, body] of [
      ["POST", "v1/connect", "[]"], ["POST", "v1/connect", "{"], ["POST", "v1/connect", '{"proof":1}'], ["POST", `v1/push?library=${library}&count=1`, "{not json"], ["POST", `v1/push?library=${library}&count=0`, "[]"],
      ["GET", `v1/pull?library=${library}&after=-1`], ["GET", `v1/pull?library=x&after=0`], ["PUT", `v1/files/${name(1)}/0`, ""], ["PUT", `v1/files/${name(1)}/x`, "a"], ["PUT", "v1/files/../owner/0", "a"], ["DELETE", "v1/devices/x"], ["POST", "v1/devices", "{}"],
    ] as const) {
      const res = await ask(method, path, token, body);
      expect([path, res.status >= 400 && res.status < 500, Object.keys((await res.json()) as object)]).toEqual([path, true, ["error"]]);
    }
    expect((await ask("PUT", `v1/files/${name(1)}/0`, token, new Uint8Array(4 * 1024 * 1024 + 29))).status).toBe(400);
  });
  it("cannot be claimed before the owner set it up", async () => {
    const bare = await startServer("paste the setup value that Folio shows");
    try {
      await expect(join(bare)).rejects.toEqual(problem("notSetUp"));
    } finally {
      await bare.stop();
    }
  });
  it("slows down guessing", async () => {
    const guarded = await startServer(await setupValue(code), { limits: true });
    try {
      await join(guarded);
      const wrong = await joinProof(newRecoveryCode());
      const guess = () => remote(guarded.url, undefined).connect({ proof: wrong, device: crypto.randomUUID(), tokenHash: "a".repeat(64), keyId: "a".repeat(16), wrappedKey: "AAAA" }).catch((e: { problem: string; retryAfterMs?: number }) => e);
      const said = [];
      for (let i = 0; i < 24; i++) said.push(await guess());
      expect(said.at(-1)).toMatchObject({ problem: "busy", retryAfterMs: 60_000 });
    } finally {
      await guarded.stop();
    }
  });
  it("writes no logs", () => {
    const source = readFileSync(new URL("../../../services/sync/src/worker.ts", import.meta.url), "utf8");
    expect(source).not.toMatch(/console\.|waitUntil\(fetch|\bfetch\((?!request)/);
    expect(readFileSync(new URL("../../../services/sync/wrangler.jsonc", import.meta.url), "utf8")).toMatch(/"observability": \{ "enabled": false \}/);
  });
});

it("turns Cloudflare's words about its limits into Folio's", async () => {
  // Not a plain import: the server has types of its own, which do not mix with the browser's.
  const worker = new URL("../../../services/sync/src/worker.ts", import.meta.url).href;
  const { reason } = (await import(/* @vite-ignore */ worker)) as { reason: (e: unknown) => { code: string; retryAfter?: number } };
  const said = (message: string) => reason(new Error(message));
  expect(said("D1_ERROR: You have exceeded D1's free tier daily row write limit.")).toMatchObject({ code: "dayLimit" });
  const wait = said("You have exceeded D1's free tier daily row read limit.").retryAfter!;
  expect(new Date(Date.now() + wait * 1000).getUTCHours()).toBe(0);
  expect(said("D1_ERROR: Exceeded maximum DB size.").code).toBe("full");
  expect(said("Your account has exceeded D1's maximum account storage limit").code).toBe("full");
  expect(said("D1 DB is overloaded. Too many requests queued.").code).toBe("busy");
  expect(said("something new").code).toBe("busy");
});

describe("files", () => {
  it("never pass the limit, also when many parts arrive at once", async () => {
    const small = await startServer(await setupValue(code), { vars: { MAX_FILE_GB: "0.00001" } }); // 10,000 bytes
    try {
      const { api } = await join(small);
      const results = await Promise.allSettled(Array.from({ length: 20 }, (_, i) => api.files.put(name(1), i, new Uint8Array(1000))));
      expect(results.filter((r) => r.status === "fulfilled")).toHaveLength(10);
      expect(results.find((r) => r.status === "rejected")).toMatchObject({ reason: { problem: "filesFull" } });
      expect(await small.partNames()).toHaveLength(10);
      await api.files.remove(name(1));
      await api.files.put(name(2), 0, new Uint8Array(9000));
      await api.files.put(name(2), 0, new Uint8Array(9000)).catch(() => undefined); // Already there: no room taken twice.
      expect((await api.open())!.fileBytes).toBe(9000);
    } finally {
      await small.stop();
    }
  });
});

it("stays within a day of the free plan on a first sync of 20,000 strokes", async () => {
  const { api, library } = await join();
  const body = "x".repeat(1900); // A sealed stroke of 40 points.
  const wrote = async () => {
    const r = await server.db.prepare("SELECT 1").all();
    return r.meta;
  };
  const one = await server.db.prepare("INSERT INTO records VALUES (999999, ?1, 'x')").bind(name(999_999)).run();
  await server.db.prepare("DELETE FROM records").run();
  const perRecord = one.meta.rows_written;
  let requests = 0;
  for (let i = 0; i < 20_000; i += 200, requests++) await api.push(library, Array.from({ length: 200 }, (_, j) => change(i + j, 0, body)));
  const { size_after } = await wrote();
  process.stdout.write(`20,000 strokes: ${requests} requests, ${perRecord} rows written per record, database ${(size_after / 1e6).toFixed(0)} MB\n`);
  expect(perRecord).toBeLessThanOrEqual(2);
  expect(size_after).toBeLessThan(100_000_000);
}, 60_000);
