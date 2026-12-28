import { FILE_PART, fileKey, partCount, toHex, type LibraryKeys } from "@folio/core";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { FolioSync } from "./client";
import { RemoteError } from "./remote";
import { makeBook, makeNote, MemoryFiles, MemoryLibrary, MemorySecrets, MemoryServer, minute } from "./testing";

const DAY = 86_400_000;
let server: MemoryServer;
let clock: number;
/** A file of one full part and a bit, and its book. */
const bytes = new Uint8Array(FILE_PART + 5).map((_, i) => i % 251);
const file = new Blob([bytes]);
let hash: string;
beforeEach(async () => {
  clock = Date.parse(minute(0));
  server = new MemoryServer();
  server.now = () => clock;
  hash = toHex(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes)));
});
const oops = () => {
  throw new RemoteError("offline");
};

async function device(user: string | undefined = "me", library = new MemoryLibrary(), files = new MemoryFiles()) {
  const secrets = new MemorySecrets();
  const signIn = (id: string) => secrets.set("session", { access: "a", refresh: "r", expiresAt: clock + 1e12, user: { id } });
  if (user) await signIn(user);
  const network: string[] = [];
  const sync = new FolioSync({
    server: { url: "http://test", key: "k" }, library, files, secrets, remote: server, now: () => clock, exclusive: (w) => w(),
    fetch: async (url) => (network.push(String(url)), new Response(null, { status: 204 })),
  });
  return { sync, library, files, secrets, network, signIn };
}
type Device = Awaited<ReturnType<typeof device>>;
const fill = (d: Device) => {
  d.library.put("book", makeBook("b1", {}, hash, bytes.length));
  d.library.put("annotation", makeNote("n1", "e-b1", "a thought"));
  d.files.files.set(hash, file);
};
/** One device with a book in the cloud, and the code for others. */
async function first() {
  const d = await device();
  fill(d);
  const { recoveryCode } = await d.sync.turnOn();
  expect((await d.sync.syncNow()).phase).toBe("idle");
  return { d, code: recoveryCode! };
}
async function second(code: string) {
  const d = await device();
  await d.sync.turnOn();
  expect(d.sync.status.phase).toBe("locked");
  expect(await d.sync.unlock(code)).toBe(true);
  expect((await d.sync.syncNow()).phase).toBe("idle");
  return d;
}

