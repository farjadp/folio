import {
  FILE_PART, fileKey, joinProof, libraryKeys, newRecoveryCode, newToken, partCount, readConnection, sealRecord, setupValue, tokenHash, writeConnection, type Annotation, type Arrival,
  type LibraryKeys, type SheetAsset,
} from "@folio/core";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";
import { FolioSync } from "../src/client";
import { hashFile } from "../src/files";
import { acceptBooks, offerBook } from "../src/handoff";
import { remote } from "../src/remote";
import { Sender } from "../src/sender";
import { makeBook, makeItem, makeNote, makeNotebook, makePage, makeSheet, MemoryFiles, MemoryLibrary, MemorySecrets, WITHOUT_SHEETS } from "../src/testing";
import { startServer, type Server } from "./server";

/** The real client against the real server, both on this computer. */
const DAY = 86_400_000;
const setup = new MemorySecrets();
let server: Server;
let clock: number;
/** Asked before each request. Throw to cut the connection. */
let network: (request: string) => void;
/** Asked after the server has answered: the answer can be lost. */
let answers: (request: string) => void;
const bytes = new Uint8Array(FILE_PART + 5).map((_, i) => i % 251);
const file = new Blob([bytes]);
let hash: string;

const run = async (url: string, init?: RequestInit) => {
  const request = `${init?.method} ${new URL(url).pathname.slice(4)}`;
  network(request);
  const res = await fetch(url, init);
  answers(request);
  return res;
};
const cut = () => {
  throw new TypeError("cut");
};
beforeAll(async () => {
  hash = await hashFile(file);
  await setup.set("setupCode", newRecoveryCode());
  server = await startServer(await setupValue((await setup.get<string>("setupCode"))!));
});
afterAll(() => server.stop());
beforeEach(async () => {
  clock = Date.now();
  network = answers = () => undefined;
  await server.reset();
});

function device(name = "a device", library = new MemoryLibrary(), files = new MemoryFiles(), url = server.url) {
  const secrets = new MemorySecrets();
  const received: Arrival[] = [];
  const make = () =>
    new FolioSync({
      library, files, secrets, deviceName: name, now: () => clock, exclusive: (w) => w(), fetch: run,
      receive: async (f, a) => {
        received.push(a);
        files.files.set(a.sha256, f);
        library.put("book", makeBook(`b-${a.sha256.slice(0, 6)}`, { title: a.title, ...(a.source && { source: a.source }) }, a.sha256, a.sizeBytes));
        return "added";
      },
    });
  return { sync: make(), make, library, files, secrets, received, url };
}
type Device = ReturnType<typeof device>;
const fill = (d: Device) => {
  d.library.put("book", makeBook("b1", {}, hash, bytes.length));
  d.library.put("annotation", makeNote("n1", "e-b1", "a thought"));
  d.files.files.set(hash, file);
};
/** The owner's first device: it made the setup value that the server holds. */
async function first(d = device("iPad")) {
  await d.secrets.set("setupCode", await setup.get("setupCode"));
  fill(d);
  await d.sync.connect(d.url);
  expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", problem: undefined, filesPending: false });
  return { d, code: (await d.sync.connectionCode())! };
}
async function second(code: string, d = device("web")) {
  await d.sync.connect(code);
  expect((await d.sync.syncNow()).phase).toBe("idle");
  return d;
}
const problem = (p: string) => expect.objectContaining({ problem: p });
const book = (d: Device, id = "b1") => d.library.get<ReturnType<typeof makeBook>>("book", id)!;

