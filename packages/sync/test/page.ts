/** Runs inside a real browser, on the website's own database code. See browser.test.ts. */
import { libraryKeys, sealPart, type Annotation, type InkStroke } from "@folio/core";
import * as web from "../../../apps/web/src/db";
import { addSyncStores, idbFiles, idbLibrary, idbSecrets, markDeleted, SyncEngine } from "../src/index";
import { makeBook, makeNote, makeStroke, MemoryLibrary, MemoryServer } from "../src/testing";

const upgrade = () =>
  new Promise<IDBDatabase>((ok, no) => {
    const r = indexedDB.open("folio", 2);
    r.onupgradeneeded = () => addSyncStores(r.result);
    r.onsuccess = () => ok(r.result);
    r.onerror = () => no(r.error);
  });
const state = (device: string, library: string) => ({ on: true, account: "me", library, device, cursor: 0, unread: {}, reader: "" });

async function setUp(strokes = 0) {
  const book = makeBook("b1");
  await web.addBook(book, new Blob(["original"]));
  await web.put("annotations", makeNote("n1", "e-b1", "یادداشت من"));
  if (strokes) await web.changeInk(Array.from({ length: strokes }, (_, i) => stroke(i)), []);
  (await web.db()).close();
  const db = await upgrade();
  const library = idbLibrary(async () => db);
  const server = new MemoryServer();
  const keys = await libraryKeys("a".repeat(16), crypto.getRandomValues(new Uint8Array(32)));
  const info = await server.create(keys.keyId, "sealed");
  await library.commit({ state: state("web", info.library) });
  return { db, library, server, keys, info, engine: new SyncEngine(library, server) };
}
/** About as many points as a handwritten word has. */
const stroke = (i: number): InkStroke => ({ ...makeStroke(`s${i}`, "e-b1", i), points: Array.from({ length: 40 }, (_, p) => [p / 40, (i % 97) / 97, 0.5]) });

const scenarios = {
  /** An existing library gains the sync tables, syncs both ways and keeps its originals. */
  async roundTrip() {
    const { db, library, server, keys, info, engine } = await setUp();
    const first = await engine.sync(info, keys);
    const ipad = new MemoryLibrary();
    ipad.current = state("ipad", info.library);
    const other = new SyncEngine(ipad, server);
    await other.sync(info, keys);
    const arrived = ipad.all<Annotation>("annotation").map((a) => a.personalText);
    ipad.put("annotation", makeNote("n2", "e-b1", "from the iPad"));
    await other.sync(info, keys);
    await engine.sync(info, keys);
    const rows = (await library.load()).rows;
    const tx = db.transaction(["annotations", "syncDeletions"], "readwrite");
    tx.objectStore("annotations").delete("n1");
    markDeleted(tx, "annotation", "n1");
    await new Promise((ok) => (tx.oncomplete = ok));
    await engine.sync(info, keys);
    await other.sync(info, keys);
    return {
      first, arrived, here: rows.filter((r) => r.type === "annotation").map((r) => r.id), there: ipad.all<Annotation>("annotation").map((a) => a.id),
      original: await (await idbFiles(async () => db).read("ab".repeat(32)))!.text(), deletionsLeft: (await library.load()).deletions,
    };
  },
  /** A commit that finds a changed row writes nothing at all. */
  async allOrNothing() {
    const { library } = await setUp();
    const was = makeNote("n1", "e-b1", "what sync saw");
    const ok = await library.commit({
      state: { cursor: 99 },
      rows: [{ type: "annotation", id: "new", data: makeNote("new", "e-b1", "x") }, { type: "annotation", id: "n1", data: null, was }],
      uploaded: ["f"],
    });
    const after = await library.load();
    return { ok, ids: after.rows.map((r) => r.id).sort(), cursor: after.state!.cursor, uploaded: after.uploaded.size };
  },
  /** Keys survive a reload and still work, but cannot be read out. */
  async keepKeys() {
    const { db, keys } = await setUp();
    await idbSecrets(async () => db).set("libraryKeys", keys);
    return true;
  },
  async useKeys() {
    const db = await upgrade();
    const keys = (await idbSecrets(async () => db).get<Awaited<ReturnType<typeof libraryKeys>>>("libraryKeys"))!;
    const sealed = await sealPart(keys, "f".repeat(64), 0, 1, new Uint8Array([1, 2, 3]));
    const found = Object.values(keys).filter((k): k is CryptoKey => k instanceof CryptoKey);
    const exported = await Promise.all(found.map((k) => crypto.subtle.exportKey("raw", k).then(() => "readable", () => "refused")));
    return { size: sealed.length, exported };
  },
  async speed(strokes: number) {
    const { library, engine, keys, server } = await setUp(strokes);
    const time = async (work: () => Promise<unknown>) => {
      const t = performance.now();
      await work();
      return Math.round(performance.now() - t);
    };
    const first = await time(async () => engine.sync((await server.open())!, keys));
    const idle = await time(async () => engine.sync((await server.open())!, keys));
    const load = await time(() => library.load());
    const fresh = new MemoryLibrary();
    fresh.current = state("new", server.info!.library);
    const newDevice = await time(async () => new SyncEngine(fresh, server).sync((await server.open())!, keys));
    const bytes = [...server.records.values()].reduce((n, r) => n + r.body.length, 0);
    return { records: server.records.size, megabytes: +(bytes / 1e6).toFixed(1), first, idle, load, newDevice, equal: fresh.rows.size === strokes + 2 };
  },
};
Object.assign(window, { scenarios });