describe("an optional account", () => {
  it("asks nothing of the network before sync is on", async () => {
    const requests: string[] = [];
    server.before = (r) => void requests.push(r);
    const out = await device("");
    await out.secrets.set("session", undefined);
    fill(out);
    await out.sync.start();
    out.sync.changed();
    expect((await out.sync.syncNow()).phase).toBe("signedOut");
    await out.signIn("me");
    expect((await out.sync.syncNow()).phase).toBe("off");
    await out.sync.stop();
    expect([...requests, ...out.network]).toEqual([]);
    expect(server.records.size).toBe(0);
  });

  it("opens a second device with the recovery code only", async () => {
    const { code } = await first();
    const d = await device();
    expect(await d.sync.turnOn()).toEqual({});
    expect(d.library.current!.cursor).toBe(0);
    expect((await d.sync.syncNow()).phase).toBe("locked");
    expect(await d.sync.unlock("WRONG-WRONG")).toBe(false);
    expect(await d.sync.unlock("00000-00000-00000-00000-00000")).toBe(false);
    expect(await d.sync.unlock(code.toLowerCase())).toBe(true);
    await d.sync.syncNow();
    expect(d.library.all("annotation")).toHaveLength(1);
  });
  it("replaces the recovery code, and the old one stops working", async () => {
    const { d, code } = await first();
    const next = (await d.sync.changeRecoveryCode(code))!;
    const other = await device();
    await other.sync.turnOn();
    expect(await other.sync.unlock(code)).toBe(false);
    expect(await other.sync.unlock(next)).toBe(true);
  });
  it("never puts the code or a readable key on the server", async () => {
    const { code } = await first();
    expect(JSON.stringify(server.info)).not.toContain(code);
    expect(JSON.stringify(server.info)).not.toContain(code.replaceAll("-", ""));
  });

  it("signing out keeps the library, forgets the keys and stops sending", async () => {
    const { d, code } = await first();
    const before = d.library.picture();
    await d.sync.signOut();
    expect(d.sync.status.phase).toBe("signedOut");
    expect(d.library.picture()).toBe(before);
    expect(d.files.files.size).toBe(1);
    expect(d.secrets.values.size).toBe(0);
    const count = server.records.size;
    d.library.put("annotation", makeNote("n2", "e-b1", "while signed out"));
    d.library.remove("annotation", "n1");
    await d.sync.syncNow();
    expect(server.records.size).toBe(count);
    // The same person returns: what happened meanwhile is sent, the delete included.
    await d.signIn("me");
    await d.sync.turnOn();
    await d.sync.unlock(code);
    await d.sync.syncNow();
    const other = await second(code);
    expect(other.library.all("annotation")).toMatchObject([{ id: "n2" }]);
  });

  it("signs out without a connection too", async () => {
    const { d } = await first();
    server.before = oops;
    await d.sync.signOut();
    expect(d.sync.status.phase).toBe("signedOut");
    expect(d.library.all("book")).toHaveLength(1);
  });

  it("does not mix a library into another account without consent", async () => {
    const { d } = await first();
    await d.sync.signOut();
    server = new MemoryServer();
    const other = await device("someone-else", d.library, d.files);
    expect(await other.sync.turnOn()).toEqual({});
    expect(other.sync.status.phase).toBe("otherAccount");
    expect((await other.sync.syncNow()).phase).toBe("otherAccount");
    expect(server.info).toBeNull();
    expect((await other.sync.turnOn({ takeOver: true })).recoveryCode).toBeTruthy();
    expect((await other.sync.syncNow()).phase).toBe("idle");
    expect(server.records.size).toBe(2);
    expect(d.library.all("annotation")).toHaveLength(1);
  });

  it("deletes the account and everything in it, and leaves both libraries", async () => {
    const { d, code } = await first();
    const other = await second(code);
    await d.sync.deleteAccount();
    expect([server.accountDeleted, server.parts.size, server.records.size, server.info]).toEqual([true, 0, 0, null]);
    expect(d.library.all("annotation")).toHaveLength(1);
    // The other device does not quietly bring it all back.
    expect(await other.sync.syncNow()).toMatchObject({ phase: "off", problem: "libraryChanged" });
    expect(server.info).toBeNull();
    expect(other.library.all("annotation")).toHaveLength(1);
  });
  it("starts again with a new code after the old one was lost", async () => {
    const { d, code } = await first();
    const other = await second(code);
    await d.sync.deleteCloudCopy();
    await other.sync.syncNow();
    const again = await d.sync.turnOn();
    expect(again.recoveryCode).not.toBe(code);
    await d.sync.syncNow();
    other.library.put("annotation", makeNote("n5", "e-b1", "from the other"));
    await other.sync.turnOn();
    expect(other.sync.status.phase).toBe("locked");
    await other.sync.unlock(again.recoveryCode!);
    await other.sync.syncNow();
    await d.sync.syncNow();
    expect(d.library.picture()).toBe(other.library.picture());
    expect(d.library.all("annotation")).toHaveLength(2);
    // The files went up again as well.
    expect(server.parts.size).toBe(2);
  });
});

describe("status", () => {
  it("waits longer after each failure, and never says signed out when offline", async () => {
    const { d } = await first();
    server.before = oops;
    const waits: number[] = [];
    for (let i = 0; i < 12; i++) {
      const s = await d.sync.syncNow();
      expect(s).toMatchObject({ phase: "waiting", problem: "offline" });
      waits.push(s.retryAt! - clock);
    }
    expect(waits[0]).toBeLessThan(7_000);
    expect(waits[5]).toBeGreaterThan(waits[0]! * 8);
    expect(Math.max(...waits)).toBeLessThanOrEqual(15 * 60_000 * 1.25);
    server.before = undefined;
    expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", pending: 0, problem: undefined });
  });
  it("sends by itself, once, after the reader stops for a moment", async () => {
    const { d } = await first();
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    /** Lets encryption, which is not a timer, finish. */
    const until = async (done: () => boolean) => {
      for (let i = 0; i < 5000 && !done(); i++) await new Promise((ok) => setImmediate(ok));
      expect(done()).toBe(true);
    };
    let pushes = 0;
    let syncs = 0;
    server.before = (r) => void (r === "push" ? pushes++ : r === "open" && syncs++);
    try {
      await d.sync.start();
      await vi.advanceTimersByTimeAsync(0);
      await until(() => syncs === 1 && d.sync.status.phase === "idle");
      for (let i = 0; i < 5; i++) {
        d.library.put("annotation", makeNote("n1", "e-b1", `draft ${i}`, i));
        d.sync.changed();
        await vi.advanceTimersByTimeAsync(500);
      }
      expect([syncs, pushes]).toEqual([1, 0]);
      await vi.advanceTimersByTimeAsync(2000);
      await until(() => syncs === 2 && d.sync.status.phase === "idle");
      expect([pushes, d.sync.status.pending]).toEqual([1, 0]);
    } finally {
      vi.useRealTimers();
      await d.sync.stop();
    }
  });
  it("runs one sync at a time", async () => {
    const { d } = await first();
    expect(d.sync.syncNow()).toBe(d.sync.syncNow());
    await d.sync.syncNow();
  });
});