describe("connecting", () => {
  it("asks nothing of the network before there is a server", async () => {
    const asked: string[] = [];
    network = (r) => void asked.push(r);
    const d = device();
    fill(d);
    await d.sync.start();
    d.sync.changed();
    expect((await d.sync.syncNow()).phase).toBe("notConnected");
    expect((await d.sync.prepareServer()).setupValue).toBe((await d.sync.prepareServer()).setupValue);
    await d.sync.stop();
    expect(asked).toEqual([]);
  });

  it("connects the second device with the one code", async () => {
    const { d, code } = await first();
    expect(readConnection(code)).toMatchObject({ kind: "library", url: server.url });
    await expect(device().sync.connect("WRONG-WRONG")).rejects.toEqual(problem("wrongCode"));
    await expect(device().sync.connect(`${server.url}/#00000-00000-00000-00000-00000`)).rejects.toEqual(problem("wrongCode"));
    // An address alone is only for the device that set the server up.
    await expect(device().sync.connect(server.url)).rejects.toEqual(problem("wrongCode"));
    const other = await second(code.toLowerCase());
    expect(other.library.picture()).toBe(d.library.picture());
    expect(await other.sync.connectionCode()).toBe(code);
  });

  it("belongs to whoever deployed it, not to whoever finds it first", async () => {
    const thief = device("thief");
    await thief.sync.prepareServer();
    await expect(thief.sync.connect(server.url)).rejects.toEqual(problem("wrongCode"));
    await expect(thief.sync.connect(writeConnection({ kind: "library", url: server.url, code: newRecoveryCode() }))).rejects.toEqual(problem("wrongCode"));
    // Knowing the setup value, which is no secret, does not help either.
    const value = await setupValue((await setup.get<string>("setupCode"))!);
    const asked = { device: crypto.randomUUID(), tokenHash: "a".repeat(64), keyId: "b".repeat(16), wrappedKey: "AAAA" };
    await expect(remote(server.url, undefined).connect({ ...asked, proof: value })).rejects.toEqual(problem("wrongCode"));
    await first();
  });

  it("lets two first devices connect at the same moment", async () => {
    const code = writeConnection({ kind: "library", url: server.url, code: (await setup.get<string>("setupCode"))! });
    const two = [device("a"), device("b")];
    const results = await Promise.allSettled(two.map((d) => d.sync.connect(code)));
    for (const [i, r] of results.entries()) if (r.status === "rejected") await two[i]!.sync.connect(code);
    two[0]!.library.put("book", makeBook("b1"));
    for (const d of [...two, ...two]) expect((await d.sync.syncNow()).phase).toBe("idle");
    expect(two[1]!.library.picture()).toBe(two[0]!.library.picture());
    expect(await two[0]!.sync.devices()).toHaveLength(2);
  });

  it("makes one device, not two, when the answer was lost", async () => {
    const { code } = await first();
    const d = device("web");
    answers = (r) => void (r === "POST connect" && cut());
    await expect(d.sync.connect(code)).rejects.toEqual(problem("offline"));
    expect(d.sync.status.phase).toBe("notConnected");
    answers = () => undefined;
    await d.sync.connect(code);
    expect((await d.sync.devices()).map((x) => x.name)).toEqual(["iPad", "web"]);
  });

  it("does not mix a library into another server without consent", async () => {
    const { d } = await first();
    const picture = d.library.picture();
    const code = newRecoveryCode();
    const other = await startServer(await setupValue(code));
    try {
      const line = writeConnection({ kind: "library", url: other.url, code });
      expect((await d.sync.connect(line)).phase).toBe("idle"); // Still the old one.
      expect(d.sync.status.server).toBe(server.url);
      await d.sync.disconnect();
      expect((await d.sync.connect(line)).phase).toBe("otherServer");
      expect((await d.sync.syncNow()).phase).toBe("otherServer");
      expect((await other.db.prepare("SELECT count(*) AS n FROM records").first())!.n).toBe(0);
      expect((await d.sync.connect(line, { takeOver: true })).phase).toBe("idle");
      expect((await d.sync.syncNow()).phase).toBe("idle");
      expect((await other.db.prepare("SELECT count(*) AS n FROM records").first())!.n).toBe(2);
      expect(d.library.picture()).toBe(picture);
      expect(await other.partNames()).toHaveLength(2);
    } finally {
      await other.stop();
    }
  });
  it("takes along what this app cannot show, but nothing that the reader deleted", async () => {
    const { d, code } = await first();
    d.library.put("sheet", makeSheet("s1", "e-b1", "words on a sheet"));
    d.library.put("sheetItem", makeItem("i1", "e-b1", "s1", { text: "in a box" }));
    d.library.put("notebook", makeNotebook("n1"));
    d.library.put("notebookPage", makePage("q1", "n1", "words in a notebook"));
    d.library.put("book", makeBook("b2", {}, "cd".repeat(32)));
    d.library.put("sheet", makeSheet("s2", "e-b2", "goes with its book"));
    await d.sync.syncNow();
    const web = await second(code, device("web", new MemoryLibrary(WITHOUT_SHEETS)));
    const next = newRecoveryCode();
    const other = await startServer(await setupValue(next));
    try {
      const line = writeConnection({ kind: "library", url: other.url, code: next });
      await web.sync.disconnect();
      web.library.remove("book", "b2"); // Not sent anywhere yet.
      await web.sync.connect(line, { takeOver: true });
      // The app may be closed right here.
      expect((await web.make().syncNow()).phase).toBe("idle");
      const phone = await second(line, device("iPhone"));
      expect([...phone.library.rows.keys()].sort()).toEqual(["annotation/n1", "book/b1", "notebook/n1", "notebookPage/q1", "sheet/s1", "sheetItem/i1"]);
      expect([...phone.library.entries.keys()]).toHaveLength(6);
    } finally {
      await other.stop();
    }
  });
  it("keeps what was written elsewhere when it returns to the earlier server", async () => {
    const { d, code } = await first();
    d.library.put("annotation", makeNote("n2", "e-b1", "same everywhere"));
    for (const text of ["second", "third"]) {
      d.library.put("annotation", makeNote("n1", "e-b1", text, 1));
      await d.sync.syncNow();
    }
    const next = newRecoveryCode();
    const other = await startServer(await setupValue(next));
    try {
      await d.sync.disconnect();
      await d.sync.connect(writeConnection({ kind: "library", url: other.url, code: next }), { takeOver: true });
      d.library.put("annotation", makeNote("n1", "e-b1", "written at the other server", 5));
      await d.sync.syncNow();
      await d.sync.disconnect();
      await d.sync.connect(code, { takeOver: true });
      await d.sync.syncNow();
      const notes = () => d.library.all<Annotation>("annotation").map((a) => a.personalText).sort();
      // What did not change is not doubled.
      expect([notes(), d.library.all("book").length]).toEqual([["same everywhere", "third", "written at the other server"], 1]);
      const phone = await second(code, device("iPhone"));
      expect(phone.library.picture()).toBe(d.library.picture());
    } finally {
      await other.stop();
    }
  });
});

