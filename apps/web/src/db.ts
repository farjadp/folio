import type { Annotation, Book, Bookmark, InkStroke, LibraryData, ReadingPosition } from "@folio/core";
import { openDB, type DBSchema, type IDBPDatabase, type StoreNames } from "idb";

interface Schema extends DBSchema {
  books: { key: string; value: Book };
  /** Original imported bytes, keyed by SHA-256. Written once, never changed. */
  files: { key: string; value: Blob };
  positions: { key: string; value: ReadingPosition };
  bookmarks: { key: string; value: Bookmark; indexes: { edition: string } };
  annotations: { key: string; value: Annotation; indexes: { edition: string } };
  ink: { key: string; value: InkStroke; indexes: { edition: string } };
}

let opened: Promise<IDBPDatabase<Schema>> | undefined;
export const db = () =>
  (opened ??= openDB<Schema>("folio", 1, {
    upgrade(d) {
      d.createObjectStore("books", { keyPath: "id" });
      d.createObjectStore("files");
      d.createObjectStore("positions", { keyPath: "editionId" });
      for (const name of ["bookmarks", "annotations", "ink"] as const)
        d.createObjectStore(name, { keyPath: "id" }).createIndex("edition", "editionId");
    },
    // Another tab needs a newer version: let go so it is not stuck.
    blocking: (_cur, _next, e) => (e.target as IDBDatabase).close(),
    terminated: () => void (opened = undefined),
  }));

const ALL = ["books", "files", "positions", "bookmarks", "annotations", "ink"] as const satisfies StoreNames<Schema>[];
const strict = { durability: "strict" } as const;

type Table = "books" | "positions" | "bookmarks" | "annotations" | "ink";
/** Resolves only after the browser reports the write as flushed. */
export async function put<T extends Table>(table: T, value: Schema[T]["value"]) {
  const tx = (await db()).transaction(table, "readwrite", strict);
  await Promise.all([tx.store.put(value), tx.done]);
}
export async function remove(table: Table, id: string) {
  const tx = (await db()).transaction(table, "readwrite", strict);
  await Promise.all([tx.store.delete(id), tx.done]);
}

/** One transaction, so a moved stroke is never lost between the old place and the new one. */
export async function changeInk(add: InkStroke[], dropIds: string[]) {
  const tx = (await db()).transaction("ink", "readwrite", strict);
  await Promise.all([...dropIds.map((id) => tx.store.delete(id)), ...add.map((s) => tx.store.put(s)), tx.done]);
}

export async function addBook(book: Book, file: Blob) {
  const tx = (await db()).transaction(["books", "files"], "readwrite", strict);
  await Promise.all([tx.objectStore("files").put(file, book.edition.sha256), tx.objectStore("books").put(book), tx.done]);
}

export async function deleteBook(book: Book) {
  const tx = (await db()).transaction(ALL, "readwrite", strict);
  // A second copy of the same file shares the stored bytes.
  const shared = (await tx.objectStore("books").getAll()).some((b) => b.id !== book.id && b.edition.sha256 === book.edition.sha256);
  const work: Promise<unknown>[] = [tx.objectStore("books").delete(book.id), tx.objectStore("positions").delete(book.edition.id)];
  if (!shared) work.push(tx.objectStore("files").delete(book.edition.sha256));
  for (const name of ["bookmarks", "annotations", "ink"] as const) {
    const store = tx.objectStore(name);
    for (const key of await store.index("edition").getAllKeys(book.edition.id)) work.push(store.delete(key));
  }
  await Promise.all([...work, tx.done]);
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
  const tx = (await db()).transaction(ALL, "readwrite", strict);
  const work: Promise<unknown>[] = [];
  for (const [sha, blob] of files) work.push(tx.objectStore("files").put(blob, sha));
  for (const t of ["books", "positions", "bookmarks", "annotations", "ink"] as const)
    for (const row of data[t]) work.push((tx.objectStore(t) as { put(v: unknown): Promise<unknown> }).put(row));
  await Promise.all([...work, tx.done]);
}
