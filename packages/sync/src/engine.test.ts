import { fileKey, libraryKeys, recordKey, sealRecord, type Annotation, type Book, type LibraryKeys, type MarginSheet, type Notebook, type NotebookPage, type NotebookPlace, type ReadingPosition, type SheetAsset, type SheetItem, type SheetStroke, type SyncType } from "@folio/core";
import { beforeAll, beforeEach, describe, expect, it } from "vitest";
import { SyncEngine } from "./engine";
import { RemoteError } from "./remote";
import { makeBook, makeItem, makeNote, makeNotebook, makePage, makePosition, makeSheet, makeSheetStroke, makeStroke, MemoryLibrary, MemoryServer, minute, WITHOUT_SHEETS } from "./testing";

let keys: LibraryKeys;
beforeAll(async () => void (keys = await libraryKeys("a".repeat(16), crypto.getRandomValues(new Uint8Array(32)))));

let server: MemoryServer;
let clock = 0;
beforeEach(async () => {
  clock = Date.parse(minute(100));
  server = new MemoryServer();
  await server.create(keys.keyId, "sealed");
});

/** One device: its library, and sync over it. */
function device(name: string, kinds?: readonly SyncType[]) {
  const library = new MemoryLibrary(kinds);
  library.current = { on: true, server: "s", library: server.info!.library, device: name, cursor: 0, unread: {}, reader: "" };
  const engine = new SyncEngine(library, server, () => clock);
  return { library, sync: async () => engine.sync((await server.open())!, keys), texts: () => library.all<Annotation>("annotation").map((a) => a.personalText).sort() };
}
type Device = ReturnType<typeof device>;
const settle = async (...devices: Device[]) => {
  for (let i = 0; i < 3; i++) for (const d of devices) await d.sync();
  for (const d of devices) {
    expect(d.library.picture()).toBe(devices[0]!.library.picture());
    expect([...d.library.entries.values()].filter((e) => e.dirty)).toEqual([]);
  }
};
/** Two devices that both have book b1 with one note. */
async function pair() {
  const ipad = device("ipad");
  const web = device("web");
  ipad.library.put("book", makeBook("b1"));
  ipad.library.put("annotation", makeNote("n1", "e-b1", "first"));
  await settle(ipad, web);
  return { ipad, web };
}
/** Seeded, so a failure can be repeated. */
const random = (seed: number) => () => {
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 2 ** 32;
};

const oops = () => {
  throw new RemoteError("offline");
};

describe("two devices", () => {
  it("carries a library to a new device, notes before their book or not", async () => {
    const { ipad, web } = await pair();
    // The book is edited last, so the server lists it after its notes. One record per page.
    ipad.library.put("book", { ...makeBook("b1"), title: "New title" });
    await settle(ipad, web);
    server.pageSize = 1;
    const phone = device("phone");
    const report = await phone.sync();
    expect(report).toMatchObject({ pulled: 2, pushed: 0, pending: 0 });
    expect(phone.library.picture()).toBe(ipad.library.picture());
  });

  it("joins notes, strokes and places made offline on both", async () => {
    const { ipad, web } = await pair();
    ipad.library.put("annotation", makeNote("n2", "e-b1", "from the iPad"));
    web.library.put("annotation", makeNote("n3", "e-b1", "from the web"));
    for (let i = 0; i < 3; i++) {
      ipad.library.put("ink", makeStroke(`i${i}`, "e-b1", i));
      web.library.put("ink", makeStroke(`w${i}`, "e-b1", i));
    }
    // Forty pages offline are one revision, so they do not outrank the place read later on the web.
    for (let page = 1; page <= 40; page++) ipad.library.put("position", makePosition("e-b1", page, page));
    web.library.put("position", makePosition("e-b1", 7, 90));
    await settle(ipad, web);
    expect(ipad.texts()).toEqual(["first", "from the iPad", "from the web"]);
    expect(ipad.library.all("ink")).toHaveLength(6);
    expect(ipad.library.get<ReadingPosition>("position", "e-b1")!.label).toBe("7");
  });

  it("keeps both versions of a note edited on both, as one copy everywhere", async () => {
    const { ipad, web } = await pair();
    ipad.library.put("annotation", makeNote("n1", "e-b1", "iPad version", 5));
    web.library.put("annotation", makeNote("n1", "e-b1", "web version", 9));
    await settle(ipad, web);
    expect(web.texts()).toEqual(["iPad version", "web version"]);
    expect(web.library.get<Annotation>("annotation", "n1")!.personalText).toBe("web version");
    const copy = web.library.all<Annotation>("annotation").find((a) => a.id !== "n1")!;
    expect(copy).toMatchObject({ id: "n1~ipad~2", conflictOf: "n1" });
    // The reader settles it by deleting the copy. It does not return.
    ipad.library.remove("annotation", copy.id);
    await settle(ipad, web);
    expect(web.texts()).toEqual(["web version"]);
  });

  it("joins edits of different fields of a book", async () => {
    const { ipad, web } = await pair();
    ipad.library.put("book", { ...makeBook("b1"), title: "Better title", updatedAt: minute(3) });
    web.library.put("book", { ...makeBook("b1"), favorite: true, updatedAt: minute(5) });
    await settle(ipad, web);
    expect(ipad.library.get<Book>("book", "b1")).toMatchObject({ title: "Better title", favorite: true });
  });

  it("makes one book of the same file imported separately, with the notes of both", async () => {
    const ipad = device("ipad");
    const web = device("web");
    for (const [d, id] of [[ipad, "b1"], [web, "b2"]] as const) {
      d.library.put("book", makeBook(id));
      d.library.put("annotation", makeNote(`n-${id}`, `e-${id}`, `note of ${id}`));
      d.library.put("position", makePosition(`e-${id}`, id === "b1" ? 3 : 8, id === "b1" ? 1 : 2));
    }
    await settle(ipad, web);
    expect(web.library.all("book")).toHaveLength(1);
    expect(web.texts()).toEqual(["note of b1", "note of b2"]);
    for (const a of web.library.all<Annotation>("annotation")) expect([a.editionId, a.locator.editionId]).toEqual(["e-b1", "e-b1"]);
    expect(web.library.all<ReadingPosition>("position").map((p) => p.label)).toEqual(["8"]);
  });
  it("leaves a second copy that the reader made on purpose", async () => {
    const { ipad, web } = await pair();
    web.library.put("book", makeBook("b2", { title: "Second copy" }));
    await settle(ipad, web);
    expect(ipad.library.all("book")).toHaveLength(2);
  });
});