describe("devices", () => {
  it("are listed by name, and a removed one stops but keeps its library", async () => {
    const { d, code } = await first();
    const phone = await second(code, device("iPhone"));
    const list = await d.sync.devices();
    expect(list.map(({ name, role, me }) => ({ name, role, me }))).toEqual([{ name: "iPad", role: "full", me: true }, { name: "iPhone", role: "full", me: false }]);
    await d.sync.removeDevice(list[1]!.id);
    const picture = phone.library.picture();
    phone.library.put("annotation", makeNote("n9", "e-b1", "typed after the removal"));
    expect(await phone.sync.syncNow()).toMatchObject({ phase: "notConnected", problem: "notConnected" });
    expect(phone.secrets.values.size).toBe(0);
    phone.library.remove("annotation", "n9");
    expect(phone.library.picture()).toBe(picture);
    await d.sync.syncNow();
    expect(d.library.all("annotation")).toHaveLength(1);
  });

  it("stay connected when the code changes, and the old code connects nobody", async () => {
    const { d, code } = await first();
    const web = await second(code);
    const next = await d.sync.changeCode();
    expect(next).not.toBe(code);
    await expect(device().sync.connect(code)).rejects.toEqual(problem("wrongCode"));
    web.library.put("annotation", makeNote("n2", "e-b1", "still connected"));
    expect((await web.sync.syncNow()).phase).toBe("idle");
    expect(await web.sync.connectionCode()).toBeUndefined(); // It says so instead of showing a dead code.
    await expect(web.sync.changeCode()).rejects.toEqual(problem("wrongCode"));
    const third = await second(next);
    expect(third.library.all("annotation")).toHaveLength(2);
  });
  it("know the right code even when the answer to a change was lost", async () => {
    const { d, code } = await first();
    answers = (r) => void (r === "POST code" && cut());
    await expect(d.sync.changeCode()).rejects.toEqual(problem("offline"));
    answers = () => undefined;
    const now = (await d.make().connectionCode())!;
    expect(now).not.toBe(code);
    await second(now);
    // And when the change itself never arrived.
    network = (r) => void (r === "POST code" && cut());
    await expect(d.sync.changeCode()).rejects.toEqual(problem("offline"));
    network = () => undefined;
    expect(await d.make().connectionCode()).toBe(now);
  });

  it("leave the server and come back, and nothing of the time between is lost", async () => {
    const { d, code } = await first();
    await d.sync.disconnect();
    expect(d.sync.status.phase).toBe("notConnected");
    expect([d.library.all("book").length, d.files.files.size, d.secrets.values.size]).toEqual([1, 1, 0]);
    d.library.put("annotation", makeNote("n2", "e-b1", "written alone"));
    d.library.remove("annotation", "n1");
    await d.sync.connect(code);
    await d.sync.syncNow();
    const other = await second(code);
    expect(other.library.all("annotation")).toMatchObject([{ id: "n2" }]);
    expect(await other.sync.devices()).toHaveLength(2);
  });
  it("leave without a connection too", async () => {
    const { d } = await first();
    network = cut;
    await d.sync.disconnect();
    expect(d.sync.status.phase).toBe("notConnected");
    expect(d.library.all("book")).toHaveLength(1);
  });
});