describe("book files", () => {
  it("arrive on another device exactly as they were", async () => {
    const { code } = await first();
    const other = await second(code);
    expect(other.files.files.size).toBe(0); // Only on request.
    await other.sync.download(other.library.get<ReturnType<typeof makeBook>>("book", "b1")!.edition);
    expect(new Uint8Array(await other.files.files.get(hash)!.arrayBuffer())).toEqual(bytes);
  });

  it("continue after an interruption with the missing part", async () => {
    const d = await device();
    fill(d);
    await d.sync.turnOn();
    const puts: number[] = [];
    let fail = true;
    server.before = (r) => {
      if (r !== "put") return;
      if (puts.length === 1 && fail) oops();
      puts.push(1);
    };
    expect(await d.sync.syncNow()).toMatchObject({ phase: "waiting", problem: "offline", filesPending: true, pending: 0 });
    expect(server.parts.size).toBe(1);
    // Another device sees the book at once and is told that its file is not complete.
    fail = false;
    expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", filesPending: false });
    expect(puts).toHaveLength(partCount(bytes.length));
    await d.sync.syncNow();
    expect(puts).toHaveLength(2);
  });
  it("say so when the upload has not finished", async () => {
    const { d, code } = await first();
    const last = [...server.parts.keys()].find((p) => p.endsWith("/1"))!;
    server.parts.delete(last);
    const other = await second(code);
    await expect(other.sync.download(d.library.get<ReturnType<typeof makeBook>>("book", "b1")!.edition)).rejects.toMatchObject({ problem: "notUploaded" });
    expect(other.files.files.size).toBe(0);
  });

  it("are refused when one byte changed or parts were swapped", async () => {
    const { d, code } = await first();
    const other = await second(code);
    const edition = d.library.get<ReturnType<typeof makeBook>>("book", "b1")!.edition;
    const [a, b] = [...server.parts.values()];
    const good = a!.bytes.slice();
    a!.bytes[100]! ^= 1;
    await expect(other.sync.download(edition)).rejects.toThrow();
    a!.bytes = b!.bytes;
    await expect(other.sync.download(edition)).rejects.toThrow();
    a!.bytes = good;
    // A record that names another file than the one it was sealed as.
    await expect(other.sync.download({ ...edition, sizeBytes: 5 })).rejects.toThrow();
    expect(other.files.files.size).toBe(0);
    await other.sync.download(edition);
    expect(other.files.files.size).toBe(1);
  });

  it("are not uploaded when the file here is missing or has another size", async () => {
    const d = await device();
    fill(d);
    d.files.files.set(hash, new Blob(["short"]));
    await d.sync.turnOn();
    expect((await d.sync.syncNow()).phase).toBe("idle");
    expect(server.parts.size).toBe(0);
  });

  it("are removed 30 days after their book, and never while another copy needs them", async () => {
    const { d, code } = await first();
    const keys = (await d.secrets.get<LibraryKeys>("libraryKeys"))!;
    d.library.put("book", makeBook("b2", { title: "Second copy" }, hash, bytes.length));
    d.library.remove("book", "b1");
    await d.sync.syncNow();
    clock += 31 * DAY;
    // Each fresh client cleans once.
    const later = await second(code);
    expect(server.parts.size).toBe(2);
    later.library.remove("book", "b2");
    await later.sync.syncNow();
    await second(code);
    expect(server.parts.size).toBe(2);
    clock += 31 * DAY;
    await second(code);
    expect([...server.parts.keys()].filter((p) => p.startsWith(`x${hash}`))).toEqual([]);
    expect(await server.files.list(await fileKey(keys, hash))).toEqual([]);
  });
});