describe("deleting", () => {
  it("removes a note on the other device", async () => {
    const { ipad, web } = await pair();
    ipad.library.remove("annotation", "n1");
    await settle(ipad, web);
    expect(web.texts()).toEqual([]);
  });
  it("keeps a note that the other device edited unseen", async () => {
    const { ipad, web } = await pair();
    ipad.library.remove("annotation", "n1");
    web.library.put("annotation", makeNote("n1", "e-b1", "still thinking", 9));
    await settle(ipad, web);
    expect(ipad.texts()).toEqual(["still thinking"]);
  });
  it("removes a book with everything in it", async () => {
    const { ipad, web } = await pair();
    web.library.put("position", makePosition("e-b1", 5, 5));
    ipad.library.remove("book", "b1");
    await settle(ipad, web);
    expect(web.library.rows.size).toBe(0);
  });
  it("brings the book back for a note the deleting device had not seen", async () => {
    for (const first of ["ipad", "web"] as const) {
      const both = await pair();
      const { ipad, web } = both;
      web.library.put("annotation", makeNote("n9", "e-b1", "unseen", 9));
      ipad.library.remove("book", "b1");
      await both[first].sync();
      await settle(ipad, web);
      expect(ipad.library.get<Book>("book", "b1")?.title).toBe("Book b1");
      expect(ipad.texts()).toEqual(["first", "unseen"]);
      server.records.clear();
      server.info = null;
      await server.create(keys.keyId, "sealed");
    }
  });
  it("brings the book back whole when it was only renamed elsewhere, but not a note deleted by itself", async () => {
    for (const first of ["ipad", "web"] as const) {
      const both = await pair();
      const { ipad, web } = both;
      ipad.library.put("annotation", makeNote("n2", "e-b1", "deleted by itself"));
      ipad.library.put("ink", makeStroke("s1", "e-b1"));
      ipad.library.put("position", makePosition("e-b1", 7, 3));
      ipad.library.put("sheet", makeSheet("s1", "e-b1", "sheet"));
      ipad.library.put("sheetInk", makeSheetStroke("k1", "e-b1", "s1"));
      await settle(ipad, web);
      ipad.library.remove("annotation", "n2");
      ipad.library.remove("book", "b1");
      web.library.put("book", { ...makeBook("b1"), title: "renamed", updatedAt: minute(5) });
      await both[first].sync();
      await settle(ipad, web);
      expect(ipad.library.get<Book>("book", "b1")?.title).toBe("renamed");
      expect([...ipad.library.rows.keys()].sort(), first).toEqual(["annotation/n1", "book/b1", "ink/s1", "position/e-b1", "sheet/s1", "sheetInk/k1"]);
      server = new MemoryServer();
      await server.create(keys.keyId, "sealed");
    }
  });
  it("does not take a half-sent delete for a conflict", async () => {
    const { ipad, web } = await pair();
    for (let i = 0; i < 250; i++) ipad.library.put("ink", makeStroke(`s${i}`, "e-b1", i));
    await settle(ipad, web);
    ipad.library.remove("book", "b1");
    let pushes = 0;
    server.before = (r) => void (r === "push" && ++pushes === 2 && oops());
    await expect(ipad.sync()).rejects.toThrow("offline");
    server.before = undefined;
    await web.sync();
    expect(web.library.all("book")).toHaveLength(1);
    await settle(ipad, web);
    expect(web.library.rows.size).toBe(0);
  });
  it("forgets the details of a deleted book after 30 days", async () => {
    const { ipad, web } = await pair();
    ipad.library.remove("book", "b1");
    await settle(ipad, web);
    expect(ipad.library.entries.get("book/b1")!.data).toBeDefined();
    clock += 31 * 86_400_000;
    await settle(ipad, web);
    expect(web.library.entries.get("book/b1")!.data).toBeUndefined();
  });
  it("fetches again what this device lost without a delete", async () => {
    const { ipad, web } = await pair();
    const before = web.library.picture();
    web.library.rows.clear();
    await settle(web, ipad);
    expect(web.library.picture()).toBe(before);
  });
  it("does not trouble the server with a book that came and went", async () => {
    const ipad = device("ipad");
    server.before = oops;
    ipad.library.put("book", makeBook("b1"));
    await expect(ipad.sync()).rejects.toThrow();
    server.before = undefined;
    ipad.library.remove("book", "b1");
    await ipad.sync();
    expect(server.records.size).toBe(0);
  });
});