describe("erasing the server", () => {
  it("leaves nothing there and everything here, and the same code starts again", async () => {
    const { d, code } = await first();
    const other = await second(code);
    const picture = d.library.picture();
    await d.sync.eraseServer();
    expect(await server.partNames()).toEqual([]);
    for (const t of ["records", "devices", "library", "arrivals"]) expect((await server.db.prepare(`SELECT count(*) AS n FROM ${t}`).first())!.n, t).toBe(0);
    expect(d.library.picture()).toBe(picture);
    // The other device does not quietly bring it all back.
    expect(await other.sync.syncNow()).toMatchObject({ phase: "notConnected", problem: "notConnected" });
    expect(other.library.picture()).toBe(picture);
    // Still nobody else's server.
    const thief = device();
    await thief.sync.prepareServer();
    await expect(thief.sync.connect(server.url)).rejects.toEqual(problem("wrongCode"));
    await d.sync.connect(code);
    await d.sync.syncNow();
    other.library.put("annotation", makeNote("n5", "e-b1", "from the other"));
    await other.sync.connect(code);
    await other.sync.syncNow();
    await d.sync.syncNow();
    expect(d.library.picture()).toBe(other.library.picture());
    expect(d.library.all("annotation")).toHaveLength(2);
    expect(await server.partNames()).toHaveLength(2);
  });

  it("opens for a new setup value when code and devices are all lost, after a question", async () => {
    await first();
    // The server was claimed under a value that is no longer in Cloudflare's settings: what remains after the owner replaced it.
    await server.db.prepare("UPDATE owner SET setup = ?1, join_hash = ?1").bind("0".repeat(64)).run();
    const d = device("new iPad");
    await d.secrets.set("setupCode", await setup.get("setupCode"));
    await expect(d.sync.connect(server.url)).rejects.toEqual(problem("inUse"));
    expect(await server.partNames()).toHaveLength(2);
    await d.sync.connect(server.url, { replace: true });
    expect(await d.sync.devices()).toHaveLength(1);
    expect((await d.sync.syncNow()).phase).toBe("idle");
    expect([d.library.rows.size, await server.partNames()]).toEqual([0, []]);
  });
});

