import type { Annotation, Book, Bookmark, InkStroke, LibraryData, ReadingPosition } from "@folio/core";
import { addSyncStores, markDeleted, type SyncState } from "@folio/sync";
import { openDB, unwrap, type DBSchema, type IDBPDatabase, type IDBPTransaction, type StoreNames } from "idb";

interface Schema extends DBSchema {
  books: { key: string; value: Book };
  /** Original imported bytes, keyed by SHA-256. Written once, never changed. */
  files: { key: string; value: Blob };
  positions: { key: string; value: ReadingPosition };
  bookmarks: { key: string; value: Bookmark; indexes: { edition: string } };
  annotations: { key: string; value: Annotation; indexes: { edition: string } };
  ink: { key: string; value: InkStroke; indexes: { edition: string } };
  /** Version 2. These four belong to packages/sync; they are filled only once a server is connected. */
  syncEntries: { key: string; value: unknown };
  /** What the reader deleted, written with the delete itself. Without it, sync would bring the row back. */
  syncDeletions: { key: string; value: 1 };
  syncUploaded: { key: string; value: 1 };
  syncMeta: { key: string; value: unknown };
}

let opened: Promise<IDBPDatabase<Schema>> | undefined;
export const db = () =>
  (opened ??= openDB<Schema>("folio", 2, {
    upgrade(d, from) {
      if (from < 1) {
        d.createObjectStore("books", { keyPath: "id" });
        d.createObjectStore("files");
        d.createObjectStore("positions", { keyPath: "editionId" });
        for (const name of ["bookmarks", "annotations", "ink"] as const)
          d.createObjectStore(name, { keyPath: "id" }).createIndex("edition", "editionId");
      }
      if (from < 2) addSyncStores(unwrap(d));
    },
    // Another tab needs a newer version: let go so it is not stuck.
    blocking: (_cur, _next, e) => (e.target as IDBDatabase).close(),
    terminated: () => void (opened = undefined),
  }));

const ALL = ["books", "files", "positions", "bookmarks", "annotations", "ink"] as const satisfies StoreNames<Schema>[];
const strict = { durability: "strict" } as const;

type Table = "books" | "positions" | "bookmarks" | "annotations" | "ink";
const DELETED = { books: "book", positions: "position", bookmarks: "bookmark", annotations: "annotation", ink: "ink" } as const;

let writes = 0;
const listeners = new Set<() => void>();
/** Called after each write by the reader, not after those of sync. */
export const onWrite = (l: () => void) => (listeners.add(l), () => void listeners.delete(l));
/** Counted before the write begins, so that a screen can tell whether what it just read is still the latest. */
export const writeCount = () => writes;

type Stores = StoreNames<Schema>[];
/** All or nothing. Resolves only after the browser reports the write as flushed. */
async function write<S extends Stores, R>(stores: S, work: (tx: IDBPTransaction<Schema, S, "readwrite">) => Promise<R>): Promise<R> {
  writes++;
  const tx = (await db()).transaction(stores, "readwrite", strict);
  // Heard now, reported by the await below: a failed transaction must not also count as an unhandled error.
  tx.done.catch(() => undefined);
  const result = await work(tx);
  await tx.done;
  listeners.forEach((l) => l());
  return result;
}
const gone = (tx: unknown, table: Table, id: string) => markDeleted(unwrap(tx as IDBPTransaction<Schema, Stores, "readwrite">), DELETED[table], id);

export async function put<T extends Table>(table: T, value: Schema[T]["value"]) {
  await write([table], (tx) => (tx.objectStore(table) as unknown as { put(v: unknown): Promise<unknown> }).put(value));
}
export async function remove(table: Table, id: string) {
  await write([table, "syncDeletions"], async (tx) => {
    gone(tx, table, id);
    await tx.objectStore(table).delete(id);
  });
}

/** Changes only these fields of the book as it is now: sync may have changed the others while the form was open. */
export const editBook = (id: string, patch: Partial<Book>) =>
  write(["books"], async (tx) => {
    const now = await tx.objectStore("books").get(id);
    if (now) await tx.objectStore("books").put({ ...now, ...patch });
  });

/** Where the extension found the file. See cleanSource() in packages/core. */
export const addBookSource = (id: string, source: string) => editBook(id, { source });

/**
 * Saves a note that was edited from `seen`. If another device's words arrived meanwhile, they stay as a second note
 * beside this one, as sync does it. Returns that second note.
 */