describe("a bad connection", () => {
  it("hears every event twice, and old ones late, without a change", async () => {
    const { ipad, web } = await pair();
    const old = new Map([...server.records]);
    web.library.put("annotation", makeNote("n1", "e-b1", "newer", 9));
    await settle(ipad, web);
    const before = ipad.library.picture();
    const newest = server.records;
    // The same old records again, in reverse, under higher versions, as a confused server might send them.
    server.records = new Map([...old].reverse().map(([k, r]) => [k, { ...r, version: ++server.info!.version }]));
    await ipad.sync();
    expect(ipad.library.picture()).toBe(before);
    server.records = newest;
    ipad.library.current!.cursor = 0;
    await ipad.sync();
    expect(ipad.library.picture()).toBe(before);
  });

  it("recovers when the answer to a push is lost, even after another edit", async () => {
    const { ipad, web } = await pair();
    ipad.library.put("annotation", makeNote("n1", "e-b1", "second", 5));
    server.after = (r) => void (r === "push" && oops());
    await expect(ipad.sync()).rejects.toThrow("offline");
    server.after = undefined;
    await web.sync();
    expect(web.texts()).toEqual(["second"]);
    ipad.library.put("annotation", makeNote("n1", "e-b1", "third", 6));
    await settle(ipad, web);
    expect(web.texts()).toEqual(["third"]);
  });

  it("continues a download that stopped between pages", async () => {
    const { ipad } = await pair();
    for (let i = 0; i < 9; i++) ipad.library.put("ink", makeStroke(`s${i}`, "e-b1", i));
    await ipad.sync();
    server.pageSize = 2;
    const phone = device("phone");
    let pulls = 0;
    server.before = (r) => void (r === "pull" && ++pulls === 4 && oops());
    await expect(phone.sync()).rejects.toThrow("offline");
    expect(phone.library.current!.cursor).toBe(6);
    server.before = undefined;
    await phone.sync();
    expect(phone.library.picture()).toBe(ipad.library.picture());
  });

  it("never writes over an edit made while it was running", async () => {
    const { ipad, web } = await pair();
    web.library.put("annotation", makeNote("n1", "e-b1", "web version", 9));
    await web.sync();
    let once = true;
    ipad.library.beforeCommit = (b) => {
      if (once && b.rows?.length) {
        once = false;
        ipad.library.put("annotation", makeNote("n1", "e-b1", "typed at that moment", 9));
      }
    };
    await settle(ipad, web);
    expect(once).toBe(false);
    expect(web.texts()).toEqual(["typed at that moment", "web version"]);
  });

  it("needs a second round when another device was faster, but does not fetch everything again", async () => {
    const { ipad, web } = await pair();
    for (let i = 0; i < 250; i++) ipad.library.put("ink", makeStroke(`s${i}`, "e-b1", i));
    web.library.put("ink", makeStroke("s249", "e-b1", 7));
    const { push, pull } = server;
    let requests = 0;
    server.push = async (library, changes) => {
      if (++requests === 2) await web.sync();
      return push(library, changes);
    };
    const from: number[] = [];
    server.pull = (library, after) => (from.push(after), pull(library, after));
    const known = ipad.library.current!.cursor;
    expect(await ipad.sync()).toMatchObject({ pending: 0 });
    // The first push went through and the second met the other device's stroke.
    expect(requests).toBeGreaterThan(2);
    expect(known).toBeGreaterThan(0);
    expect(Math.min(...from)).toBe(known);
    await settle(ipad, web);
  });
});