describe("status", () => {
  it("waits longer after each failure, and never says disconnected when offline", async () => {
    const { d } = await first();
    network = cut;
    const waits: number[] = [];
    for (let i = 0; i < 12; i++) {
      const s = await d.sync.syncNow();
      expect(s).toMatchObject({ phase: "waiting", problem: "offline" });
      waits.push(s.retryAt! - clock);
    }
    expect(waits[0]).toBeLessThan(7_000);
    expect(waits[5]).toBeGreaterThan(waits[0]! * 8);
    expect(Math.max(...waits)).toBeLessThanOrEqual(15 * 60_000 * 1.25);
    network = () => undefined;
    expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", pending: 0, problem: undefined });
  });
  it("sends by itself, once, after the reader stops for a moment", async () => {
    const { d } = await first();
    let pushes = 0;
    let syncs = 0;
    network = (r) => void (r === "POST push" ? pushes++ : r === "GET library" && syncs++);
    vi.useFakeTimers({ toFake: ["setTimeout", "clearTimeout"] });
    const until = async (done: () => boolean) => {
      for (let i = 0; i < 20_000 && !done(); i++) await new Promise((ok) => setImmediate(ok));
      expect(done()).toBe(true);
    };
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
  it("pauses and goes on", async () => {
    const { d } = await first();
    await d.sync.turnOff();
    expect((await d.sync.syncNow()).phase).toBe("off");
    await d.sync.turnOn();
    expect((await d.sync.syncNow()).phase).toBe("idle");
  });
  it("keeps notes flowing when there is no room for files, or no place for them at all", async () => {
    const code = newRecoveryCode();
    for (const [options, said] of [[{ vars: { MAX_FILE_GB: "0.005" } }, "filesFull"], [{ files: false }, "noFiles"]] as const) {
      const small = await startServer(await setupValue(code), options);
      try {
        const line = writeConnection({ kind: "library", url: small.url, code });
        const d = device();
        fill(d);
        if (said === "filesFull") {
          const big = new Uint8Array(FILE_PART + 900_000).fill(7);
          d.files.files.set("ef".repeat(32), new Blob([big]));
          d.library.put("book", makeBook("b2", {}, "ef".repeat(32), big.length));
        }
        await d.sync.connect(line);
        expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", problem: said, filesPending: true, pending: 0 });
        const other = await second(line);
        expect(other.library.picture()).toBe(d.library.picture());
      } finally {
        await small.stop();
      }
    }
  });
});

describe("margins and sheets", () => {
  it("pass through an app that cannot show them, unharmed", async () => {
    const { d, code } = await first();
    d.library.put("sheet", makeSheet("margin~e-b1~0", "e-b1", "در حاشیه"));
    await d.sync.syncNow();
    const web = await second(code, device("web", new MemoryLibrary(WITHOUT_SHEETS)));
    expect([web.library.all("sheet").length, web.library.entries.get("sheet/margin~e-b1~0")!.data]).toEqual([0, expect.objectContaining({ text: "در حاشیه" })]);
    web.library.put("annotation", makeNote("n7", "e-b1", "from the web"));
    await web.sync.syncNow();
    await d.sync.syncNow();
    expect(d.library.all("sheet")).toHaveLength(1);
  });
});

describe("pictures on a sheet", () => {
  const image = new Blob([bytes.slice(0, 5000)]);
  let asset: SheetAsset;
  beforeAll(async () => void (asset = { sha256: await hashFile(image), type: "image/jpeg", width: 100, height: 50, sizeBytes: image.size }));
  const place = (d: Device, id = "p1") => d.library.put("sheetItem", makeItem(id, "e-b1", "s1", { kind: "image", asset, updatedAt: new Date(clock).toISOString() }));
  async function withPicture() {
    const { d, code } = await first();
    d.library.put("sheet", makeSheet("s1", "e-b1", ""));
    for (const id of ["p1", "p2"]) place(d, id);
    d.files.images.set(asset.sha256, image);
    expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", filesPending: false });
    return { d, code };
  }
  const pictures = async () => (await server.partNames()).length - partCount(bytes.length);

  it("arrive by themselves, once for all items that show them, exactly as they were", async () => {
    const { code } = await withPicture();
    expect(await pictures()).toBe(1);
    const other = await second(code);
    expect(await hashFile(other.files.images.get(asset.sha256)!)).toBe(asset.sha256);
    expect(other.files.images.get(asset.sha256)!.type).toBe("image/jpeg");
    expect(other.files.files.size).toBe(0); // Books still wait for the reader.
    const asked: string[] = [];
    network = (r) => void asked.push(r);
    await other.sync.syncNow();
    expect(asked.filter((r) => r.includes("files/"))).toEqual([]);
  });
  it("are shared with a notebook, and stay while the notebook is in the bin", async () => {
    const { d, code } = await withPicture();
    d.library.put("notebook", makeNotebook("n1"));
    d.library.put("notebookPage", makePage("q1", "n1"));
    d.library.put("notebookItem", makeItem("i1", "n1", "q1", { kind: "image", asset }));
    await d.sync.syncNow();
    expect(await pictures()).toBe(1);
    d.library.remove("sheet", "s1");
    d.library.put("notebook", makeNotebook("n1", { deletedAt: new Date(clock).toISOString() }));
    await d.sync.syncNow();
    clock += 31 * DAY;
    const other = await second(code);
    expect([await pictures(), other.files.images.size]).toEqual([1, 1]);
    d.library.remove("notebook", "n1");
    await d.sync.syncNow();
    await second(code);
    expect(await pictures()).toBe(0);
  });
  it("can come after their item, and a damaged one keeps no other away", async () => {
    const { d, code } = await withPicture();
    const small = new Blob(["a second picture"]);
    const late = { ...asset, sha256: await hashFile(small), sizeBytes: small.size };
    d.library.put("sheetItem", makeItem("p3", "e-b1", "s1", { kind: "image", asset: late }));
    expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", filesPending: true });
    const before = await server.partNames();
    const other = await second(code);
    expect([[...other.files.images.keys()], other.library.all("sheetItem").length]).toEqual([[asset.sha256], 3]);
    d.files.images.set(late.sha256, small);
    await d.sync.syncNow();
    const [name] = (await server.partNames()).filter((n) => !before.includes(n));
    const good = new Uint8Array(await (await server.bucket.get(name!))!.arrayBuffer());
    await server.bucket.put(name!, good.map((b, i) => (i === 20 ? b ^ 1 : b)));
    other.files.images.clear();
    expect(await other.sync.syncNow()).toMatchObject({ phase: "idle", filesPending: true });
    expect([...other.files.images.keys()]).toEqual([asset.sha256]);
    await server.bucket.put(name!, good);
    expect(await other.sync.syncNow()).toMatchObject({ phase: "idle", filesPending: false });
    expect(other.files.images.size).toBe(2);
  });
  it("stay on the server while any item needs them, also for an app that cannot show sheets", async () => {
    const { d, code } = await withPicture();
    clock += 31 * DAY;
    d.library.remove("sheetItem", "p1");
    await d.sync.syncNow();
    const web = await second(code, device("web", new MemoryLibrary(WITHOUT_SHEETS)));
    expect([await pictures(), web.files.images.size]).toEqual([1, 0]);
    d.library.remove("sheet", "s1");
    await d.sync.syncNow();
    await second(code, device("web", new MemoryLibrary(WITHOUT_SHEETS)));
    expect(await pictures()).toBe(0);
    // Undone: the device that has the picture sends it again after its next start.
    d.library.put("sheet", makeSheet("s1", "e-b1", "", 9));
    place(d);
    const again = d.make();
    expect((await again.syncNow()).phase).toBe("idle");
    expect(await pictures()).toBe(1);
    expect((await second(code)).files.images.size).toBe(1);
  });
});

describe("book files", () => {
  it("arrive on another device exactly as they were", async () => {
    const { code } = await first();
    const other = await second(code);
    expect(other.files.files.size).toBe(0); // Only on request.
    await other.sync.download(book(other).edition);
    expect(new Uint8Array(await other.files.files.get(hash)!.arrayBuffer())).toEqual(bytes);
  });
  it("continue after an interruption with the missing part", async () => {
    const d = device();
    await d.secrets.set("setupCode", await setup.get("setupCode"));
    fill(d);
    await d.sync.connect(d.url);
    const puts: string[] = [];
    let fail = true;
    network = (r) => {
      if (!r.startsWith("PUT files")) return;
      if (puts.length === 1 && fail) cut();
      puts.push(r);
    };
    expect(await d.sync.syncNow()).toMatchObject({ phase: "waiting", problem: "offline", filesPending: true, pending: 0 });
    expect(await server.partNames()).toHaveLength(1);
    fail = false;
    expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", filesPending: false });
    expect(puts).toHaveLength(partCount(bytes.length));
    await d.sync.syncNow();
    expect(puts).toHaveLength(2);
    // Counted once each: two parts, with 28 bytes of seal around each.
    expect((await server.db.prepare("SELECT file_bytes AS n FROM library").first())!.n).toBe(bytes.length + 2 * 28);
  });
  it("say so when the upload has not finished", async () => {
    const { d, code } = await first();
    await server.bucket.delete((await server.partNames()).find((p) => p.endsWith("/1"))!);
    const other = await second(code);
    await expect(other.sync.download(book(d).edition)).rejects.toEqual(problem("notUploaded"));
    expect(other.files.files.size).toBe(0);
  });
  it("are refused when one byte changed or parts were swapped", async () => {
    const { d, code } = await first();
    const other = await second(code);
    const { edition } = book(d);
    const [a, b] = (await server.partNames()).sort() as [string, string];
    const read = async (name: string) => new Uint8Array(await (await server.bucket.get(name))!.arrayBuffer());
    const [good, tail] = [await read(a), await read(b)];
    const bad = good.slice();
    bad[100]! ^= 1;
    await server.bucket.put(a, bad);
    await expect(other.sync.download(edition)).rejects.toThrow();
    await server.bucket.put(a, tail);
    await expect(other.sync.download(edition)).rejects.toThrow();
    await server.bucket.put(a, good);
    await expect(other.sync.download({ ...edition, sizeBytes: 5 })).rejects.toThrow();
    expect(other.files.files.size).toBe(0);
    await other.sync.download(edition);
    expect(other.files.files.size).toBe(1);
  });
  it("are not uploaded when the file here is missing or has another size", async () => {
    const d = device();
    fill(d);
    d.files.files.set(hash, new Blob(["short"]));
    await d.secrets.set("setupCode", await setup.get("setupCode"));
    await d.sync.connect(d.url);
    expect((await d.sync.syncNow()).phase).toBe("idle");
    expect(await server.partNames()).toEqual([]);
  });
  it("are removed 30 days after their book, and never while another copy needs them", async () => {
    const { d, code } = await first();
    d.library.put("book", makeBook("b2", { title: "Second copy" }, hash, bytes.length));
    d.library.remove("book", "b1");
    await d.sync.syncNow();
    clock += 31 * DAY;
    const later = await second(code); // Each fresh client cleans once.
    expect(await server.partNames()).toHaveLength(2);
    later.library.remove("book", "b2");
    await later.sync.syncNow();
    await second(code);
    expect(await server.partNames()).toHaveLength(2);
    clock += 31 * DAY;
    await second(code);
    expect(await server.partNames()).toEqual([]);
    expect((await server.db.prepare("SELECT file_bytes AS n FROM library").first())!.n).toBe(0);
  });
});

const pdf = (text: string) => new Blob([`%PDF-1.7\n${text}`, new Uint8Array(FILE_PART)]);
const about = { title: "کتاب از وب", fileName: "book.pdf", source: "https://me:pw@example.org/a/book.pdf?token=abc#p2" };
const sender = (store = new MemorySecrets()) => Object.assign(new Sender({ store, fetch: run, now: () => clock }), { store });

describe("the browser extension", () => {
  it("adds a book with one click, and every device gets it", async () => {
    const { d, code } = await first();
    const other = await second(code);
    const ext = sender();
    const add = await d.sync.addExtension("Chrome");
    expect(await ext.connect(code)).toBe(false); // It must not hold the key to the library.
    expect(await ext.connect(add)).toBe(true);
    expect(await ext.add(pdf("one"), about)).toMatchObject({ added: "sent", status: { waiting: 0 } });
    expect((await d.sync.syncNow()).arrivalsWaiting).toBe(0);
    expect(d.received).toMatchObject([{ title: about.title, source: "https://example.org/a/book.pdf", format: "pdf" }]);
    await other.sync.syncNow();
    expect(other.received).toEqual([]); // As an ordinary book.
    expect(other.library.picture()).toBe(d.library.picture());
    expect((await server.partNames()).filter((p) => p.startsWith("arrivals"))).toEqual([]);
    expect((await d.sync.devices()).map((x) => [x.name, x.role])).toEqual([["iPad", "full"], ["web", "full"], ["Chrome", "add"]]);
    // Again: the library sees that it has this file.
    expect((await ext.add(pdf("one"), about)).added).toBe("sent");
    await other.sync.syncNow();
    expect([other.received.length, other.library.all("book").length]).toEqual([0, 2]);
    expect((await server.partNames()).filter((p) => p.startsWith("arrivals"))).toEqual([]);
  });
  it("sends the same file once, and not what is not a book", async () => {
    const { d } = await first();
    const ext = sender();
    await ext.connect(await d.sync.addExtension("Chrome"));
    expect((await ext.add(new Blob(["<!doctype html>"]), about)).added).toBe("notABook");
    const puts: string[] = [];
    network = (r) => void (r.startsWith("PUT") && puts.push(r));
    for (let i = 0; i < 2; i++) expect((await ext.add(pdf("one"), about)).added).toBe("sent");
    expect(puts).toHaveLength(2);
  });
  it("tells how far it is, also for parts that were there already", async () => {
    const { d } = await first();
    const { store } = sender();
    const seen: string[] = [];
    const ext = new Sender({ store, fetch: run, progress: (p) => seen.push(`${p.part}/${p.parts}`) });
    await ext.connect(await d.sync.addExtension("Chrome"));
    network = (r) => {
      if (r.startsWith("PUT") && r.endsWith("/1")) cut();
    };
    await ext.add(pdf("one"), about);
    network = () => undefined;
    await ext.sendWaiting();
    expect(seen).toEqual(["1/2", "1/2", "2/2"]);
  });
  it("keeps the book when offline or stopped, and goes on with the missing part", async () => {
    const { d } = await first();
    const ext = sender();
    network = cut;
    expect(await ext.add(pdf("one"), about)).toMatchObject({ added: "waiting", status: { connected: false, waiting: 1 } });
    network = () => undefined;
    await ext.connect(await d.sync.addExtension("Chrome"));
    const puts: string[] = [];
    network = (r) => {
      if (r.startsWith("PUT") && puts.push(r) === 2) cut();
    };
    expect(await ext.sendWaiting()).toMatchObject({ waiting: 1, problem: "offline" });
    await d.sync.syncNow();
    expect(d.received).toEqual([]); // Half a book is not shown.
    // The browser stopped the extension. A new one reads the same store.
    expect(await sender(ext.store).sendWaiting()).toEqual({ connected: true, waiting: 0 });
    expect(puts).toHaveLength(3);
    await d.sync.syncNow();
    expect(d.received).toHaveLength(1);
  });
  it("can do nothing but add: every other door is shut", async () => {
    const { d } = await first();
    const add = readConnection(await d.sync.addExtension("Chrome"))!;
    if (add.kind !== "add") throw new Error();
    const list = await d.sync.devices();
    const [name] = (await server.partNames())[0]!.split("/").slice(1) as [string];
    const lib = (await server.db.prepare("SELECT library FROM library").first())!.library;
    const doors = [
      "GET library", `GET pull?library=${lib}&after=0`, `POST push?library=${lib}&count=1`, "POST code", "GET devices", "POST devices", `PUT devices/${list[0]!.id}`, "PUT devices/me",
      `DELETE devices/${list[0]!.id}`, "GET files", `GET files/${name}`, `GET files/${name}/0`, `PUT files/${name}/9`, `DELETE files/${name}`, "DELETE everything",
      "GET arrivals", `GET arrivals/${add.device}/${name}/0`, `DELETE arrivals/${add.device}/${name}`, `GET arrivals/${name}/0`, `DELETE arrivals/${name}`,
    ];
    const before = await server.everything();
    for (const door of doors) {
      const [method, path] = door.split(" ") as [string, string];
      const res = await fetch(`${server.url}/v1/${path}`, { method, headers: { authorization: `Bearer ${add.token}` }, ...(/PUT|POST/.test(method) && { body: "{}" }) });
      expect([door, res.status, ((await res.json()) as { error: string }).error]).toEqual([door, 403, "notAllowed"]);
    }
    expect(await server.everything()).toBe(before);
    // It may leave by itself.
    await remote(server.url, add.token).removeDevice("me");
    expect(await d.sync.devices()).toHaveLength(1);
  });
  it("is told when it was removed, keeps its books, and what it had sent goes", async () => {
    const { d } = await first();
    const ext = sender();
    await ext.connect(await d.sync.addExtension("Chrome"));
    await ext.add(pdf("one"), about);
    const id = (await d.sync.devices())[1]!.id;
    await d.sync.removeDevice(id);
    expect((await server.partNames()).filter((p) => p.startsWith("arrivals"))).toEqual([]);
    expect(await ext.add(pdf("two"), about)).toMatchObject({ added: "waiting", status: { connected: false, waiting: 1, problem: "notConnected" } });
  });
  it("cannot pass off one file as another, or a damaged one", async () => {
    const { d } = await first();
    const c = readConnection(await d.sync.addExtension("Chrome"))!;
    if (c.kind !== "add") throw new Error();
    const keys = await libraryKeys(c.device.replaceAll("-", "").slice(0, 16), Uint8Array.from(Buffer.from(c.key, "hex")));
    const say: Arrival = { v: 1, title: "x", fileName: "x.pdf", format: "pdf", sha256: "12".repeat(32), sizeBytes: 9, at: new Date(clock).toISOString() };
    const api = remote(server.url, c.token).sender;
    for (const [key, meta] of [[await fileKey(keys, say.sha256), say], [await fileKey(keys, "34".repeat(32)), say]] as const) {
      await api.put(key, 0, new Uint8Array(37));
      await api.finish(key, await sealRecord(keys, key, JSON.stringify(meta)), 1);
    }
    expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", arrivalsWaiting: 0 });
    expect(d.received).toEqual([]);
    expect((await server.db.prepare("SELECT count(*) AS n FROM arrivals").first())!.n).toBe(0);
    await expect(api.finish("5".repeat(64), "1.a.b", 1)).rejects.toEqual(problem("notUploaded"));
  });
  it("keeps a book that a newer extension sealed, until an update can open it", async () => {
    const { d } = await first();
    const c = readConnection(await d.sync.addExtension("Chrome"));
    if (c?.kind !== "add") throw new Error("not an add code");
    const keys = await libraryKeys(c.device.replaceAll("-", "").slice(0, 16), Uint8Array.from(c.key.match(/../g)!, (x) => parseInt(x, 16)));
    const key = await fileKey(keys, "12".repeat(32));
    const api = remote(server.url, c.token).sender;
    await api.put(key, 0, new Uint8Array(37));
    await api.finish(key, `3.${keys.keyId}.AAAA`, 1);
    expect(await d.sync.syncNow()).toMatchObject({ phase: "idle", arrivalsWaiting: 1 });
    const kept = async () => (await server.db.prepare("SELECT body FROM arrivals").all()).results.map((r) => String(r.body));
    expect(await kept()).toHaveLength(1);
    // And today's extension seals so that yesterday's app can open it.
    const ext = sender();
    await ext.connect(await d.sync.addExtension("Edge"));
    await ext.add(pdf("one"), about);
    expect((await kept()).map((b) => b[0]).sort()).toEqual(["1", "3"]);
  });
  it("hands a book to the web reader on this computer without any server", async () => {
    const page = Object.assign(new EventTarget(), {
      location: { origin: "https://reader.example" },
      postMessage(data: unknown, origin: string) {
        if (origin === "https://reader.example") queueMicrotask(() => page.dispatchEvent(Object.assign(new Event("message"), { data, source: page, origin })));
      },
    });
    const window = page as unknown as Window;
    const ext = sender();
    await ext.add(pdf("one"), about);
    const [w] = await ext.waiting();
    const got: string[] = [];
    const offered = offerBook(w!.file, w!.arrival, window);
    setTimeout(() => acceptBooks(async (f, a) => (got.push(`${a.title} ${f.size}`), "added"), window), 700); // The page is slow.
    expect(await offered).toBe("added");
    expect(got).toEqual([`${about.title} ${w!.file.size}`]);
    await ext.taken(w!.arrival.sha256);
    expect((await ext.status()).waiting).toBe(0);
    // Another window, or a website that opened this one, gets nothing in.
    for (const forged of [{ source: {}, origin: "https://reader.example" }, { source: page, origin: "https://evil.example" }])
      page.dispatchEvent(Object.assign(new Event("message"), { data: { type: "folio/offer-book/1", id: "x", file: w!.file, arrival: w!.arrival }, ...forged }));
    expect(got).toHaveLength(1);
    expect(await offerBook(w!.file, w!.arrival, Object.assign(new EventTarget(), { location: page.location, postMessage() {} }) as unknown as Window, 50)).toBeUndefined();
  });
});

it("never holds a word, a name, a hash, a code, a key or a token", async () => {
  const { d, code } = await first();
  const ext = sender();
  const add = readConnection(await d.sync.addExtension("Chrome at home"))!;
  await ext.connect(writeConnection(add));
  await ext.add(pdf("one"), about);
  const seen = await server.everything();
  const keys = d.secrets.values.get("connection") as { token: string; code: string };
  if (add.kind !== "add") throw new Error();
  for (const secret of [
    "a thought", "Book b1", "b1.pdf", "iPad", "Chrome", "کتاب", "example.org", "annotation", hash, code.split("#")[1]!, keys.code, keys.token, add.token, add.key, await joinProof(keys.code),
  ]) expect(seen).not.toContain(secret);
  expect((d.secrets.values.get("libraryKeys") as LibraryKeys).keyId).toHaveLength(16);
  expect(seen).toContain(await tokenHash(keys.token));
  expect(newToken()).toHaveLength(64);
});
