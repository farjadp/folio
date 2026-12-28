import { canonical, type Edition, type SyncType } from "@folio/core";
import type { Batch, Entry, FileStore, LibraryStore, LocalKey, Row, RowData, SecretStore, Snapshot, SyncState } from "./store";

/** The library tables of apps/web/src/db.ts, by record type. */
const TABLES = { book: "books", position: "positions", bookmark: "bookmarks", annotation: "annotations", ink: "ink" } as const satisfies Partial<Record<SyncType, string>>;
const KINDS = Object.keys(TABLES) as (keyof typeof TABLES)[];
const table = (type: SyncType) => TABLES[type as keyof typeof TABLES];
const LIBRARY = Object.values(TABLES);
const ENTRIES = "syncEntries";
const DELETIONS = "syncDeletions";
const UPLOADED = "syncUploaded";
const META = "syncMeta";
const OWN = [ENTRIES, DELETIONS, UPLOADED, META];

/** Call in the `upgrade` step that adds sync. All four live in the library's own database, so both change together. */
export function addSyncStores(db: IDBDatabase): void {
  for (const name of OWN) if (!db.objectStoreNames.contains(name)) db.createObjectStore(name);
}

/**
 * Call in the same transaction that deletes the row (add "syncDeletions" to its stores). For a book, a notebook, a
 * sheet or a page, that alone is enough. Harmless while sync is off.
 */
export const markDeleted = (tx: IDBTransaction, type: SyncType, id: string) => void tx.objectStore(DELETIONS).put(1, `${type}/${id}`);

const result = <T>(r: IDBRequest<T>) =>
  new Promise<T>((ok, no) => {
    r.onsuccess = () => ok(r.result);
    r.onerror = () => no(r.error);
  });
const finished = (tx: IDBTransaction) =>
  new Promise<void>((ok, no) => {
    tx.oncomplete = () => ok();
    tx.onabort = tx.onerror = () => no(tx.error ?? new Error("aborted"));
  });

/** For the website and the extension. `open` returns the library's open database. */
export function idbLibrary(open: () => Promise<IDBDatabase>): LibraryStore {
  return {
    // The web reader cannot show margins, sheets and notebooks yet. They stay beside the library and are never lost.
    kinds: KINDS,
    state: async () => result((await open()).transaction(META).objectStore(META).get("state")),

    async load(): Promise<Snapshot> {
      const tx = (await open()).transaction([...LIBRARY, ENTRIES, DELETIONS, UPLOADED, META]);
      const [state, keys, entries, deletions, uploaded, ...tables] = await Promise.all([
        result(tx.objectStore(META).get("state")) as Promise<SyncState | undefined>,
        result(tx.objectStore(ENTRIES).getAllKeys()) as Promise<string[]>,
        result(tx.objectStore(ENTRIES).getAll()) as Promise<Entry[]>,
        result(tx.objectStore(DELETIONS).getAllKeys()) as Promise<LocalKey[]>,
        result(tx.objectStore(UPLOADED).getAllKeys()) as Promise<string[]>,
        ...LIBRARY.map((t) => result(tx.objectStore(t).getAll()) as Promise<RowData[]>),
      ]);
      const rows: Row[] = KINDS.flatMap((type, i) =>
        tables[i]!.map((data) => ({ type, id: type === "position" ? (data as { editionId: string }).editionId : (data as { id: string }).id, data })),
      );
      return { ...(state && { state }), entries: new Map(keys.map((k, i) => [k, entries[i]!])), rows, deletions, uploaded: new Set(uploaded) };
    },

    async commit(batch: Batch): Promise<boolean> {
      const tx = (await open()).transaction([...LIBRARY, ...OWN], "readwrite", { durability: "strict" });
      const done = finished(tx);
      const rows = batch.rows ?? [];
      const now = await Promise.all(rows.map((r) => result(tx.objectStore(table(r.type)).get(r.id)) as Promise<RowData | undefined>));
      if (rows.some((r, i) => (now[i] ? canonical(now[i]) : undefined) !== (r.was ? canonical(r.was) : undefined))) {
        tx.abort();
        await done.catch(() => undefined);
        return false;
      }
      for (const r of rows) {
        if (r.data) tx.objectStore(table(r.type)).put(r.data);
        else tx.objectStore(table(r.type)).delete(r.id);
      }
      if (batch.startOver) for (const name of [ENTRIES, DELETIONS, UPLOADED]) tx.objectStore(name).clear();
      for (const [k, e] of batch.entries ?? []) {
        if (e) tx.objectStore(ENTRIES).put(e, k);
        else tx.objectStore(ENTRIES).delete(k);
      }
      for (const k of batch.clearDeletions ?? []) tx.objectStore(DELETIONS).delete(k);
      for (const name of batch.uploaded ?? []) tx.objectStore(UPLOADED).put(1, name);
      for (const name of batch.notUploaded ?? []) tx.objectStore(UPLOADED).delete(name);
      if (batch.state && Object.keys(batch.state).length) {
        const meta = tx.objectStore(META);
        meta.put({ ...(await result(meta.get("state"))), ...batch.state }, "state");
      }
      await done;
      return true;
    },
  };
}

/** Library keys are stored as keys that no script can read out. The connection code is readable, so that this device can show it. */
export const idbSecrets = (open: () => Promise<IDBDatabase>): SecretStore => ({
  get: async (name) => result((await open()).transaction(META).objectStore(META).get(`secret/${name}`)),
  async set(name, value) {
    const tx = (await open()).transaction(META, "readwrite", { durability: "strict" });
    const done = finished(tx);
    if (value === undefined) tx.objectStore(META).delete(`secret/${name}`);
    else tx.objectStore(META).put(value, `secret/${name}`);
    await done;
  },
});

/** The web reader keeps originals in "files", keyed by SHA-256. */
export const idbFiles = (open: () => Promise<IDBDatabase>): FileStore => ({
  read: async (sha256) => result((await open()).transaction("files").objectStore("files").get(sha256)),
  async write(edition: Edition, file: Blob) {
    const tx = (await open()).transaction("files", "readwrite", { durability: "strict" });
    const done = finished(tx);
    tx.objectStore("files").put(file, edition.sha256);
    await done;
  },
});