describe("margins and sheets", () => {
  const MARGIN = "margin~e-b1~0";
  const sheets = (d: Device) => d.library.all<MarginSheet>("sheet").map((s) => `${s.kind}: ${s.text}`).sort();
  const inside = (d: Device) => [...d.library.all<SheetStroke>("sheetInk"), ...d.library.all<SheetItem>("sheetItem")];
  const PICTURE: SheetAsset = { sha256: "ab".repeat(32), type: "image/jpeg", width: 4, height: 3, sizeBytes: 10 };
  const strokes = (d: Device) => d.library.all<SheetStroke>("sheetInk").map((s) => s.id).sort();
  async function withMargin() {
    const { ipad, web } = await pair();
    ipad.library.put("sheet", makeSheet(MARGIN, "e-b1", "first"));
    ipad.library.put("sheetInk", makeSheetStroke("k1", "e-b1", MARGIN));
    await settle(ipad, web);
    return { ipad, web };
  }

  it("keep strokes from both devices, and both texts", async () => {
    const { ipad, web } = await withMargin();
    ipad.library.put("sheetInk", makeSheetStroke("k2", "e-b1", MARGIN));
    web.library.put("sheetInk", makeSheetStroke("k3", "e-b1", MARGIN));
    ipad.library.put("sheet", makeSheet(MARGIN, "e-b1", "on the iPad", 5));
    web.library.put("sheet", makeSheet(MARGIN, "e-b1", "on the web", 6));
    await settle(ipad, web);
    expect(strokes(web)).toEqual(["k1", "k2", "k3"]);
    expect(sheets(web)).toEqual(["margin: on the web", "sheet: on the iPad"]);
  });
  it("made on two devices for the same page become one margin", async () => {
    const { ipad, web } = await pair();
    for (const [d, id] of [[ipad, "a"], [web, "b"]] as const) {
      d.library.put("sheet", makeSheet(MARGIN, "e-b1", ""));
      d.library.put("sheetInk", makeSheetStroke(id, "e-b1", MARGIN));
    }
    await settle(ipad, web);
    expect([sheets(ipad), strokes(ipad)]).toEqual([["margin: "], ["a", "b"]]);
  });
  it("go with their book, and a deleted sheet takes its strokes", async () => {
    const { ipad, web } = await withMargin();
    ipad.library.put("sheet", makeSheet("s1", "e-b1", "inserted"));
    ipad.library.put("sheetInk", makeSheetStroke("k9", "e-b1", "s1"));
    await settle(ipad, web);
    web.library.remove("sheet", "s1");
    await settle(web, ipad);
    expect([sheets(ipad), strokes(ipad)]).toEqual([["margin: first"], ["k1"]]);
    web.library.remove("book", "b1");
    await settle(web, ipad);
    expect(ipad.library.rows.size).toBe(0);
  });
  it("return when something was written on them unseen", async () => {
    const { ipad, web } = await withMargin();
    ipad.library.remove("sheet", MARGIN);
    web.library.put("sheetInk", makeSheetStroke("k2", "e-b1", MARGIN));
    await settle(ipad, web);
    expect([sheets(ipad), strokes(ipad)]).toEqual([["margin: first"], ["k1", "k2"]]);
    // The same through a deleted book.
    ipad.library.remove("book", "b1");
    web.library.put("sheetInk", makeSheetStroke("k3", "e-b1", MARGIN));
    await settle(ipad, web);
    expect([ipad.library.all("book").length, strokes(ipad)]).toEqual([1, ["k1", "k2", "k3"]]);
  });
  it("show what arrived meanwhile when the reader takes a delete back", async () => {
    const { ipad, web } = await withMargin();
    for (const id of ["k2", "k3"]) web.library.put("sheetInk", makeSheetStroke(id, "e-b1", MARGIN));
    await web.sync();
    ipad.library.remove("sheet", MARGIN);
    // The delete is noted and one stroke is here, then the connection ends. Then the reader undoes the delete.
    server.pageSize = 1;
    let pulls = 0;
    server.before = (r) => void (r === "pull" && ++pulls === 2 && oops());
    await ipad.sync().catch(() => undefined);
    server.before = undefined;
    ipad.library.put("sheet", makeSheet(MARGIN, "e-b1", "first"));
    ipad.library.put("sheetInk", makeSheetStroke("k1", "e-b1", MARGIN));
    await settle(ipad, web);
    expect([sheets(ipad), strokes(ipad)]).toEqual([["margin: first"], ["k1", "k2", "k3"]]);
  });
  it("follow a book that both devices had imported, with the words of both margins", async () => {
    const [ipad, web] = [device("ipad"), device("web")];
    ipad.library.put("book", makeBook("b1"));
    ipad.library.put("sheet", makeSheet(MARGIN, "e-b1", "iPad words"));
    await ipad.sync();
    web.library.put("book", makeBook("b2"));
    web.library.put("sheet", makeSheet("margin~e-b2~0", "e-b2", "web words"));
    web.library.put("sheetInk", makeSheetStroke("k1", "e-b2", "margin~e-b2~0"));
    await web.sync();
    await settle(ipad, web);
    expect(ipad.library.all("book")).toHaveLength(1);
    expect(strokes(ipad)).toEqual(["k1"]);
    const text = ipad.library.all<MarginSheet>("sheet").map((s) => s.text).join();
    for (const words of ["iPad words", "web words"]) expect(text).toContain(words);
  });
  it("wait beside a library that cannot show them, and appear after its update", async () => {
    const { ipad, web } = await withMargin();
    const old = device("old", WITHOUT_SHEETS);
    await old.sync();
    old.library.put("annotation", makeNote("n5", "e-b1", "from the old app"));
    await settle(old);
    await settle(ipad, web);
    expect([sheets(old), strokes(old), sheets(ipad), strokes(ipad)]).toEqual([[], [], ["margin: first"], ["k1"]]);
    const updated = device("old");
    updated.library.rows = old.library.rows;
    updated.library.entries = old.library.entries;
    updated.library.current = old.library.current;
    await settle(updated, ipad);
    expect([sheets(updated), strokes(updated)]).toEqual([["margin: first"], ["k1"]]);
    // And before that, deleting the book there deletes them everywhere.
    const older = device("older", WITHOUT_SHEETS);
    await older.sync();
    older.library.remove("book", "b1");
    await older.sync();
    await settle(ipad, updated);
    expect(ipad.library.rows.size).toBe(0);
  });
  it("carry text boxes, pictures and stickers, and keep both texts of one box", async () => {
    const { ipad, web } = await withMargin();
    const items = (d: Device) => d.library.all<SheetItem>("sheetItem").map((i) => `${i.kind} ${i.text ?? i.asset?.sha256.slice(0, 2)} ${i.y}`).sort();
    ipad.library.put("sheetItem", makeItem("t1", "e-b1", MARGIN, { text: "first" }));
    ipad.library.put("sheetItem", makeItem("p1", "e-b1", MARGIN, { kind: "image", asset: PICTURE }));
    ipad.library.put("sheetItem", makeItem("u1", "e-b1", MARGIN, { kind: "hologram", text: "later" }));
    await settle(ipad, web);
    expect(items(web)).toEqual(["hologram later 0.25", "image ab 0.25", "text first 0.25"]);
    ipad.library.put("sheetItem", makeItem("t1", "e-b1", MARGIN, { text: "on the iPad", updatedAt: minute(5) }));
    web.library.put("sheetItem", makeItem("t1", "e-b1", MARGIN, { text: "on the iPhone", updatedAt: minute(6) }));
    ipad.library.put("sheetItem", makeItem("p1", "e-b1", MARGIN, { kind: "image", asset: PICTURE, y: 1.5, updatedAt: minute(6) }));
    web.library.put("sheetItem", makeItem("p1", "e-b1", MARGIN, { kind: "image", asset: PICTURE, y: 2, updatedAt: minute(5) }));
    await settle(ipad, web);
    expect(items(web)).toEqual(["hologram later 0.25", "image ab 1.5", "text on the iPad 0.375", "text on the iPhone 0.25"]);
    expect(items(ipad)).toEqual(items(web));
    web.library.remove("sheet", MARGIN);
    await settle(web, ipad);
    expect([sheets(ipad), strokes(ipad), items(ipad)]).toEqual([[], [], []]);
    // Placed unseen on a deleted sheet: the sheet returns for it.
    ipad.library.put("sheet", makeSheet("s1", "e-b1", "inserted"));
    await settle(ipad, web);
    ipad.library.remove("sheet", "s1");
    web.library.put("sheetItem", makeItem("t2", "e-b1", "s1", { text: "unseen" }));
    await settle(ipad, web);
    expect([sheets(ipad), items(ipad)]).toEqual([["sheet: inserted"], ["text unseen 0.25"]]);
  });
  it("lose nothing in random work on three devices, one of which cannot show them", async () => {
    for (let seed = 1; seed <= 60; seed++) {
      server = new MemoryServer();
      server.pageSize = 3;
      await server.create(keys.keyId, "sealed");
      const next = random(seed);
      const pick = <T>(xs: T[]) => xs[Math.floor(next() * xs.length)];
      const [a, b, old] = [device("A"), device("B"), device("C", WITHOUT_SHEETS)];
      a.library.put("book", makeBook("b1"));
      const alive = new Set<string>();
      const wentWithSheet = new Set<string>();
      for (let step = 0; step < 40; step++) {
        clock += 1000;
        const d = pick([a, b, old])!;
        const here = d.library.all<MarginSheet>("sheet");
        const action = next();
        if (action < 0.45 && d !== old) {
          if (!d.library.get("book", "b1")) continue;
          const id = pick([MARGIN, "s1", "s2"])!;
          if (!here.some((s) => s.id === id)) d.library.put("sheet", makeSheet(id, "e-b1", "", step));
          if (step % 3) d.library.put("sheetInk", makeSheetStroke(`k${step}`, "e-b1", id));
          else d.library.put("sheetItem", makeItem(`k${step}`, "e-b1", id));
          alive.add(`k${step}`);
        } else if (action < 0.52 && here.length) {
          const s = pick(here)!;
          for (const k of inside(d)) if (k.sheetId === s.id && alive.delete(k.id)) wentWithSheet.add(k.id);
          d.library.remove("sheet", s.id);
        } else {
          const fail = () => void (next() < 0.12 && oops());
          server.before = fail;
          server.after = fail;
          await d.sync().catch((e: unknown) => expect(e).toBeInstanceOf(RemoteError));
          server.before = server.after = undefined;
        }
      }
      for (let i = 0; i < 4; i++) for (const d of [a, b, old]) await d.sync();
      expect(b.library.picture(), `seed ${seed}`).toBe(a.library.picture());
      const ids = inside(a).map((x) => x.id);
      expect([...alive].filter((id) => !ids.includes(id)), `lost, seed ${seed}`).toEqual([]);
      expect(ids.filter((id) => !alive.has(id) && !wentWithSheet.has(id)), `returned, seed ${seed}`).toEqual([]);
      for (const k of inside(a)) expect(a.library.get("sheet", k.sheetId), `seed ${seed}`).toBeDefined();
      expect([...old.library.entries.values()].filter((e) => e.dirty), `seed ${seed}`).toEqual([]);
    }
  });
});

