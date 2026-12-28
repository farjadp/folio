import { fileKey, FILE_PART, openPart, partCount, sealPart, toHex, type Book, type Edition, type LibraryKeys } from "@folio/core";
import { DAY, TRASH_DAYS } from "./engine";
import { RemoteError, type FileRemote } from "./remote";
import type { FileStore, LibraryStore } from "./store";

export type Progress = (done: { sha256: string; part: number; parts: number }) => void;

export const hashFile = async (file: Blob) => toHex(new Uint8Array(await crypto.subtle.digest("SHA-256", await file.arrayBuffer())));

/** Puts a sealed file together again. Throws unless the whole is exactly the original. */
export async function openFile(keys: LibraryKeys, name: string, is: Pick<Edition, "sha256" | "sizeBytes" | "format">, get: (part: number) => Promise<Uint8Array<ArrayBuffer>>): Promise<Blob> {
  const parts = partCount(is.sizeBytes);
  const plain: Uint8Array<ArrayBuffer>[] = [];
  for (let i = 0; i < parts; i++) plain.push(await openPart(keys, name, i, parts, await get(i)));
  const file = new Blob(plain, { type: is.format === "pdf" ? "application/pdf" : "application/epub+zip" });
  if (file.size !== is.sizeBytes || (await hashFile(file)) !== is.sha256) throw new RemoteError("damaged", "book file");
  return file;
}

/** Book files, apart from records: they are large, they never change, and a device may choose not to have them all. */
export class FileSync {
  constructor(
    private store: LibraryStore,
    private files: FileStore,
    private remote: FileRemote,
    private now: () => number = Date.now,
  ) {}

  /** Sends what the cloud lacks. After an interruption it continues with the first missing part. */
  async upload(keys: LibraryKeys, progress?: Progress): Promise<number> {
    const { rows, entries, uploaded } = await this.store.load();
    let sent = 0;
    const seen = new Set<string>();
    for (const row of rows) {
      const { edition } = row.data as Book;
      // The record goes first; a file that no record names would be cleaned up.
      if (row.type !== "book" || !entries.get(`book/${row.id}`)?.version || seen.has(edition.sha256)) continue;
      seen.add(edition.sha256);
      const name = await fileKey(keys, edition.sha256);
      if (uploaded.has(name)) continue;
      const file = await this.files.read(edition.sha256);
      if (!file || file.size !== edition.sizeBytes) continue;
      const parts = partCount(file.size);
      const there = new Set((await this.remote.parts(name)).map((f) => f.name));
      for (let i = 0; i < parts; i++) {
        if (!there.has(String(i))) {
          const plain = new Uint8Array(await file.slice(i * FILE_PART, (i + 1) * FILE_PART).arrayBuffer());
          await this.remote.put(name, i, await sealPart(keys, name, i, parts, plain));
        }
        progress?.({ sha256: edition.sha256, part: i + 1, parts });
      }
      await this.store.commit({ uploaded: [name] });
      sent++;
    }
    return sent;
  }

  /** Brings one book to this device. Nothing is stored unless the whole file is exactly the original. */
  async download(keys: LibraryKeys, edition: Edition, progress?: Progress): Promise<void> {
    const name = await fileKey(keys, edition.sha256);
    const parts = partCount(edition.sizeBytes);
    const file = await openFile(keys, name, edition, async (i) => {
      const box = await this.remote.get(name, i);
      progress?.({ sha256: edition.sha256, part: i + 1, parts });
      return box;
    });
    await this.files.write(edition, file);
  }

  /** Removes files that no book has needed for 30 days. Call only after a complete sync. */
  async clean(keys: LibraryKeys): Promise<number> {
    const { state, entries } = await this.store.load();
    if (!state || Object.keys(state.unread).length || [...entries.values()].some((e) => e.dirty)) return 0;
    const old = this.now() - TRASH_DAYS * DAY;
    const wanted = new Set<string>();
    for (const e of entries.values()) {
      const book = (e.deleted ? e.data : e.base) as Book | undefined;
      // Unknown details mean unknown needs, so remove nothing.
      if (e.type === "book" && !e.deleted && !book) return 0;
      if (e.type === "book" && book && (!e.deleted || Date.parse(e.at) > old)) wanted.add(await fileKey(keys, book.edition.sha256));
    }
    let removed = 0;
    for (const name of await this.remote.names()) {
      if (wanted.has(name)) continue;
      const parts = await this.remote.parts(name);
      if (parts.some((p) => !(p.at < old))) continue;
      await this.remote.remove(name);
      removed++;
    }
    return removed;
  }
}