export const saveNote = (next: Annotation, seen: Annotation | undefined, copyId: string) =>
  write(["annotations"], async (tx) => {
    const store = tx.objectStore("annotations");
    const now = await store.get(next.id);
    // Only what was changed here, so that a colour chosen on another device stays too.
    const changed = seen && now ? (Object.fromEntries(Object.entries(next).filter(([k, v]) => seen[k as keyof Annotation] !== v)) as Partial<Annotation>) : next;
    const words = changed.personalText;
    const other = now?.personalText.trim() && seen && words !== undefined && now.personalText !== seen.personalText && now.personalText !== words ? { ...now, id: copyId, conflictOf: now.id } : undefined;
    if (other) await store.put(other);
    await store.put({ ...(now ?? next), ...changed });
    return other;
  });

/** One transaction, so a moved stroke is never lost between the old place and the new one. */
export async function changeInk(add: InkStroke[], dropIds: string[]) {
  const stay = new Set(add.map((s) => s.id));
  await write(["ink", "syncDeletions"], async (tx) => {
    const ink = tx.objectStore("ink");
    // A stroke on both sides only moved.
    const dropped = dropIds.filter((id) => !stay.has(id));
    for (const id of dropped) gone(tx, "ink", id);
    await Promise.all([...dropped.map((id) => ink.delete(id)), ...add.map((s) => ink.put(s))]);
  });
}

export async function addBook(book: Book, file: Blob) {
  await write(["books", "files"], (tx) => Promise.all([tx.objectStore("files").put(file, book.edition.sha256), tx.objectStore("books").put(book)]));
}
/** The original of a book that sync brought here without its file. The caller has checked the SHA-256. */
export async function addFile(sha256: string, file: Blob) {
  await write(["files"], (tx) => tx.objectStore("files").put(file, sha256));
}

export async function deleteBook(book: Book) {
  await write([...ALL, "syncDeletions", "syncMeta"], async (tx) => {
    // A second copy of the same file shares the stored bytes.
    const shared = (await tx.objectStore("books").getAll()).some((b) => b.id !== book.id && b.edition.sha256 === book.edition.sha256);
    // With a server the book can still come back, when another device wrote in it. dropOldFiles removes the file later.
    const canReturn = !!((await tx.objectStore("syncMeta").get("state")) as SyncState | undefined)?.on;
    const work: Promise<unknown>[] = [tx.objectStore("books").delete(book.id), tx.objectStore("positions").delete(book.edition.id)];
    gone(tx, "books", book.id);
    if (!shared && !canReturn) work.push(tx.objectStore("files").delete(book.edition.sha256));
    for (const name of ["bookmarks", "annotations", "ink"] as const) {
      const store = tx.objectStore(name);
      for (const key of await store.index("edition").getAllKeys(book.edition.id)) work.push(store.delete(key));
    }
    await Promise.all(work);
  });
}

export async function bookData(editionId: string) {
  const d = await db();
  const [position, bookmarks, annotations, ink] = await Promise.all([
    d.get("positions", editionId),
    d.getAllFromIndex("bookmarks", "edition", editionId),
    d.getAllFromIndex("annotations", "edition", editionId),
    d.getAllFromIndex("ink", "edition", editionId),
  ]);
  return { position, bookmarks, annotations, ink };
}

export async function readAll(): Promise<LibraryData> {
  const tx = (await db()).transaction(ALL);
  const [books, positions, bookmarks, annotations, ink] = await Promise.all([
    tx.objectStore("books").getAll(), tx.objectStore("positions").getAll(), tx.objectStore("bookmarks").getAll(),
    tx.objectStore("annotations").getAll(), tx.objectStore("ink").getAll(),
  ]);
  return { books, positions, bookmarks, annotations, ink };
}

/** One transaction: either everything arrives or nothing changes. */
export async function writeAll(data: LibraryData, files: Map<string, Blob>) {
  await write([...ALL], async (tx) => {
    const work: Promise<unknown>[] = [];
    for (const [sha, blob] of files) work.push(tx.objectStore("files").put(blob, sha));
    for (const t of ["books", "positions", "bookmarks", "annotations", "ink"] as const)
      for (const row of data[t]) work.push((tx.objectStore(t) as unknown as { put(v: unknown): Promise<unknown> }).put(row));
    await Promise.all(work);
  });
}