describe("notebooks", () => {
  const books = (d: Device) => d.library.all<Notebook>("notebook").map((n) => `${n.title}${n.deletedAt ? " (bin)" : ""}`).sort();
  const pages = (d: Device) => d.library.all<NotebookPage>("notebookPage").map((p) => p.text).sort();
  const strokes = (d: Device) => d.library.all<SheetStroke>("notebookInk").map((s) => s.id).sort();
  const edit = (d: Device, extra: Partial<Notebook>) => d.library.put("notebook", { ...d.library.get<Notebook>("notebook", "n1")!, ...extra });
  const write = (d: Device, id: string, extra: Partial<NotebookPage>) => d.library.put("notebookPage", { ...d.library.get<NotebookPage>("notebookPage", id)!, ...extra });
  const BIN = { deletedAt: minute(1), updatedAt: minute(1) };
  async function withNotebook() {
    const [ipad, phone] = [device("ipad"), device("phone")];
    ipad.library.put("notebook", makeNotebook("n1"));
    ipad.library.put("notebookPage", makePage("p1", "n1", "first"));
    ipad.library.put("notebookPage", makePage("p2", "n1", "second", { order: 2 }));
    ipad.library.put("notebookPlace", { notebookId: "n1", pageId: "p1", updatedAt: minute(0) });
    ipad.library.put("notebookInk", makeSheetStroke("k1", "n1", "p1"));
    ipad.library.put("notebookItem", makeItem("t1", "n1", "p1", { text: "box" }));
    await settle(ipad, phone);
    return { ipad, phone };
  }

  it("arrive whole, without a book, in any order, and a parent is written before what is in it", async () => {
    const { ipad } = await withNotebook();
    edit(ipad, { title: "renamed last" });
    await settle(ipad);
    server.pageSize = 1;
    const third = device("third");
    const seen = new Set<string>();
    third.library.beforeCommit = (b) => {
      for (const r of b.rows ?? []) {
        const { notebookId, sheetId } = r.data as { notebookId?: string; sheetId?: string };
        if (notebookId) expect(seen).toContain(`notebook/${notebookId}`);
        if (sheetId) expect(seen).toContain(`notebookPage/${sheetId}`);
        seen.add(`${r.type}/${r.id}`);
      }
    };
    await third.sync();
    expect(seen.size).toBe(6);
    expect(third.library.picture()).toBe(ipad.library.picture());
  });
  it("join a new name, a new order and a page put away with what was typed meanwhile", async () => {
    const { ipad, phone } = await withNotebook();
    edit(ipad, { title: "German", updatedAt: minute(3) });
    edit(phone, { order: -1, archived: true, updatedAt: minute(4) });
    write(ipad, "p1", { text: "first, and more", updatedAt: minute(3) });
    write(phone, "p1", { order: 1.5, folded: true, updatedAt: minute(4) });
    phone.library.put("notebookPlace", { notebookId: "n1", pageId: "p2", updatedAt: minute(4) });
    await settle(ipad, phone);
    expect(ipad.library.get("notebook", "n1")).toMatchObject({ title: "German", order: -1, archived: true });
    expect(ipad.library.get("notebookPage", "p1")).toMatchObject({ text: "first, and more", order: 1.5, folded: true });
    expect(ipad.library.get<NotebookPlace>("notebookPlace", "n1")!.pageId).toBe("p2");
    expect(pages(ipad)).toHaveLength(2);
  });
  it("keep both texts of a page and of a text box", async () => {
    const { ipad, phone } = await withNotebook();
    write(ipad, "p1", { text: "from the iPad", updatedAt: minute(3) });
    write(phone, "p1", { text: "from the iPhone", updatedAt: minute(4) });
    ipad.library.put("notebookItem", makeItem("t1", "n1", "p1", { text: "box A", updatedAt: minute(3) }));
    phone.library.put("notebookItem", makeItem("t1", "n1", "p1", { text: "box B", updatedAt: minute(4) }));
    await settle(ipad, phone);
    expect(pages(ipad)).toEqual(["from the iPad", "from the iPhone", "second"]);
    expect(ipad.library.all<SheetItem>("notebookItem").map((i) => i.text).sort()).toEqual(["box A", "box B"]);
  });
  it("go to the bin and come back, with everything in them", async () => {
    const { ipad, phone } = await withNotebook();
    edit(ipad, BIN);
    await settle(ipad, phone);
    expect([books(phone), pages(phone), strokes(phone)]).toEqual([["n1 (bin)"], ["first", "second"], ["k1"]]);
    edit(phone, { deletedAt: undefined, updatedAt: minute(2) });
    await settle(phone, ipad);
    expect(books(ipad)).toEqual(["n1"]);
    // Erased for good: everywhere, with all that was in it.
    edit(ipad, BIN);
    await settle(ipad, phone);
    phone.library.remove("notebook", "n1");
    await settle(phone, ipad);
    expect(ipad.library.rows.size).toBe(0);
    expect([...ipad.library.entries.values()].filter((e) => e.data && e.type !== "notebook" && e.type !== "notebookPage")).toEqual([]);
  });
  it("leave the bin for writing that the deleting device had not seen, whoever syncs first", async () => {
    for (const first of ["deleted", "written"]) {
      const { ipad, phone } = await withNotebook();
      edit(ipad, BIN);
      phone.library.put("notebookInk", makeSheetStroke("k2", "n1", "p2"));
      await settle(...(first === "deleted" ? [ipad, phone] : [phone, ipad]));
      expect([books(ipad), strokes(ipad)], first).toEqual([["n1"], ["k1", "k2"]]);
      // Opening it is not writing.
      edit(ipad, BIN);
      phone.library.put("notebookPlace", { notebookId: "n1", pageId: "p2", updatedAt: minute(9) });
      await settle(...(first === "deleted" ? [ipad, phone] : [phone, ipad]));
      expect(books(ipad), first).toEqual(["n1 (bin)"]);
      server = new MemoryServer();
      await server.create(keys.keyId, "sealed");
    }
  });
  it("return whole when one device erased them and another had brought them back", async () => {
    for (const first of ["erased", "back", "interrupted"]) {
      const { ipad, phone } = await withNotebook();
      const whole = phone.library.picture();
      edit(ipad, BIN);
      await settle(ipad, phone);
      ipad.library.remove("notebook", "n1");
      if (first === "interrupted") {
        // Only what was in it is gone from the server, and the phone looks at that moment.
        server.before = () => void (server.records.size && [...ipad.library.entries.values()].filter((e) => e.deleted && !e.dirty).length >= 2 && oops());
        const push = server.push;
        server.push = (library, changes) => push(library, changes.slice(0, 2));
        await ipad.sync().catch(() => undefined);
        server.push = push;
        server.before = undefined;
        await phone.sync();
        expect(books(phone)).toEqual(["n1 (bin)"]);
      }
      edit(phone, { deletedAt: undefined, updatedAt: minute(0) });
      await settle(...(first === "back" ? [phone, ipad] : [ipad, phone]));
      expect(ipad.library.picture(), first).toBe(whole);
      server = new MemoryServer();
      await server.create(keys.keyId, "sealed");
    }
  });
  it("return, and not into the bin, for words unseen by the device that erased them", async () => {
    const { ipad, phone } = await withNotebook();
    edit(ipad, BIN);
    await settle(ipad, phone);
    write(phone, "p2", { text: "written in the bin", updatedAt: minute(5) });
    ipad.library.remove("notebook", "n1");
    await settle(ipad, phone);
    expect([books(ipad), pages(ipad), strokes(ipad)]).toEqual([["n1"], ["first", "written in the bin"], ["k1"]]);
    // The same for one page.
    ipad.library.remove("notebookPage", "p1");
    phone.library.put("notebookItem", makeItem("t2", "n1", "p1", { text: "unseen" }));
    await settle(ipad, phone);
    expect([pages(ipad), strokes(ipad)]).toEqual([["first", "written in the bin"], ["k1"]]);
  });
  it("wait beside an app that cannot show them, and a lost row is not a delete", async () => {
    const { ipad, phone } = await withNotebook();
    const old = device("old", WITHOUT_SHEETS);
    await settle(old);
    expect([old.library.rows.size, old.library.entries.size]).toEqual([0, 6]);
    phone.library.rows.clear();
    await settle(phone, ipad);
    expect([books(phone), pages(phone), strokes(phone)]).toEqual([["n1"], ["first", "second"], ["k1"]]);
  });
  it("lose no typed word in random work on three devices, one of which cannot show them", async () => {
    let erased = 0;
    for (let seed = 1; seed <= 300; seed++) {
      server = new MemoryServer();
      server.pageSize = 3;
      await server.create(keys.keyId, "sealed");
      const next = random(seed);
      const pick = <T>(xs: T[]) => xs[Math.floor(next() * xs.length)]!;
      const [a, b, old] = [device("A"), device("B"), device("C", WITHOUT_SHEETS)];
      a.library.put("notebook", makeNotebook("n1"));
      const text = (d: Device) => [...d.library.all<NotebookPage>("notebookPage"), ...d.library.all<SheetItem>("notebookItem")].map((x) => x.text).join(" ").split(" ").filter(Boolean);
      const alive = new Set<string>();
      for (let step = 0; step < 50; step++) {
        clock += 1000;
        const d = pick([a, b, old]);
        const here = d.library.all<NotebookPage>("notebookPage");
        const book = d.library.get<Notebook>("notebook", "n1");
        const now = { updatedAt: new Date(clock).toISOString() };
        const action = next();
        const word = `w${step}`;
        if (action < 0.3 && book) {
          if (here.length < 2) d.library.put("notebookPage", makePage(`p${step}`, "n1", word, now));
          else if (next() < 0.5) {
            const p = pick(here);
            write(d, p.id, { text: `${p.text} ${word}`.trim(), ...now });
          }
          else d.library.put("notebookItem", makeItem(`t${step}`, "n1", pick(here).id, { text: word, ...now }));
          for (const w of text(d)) alive.add(w);
        } else if (action < 0.36 && here.length) write(d, pick(here).id, { order: step, folded: next() < 0.5, ...now });
        else if (action < 0.42 && book) edit(d, { deletedAt: book.deletedAt ? undefined : now.updatedAt, ...now });
        else if (action < 0.47 && book?.deletedAt) {
          for (const w of text(d)) alive.delete(w);
          d.library.remove("notebook", "n1");
          erased++;
        } else {
          const fail = () => void (next() < 0.12 && oops());
          server.before = fail;
          server.after = fail;
          await d.sync().catch((e: unknown) => expect(e).toBeInstanceOf(RemoteError));
          server.before = server.after = undefined;
        }
      }
      for (let i = 0; i < 5; i++) for (const d of [a, b, old]) await d.sync();
      expect(b.library.picture(), `seed ${seed}`).toBe(a.library.picture());
      expect([...alive].filter((w) => !text(a).includes(w)), `lost, seed ${seed}`).toEqual([]);
      for (const d of [a, b, old]) expect([...d.library.entries.values()].filter((e) => e.dirty), `seed ${seed}`).toEqual([]);
    }
    expect(erased).toBeGreaterThan(50);
  });
});

describe("a server or an app of another time", () => {
  it("leaves records of a newer app alone, and reads them after an update", async () => {
    const { ipad, web } = await pair();
    const put = async (type: string, id: string, record: object) => {
      const name = await recordKey(keys, type, id);
      server.records.set(name, { version: ++server.info!.version, body: await sealRecord(keys, name, JSON.stringify(record)) });
      return name;
    };
    const future = { v: 2, type: "annotation", id: "n1" };
    const name = await put("annotation", "n1", future);
    await put("card", "c1", { v: 1, type: "card", id: "c1" });
    const body = server.records.get(name)!.body;
    ipad.library.put("annotation", makeNote("n1", "e-b1", "edited in the old app", 9));
    expect(await ipad.sync()).toMatchObject({ unread: 2, pending: 1 });
    expect(server.records.get(name)!.body).toBe(body);
    expect(ipad.texts()).toEqual(["edited in the old app"]);
    // The update: this reader now differs from the one that gave up.
    server.records.delete(name);
    ipad.library.current!.reader = "older app";
    expect(await ipad.sync()).toMatchObject({ unread: 1, pending: 0 });
    await web.sync();
    expect(web.texts()).toEqual(["edited in the old app"]);
  });
  it("reads after an update what was sealed in a way the old app did not know, and sends what waited behind it", async () => {
    const { ipad, web } = await pair();
    web.library.put("annotation", makeNote("n1", "e-b1", "a long thought ".repeat(20), 5));
    await web.sync();
    const name = await recordKey(keys, "annotation", "n1");
    const r = server.records.get(name)!;
    expect(r.body).toMatch(/^2\./);
    // What the old app left behind: the record set aside, the cursor past it, and its own name for itself.
    ipad.library.current = { ...ipad.library.current!, unread: { [name]: r.version }, cursor: r.version, reader: ipad.library.current!.reader.replace("1.2:", "1:") };
    ipad.library.put("annotation", makeNote("n2", "e-b1", "written meanwhile", 6));
    expect(await ipad.sync()).toMatchObject({ unread: 0, pending: 0 });
    await web.sync();
    expect(ipad.texts()).toEqual(["a long thought ".repeat(20), "written meanwhile"]);
    expect(web.library.picture()).toBe(ipad.library.picture());
  });
  it("is not stopped by one damaged record", async () => {
    const { ipad, web } = await pair();
    server.records.set("f".repeat(64), { version: ++server.info!.version, body: "1.x.y" });
    web.library.put("annotation", makeNote("n2", "e-b1", "after the damage"));
    await web.sync();
    expect(await ipad.sync()).toMatchObject({ unread: 1, pending: 0 });
    expect(ipad.texts()).toEqual(["after the damage", "first"]);
  });
  it("fills a new cloud library from the devices, without doubling anything", async () => {
    const { ipad, web } = await pair();
    web.library.put("annotation", makeNote("n2", "e-b1", "offline"));
    server.info = null;
    server.records.clear();
    await server.create(keys.keyId, "sealed");
    await settle(ipad, web);
    expect(ipad.texts()).toEqual(["first", "offline"]);
  });
  it("survives a server restored from an old backup", async () => {
    const { ipad, web } = await pair();
    const old = { records: new Map(server.records), version: server.info!.version };
    ipad.library.put("annotation", makeNote("n2", "e-b1", "written after the backup"));
    await settle(ipad, web);
    server.records = old.records;
    server.info!.version = old.version;
    await settle(ipad, web);
    expect(web.texts()).toEqual(["first", "written after the backup"]);
  });
});

it("tells the server neither types, ids, titles, hashes nor words", async () => {
  await pair();
  const seen = JSON.stringify([...server.records]) + JSON.stringify(server.info);
  for (const secret of ["first", "Book b1", "n1", "annotation", "e-b1", "ab".repeat(32), "ipad"]) expect(seen).not.toContain(`"${secret}`);
  expect([...server.records.keys()].every((k) => /^[0-9a-f]{64}$/.test(k))).toBe(true);
  expect(await fileKey(keys, "ab".repeat(32))).not.toContain("ab".repeat(8));
});

it("three devices with random edits, deletes and failures end equal and lose no unseen words", async () => {
  let extra = 0;
  let total = 0;
  for (let seed = 1; seed <= 150; seed++) {
    server = new MemoryServer();
    server.pageSize = 3;
    await server.create(keys.keyId, "sealed");
    const next = random(seed);
    const pick = <T>(xs: T[]) => xs[Math.floor(next() * xs.length)];
    const devices = ["A", "B", "C"].map((n) => device(n));
    devices[0]!.library.put("book", makeBook("b1"));
    devices[0]!.library.put("book", makeBook("b2", {}, "cd".repeat(32)));
    // Words that nobody has read and then replaced or deleted.
    const alive = new Set<string>();
    // These may return, but only together with their book, and as the other devices knew them.
    const wentWithBook = new Set<string>();
    const texts = new Map<string, string[]>();
    const flaky = () => {
      const fail = () => void (next() < 0.12 && oops());
      server.before = fail;
      server.after = fail;
    };
    for (let step = 0; step < 40; step++) {
      clock += Math.floor((next() - 0.3) * 100_000);
      const { library, sync } = pick(devices)!;
      const notes = library.all<Annotation>("annotation");
      const action = next();
      if (action < 0.45) {
        const book = pick(library.all<Book>("book"));
        const old = next() < 0.6 ? pick(notes) : undefined;
        if (!book && !old) continue;
        const text = `${seed}.${step}`;
        if (old) alive.delete(old.personalText);
        alive.add(text);
        const id = old?.id.split("~")[0] ?? `n${step}`; // A copy belongs to its note.
        texts.set(id, [...(texts.get(id) ?? []), text]);
        library.put("annotation", old ? { ...old, personalText: text } : makeNote(`n${step}`, book!.edition.id, text));
      } else if (action < 0.52 && notes.length) {
        const old = pick(notes)!;
        alive.delete(old.personalText);
        library.remove("annotation", old.id);
      } else if (action < 0.54) {
        const book = pick(library.all<Book>("book"));
        if (!book) continue;
        for (const n of notes) {
          if (n.editionId !== book.edition.id) continue;
          alive.delete(n.personalText);
          for (const t of texts.get(n.id.split("~")[0]!)!) wentWithBook.add(t);
        }
        library.remove("book", book.id);
      } else {
        flaky();
        await sync().catch((e: unknown) => expect(e).toBeInstanceOf(RemoteError));
        server.before = server.after = undefined;
      }
    }
    await settle(...devices);
    const kept = devices[0]!.library.all<Annotation>("annotation");
    const left = new Set(kept.map((a) => a.personalText));
    expect([...alive].filter((t) => !left.has(t)), `lost, seed ${seed}`).toEqual([]);
    // Words that a third device replaced can remain as a marked copy, but nothing deleted by itself comes back as a
    // plain note. (In about 1 of 5000 such histories one does: when the clocks leave it open, sync keeps the words.)
    expect(kept.filter((a) => !alive.has(a.personalText) && !wentWithBook.has(a.personalText) && !a.conflictOf), `returned, seed ${seed}`).toEqual([]);
    extra += kept.filter((a) => !alive.has(a.personalText) && !wentWithBook.has(a.personalText)).length;
    total += kept.length;
  }
  expect(extra / total).toBeLessThan(0.05);
}, 30_000);
