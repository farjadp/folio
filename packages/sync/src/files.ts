import { assetOf, fileKey, FILE_PART, isItem, openPart, partCount, SealError, sealPart, toHex, type Book, type Edition, type LibraryKeys, type SheetAsset } from "@folio/core";
import { DAY, TRASH_DAYS } from "./engine";
import { RemoteError, type FileRemote } from "./remote";
import type { Entry, FileStore, LibraryStore, LocalKey, RowData } from "./store";

export type Progress = (done: { sha256: string; part: number; parts: number }) => void;

export const hashFile = async (file: Blob) => toHex(new Uint8Array(await crypto.subtle.digest("SHA-256", await file.arrayBuffer())));

type Whole = Pick<Edition, "sha256" | "sizeBytes"> & ({ format: Edition["format"] } | { type: string });
/** Puts a sealed file together again. Throws unless the whole is exactly the original. */
export async function openFile(keys: LibraryKeys, name: string, is: Whole, get: (part: number) => Promise<Uint8Array<ArrayBuffer>>): Promise<Blob> {
  const parts = partCount(is.sizeBytes);
  const plain: Uint8Array<ArrayBuffer>[] = [];
  for (let i = 0; i < parts; i++) plain.push(await openPart(keys, name, i, parts, await get(i)));
  const file = new Blob(plain, { type: "type" in is ? is.type : is.format === "pdf" ? "application/pdf" : "application/epub+zip" });
  if (file.size !== is.sizeBytes || (await hashFile(file)) !== is.sha256) throw new RemoteError("damaged", "file");
  return file;
}

/** Book files and pictures, apart from records: they are large, they never change, and a device may choose not to have them all. */
export class FileSync {
  constructor(
    private store: LibraryStore,
    private files: FileStore,
    private remote: FileRemote,
    private now: () => number = Date.now,
  ) {}

  /** Sends what the cloud lacks, pictures first. After an interruption it continues with the first missing part. */
  async upload(keys: LibraryKeys, progress?: Progress): Promise<number> {
    const { rows, entries, uploaded } = await this.store.load();
    const wanted = new Map<string, { sizeBytes: number; read: () => Promise<Blob | undefined> }>();
    const books: [string, number][] = [];
    for (const row of rows) {
      // The record goes first; a file that no record names would be cleaned up.
      if (!entries.get(`${row.type}/${row.id}`)?.version) continue;
      const asset = assetOf(row.type, row.data);
      if (asset) wanted.set(asset.sha256, { sizeBytes: asset.sizeBytes, read: async () => this.files.pictures?.read(asset.sha256) });
      if (row.type === "book") books.push([(row.data as Book).edition.sha256, (row.data as Book).edition.sizeBytes]);
    }
    for (const [sha256, sizeBytes] of books) if (!wanted.has(sha256)) wanted.set(sha256, { sizeBytes, read: () => this.files.read(sha256) });
    let sent = 0;
    for (const [sha256, { sizeBytes, read }] of wanted) {
      const name = await fileKey(keys, sha256);
      if (uploaded.has(name)) continue;
      const file = await read();
      if (!file || file.size !== sizeBytes) continue;
      const parts = partCount(file.size);
      const there = new Set((await this.remote.parts(name)).map((f) => f.name));
      for (let i = 0; i < parts; i++) {
        if (!there.has(String(i))) {
          const plain = new Uint8Array(await file.slice(i * FILE_PART, (i + 1) * FILE_PART).arrayBuffer());
          await this.remote.put(name, i, await sealPart(keys, name, i, parts, plain));
        }
        progress?.({ sha256, part: i + 1, parts });
      }
      await this.store.commit({ uploaded: [name] });
      sent++;
    }
    return sent;
  }

  /** Brings the pictures of all sheets and notebooks here. Returns how many are not on the server yet, or not as they should be. */
  async fetchPictures(keys: LibraryKeys): Promise<number> {
    const { pictures } = this.files;
    if (!pictures) return 0;
    const wanted = new Map<string, SheetAsset>();
    for (const row of (await this.store.load()).rows) {
      const asset = assetOf(row.type, row.data);
      if (asset) wanted.set(asset.sha256, asset);
    }
    let missing = 0;
    for (const asset of wanted.values()) {
      if (await pictures.has(asset.sha256)) continue;
      const name = await fileKey(keys, asset.sha256);
      try {
        await pictures.write(asset, await openFile(keys, name, asset, (part) => this.remote.get(name, part)));
        await this.store.commit({ uploaded: [name] });
      } catch (e) {
        // One bad picture must not keep the others away.
        if (!(e instanceof SealError) && !(e instanceof RemoteError && (e.problem === "notUploaded" || e.problem === "damaged"))) throw e;
        missing++;
      }
    }
    return missing;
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
    await this.store.commit({ uploaded: [name] }); // All of it came from there.
  }

  /** Removes files that no book, sheet or notebook has needed for 30 days. Call only after a complete sync. */
  async clean(keys: LibraryKeys): Promise<number> {
    const { state, entries, rows, uploaded } = await this.store.load();
    const names = await this.remote.names();
    // Another device removed it, and here it may be wanted again: after an undo, or for a book imported once more.
    const gone = [...uploaded].filter((name) => !names.includes(name));
    if (gone.length) await this.store.commit({ notUploaded: gone });
    if (!state || Object.keys(state.unread).length || [...entries.values()].some((e) => e.dirty)) return 0;
    const old = this.now() - TRASH_DAYS * DAY;
    const wanted = await this.wanted(keys, entries, new Map(rows.map((r) => [`${r.type}/${r.id}`, r.data])), old);
    if (!wanted) return 0;
    let removed = 0;
    for (const name of names) {
      if (wanted.has(name)) continue;
      const parts = await this.remote.parts(name);
      if (parts.some((p) => !(p.at < old))) continue;
      await this.remote.remove(name);
      if (uploaded.has(name)) await this.store.commit({ notUploaded: [name] });
      removed++;
    }
    return removed;
  }
  /** Undefined when something is not known: unknown details mean unknown needs, so nothing may be removed. */
  private async wanted(keys: LibraryKeys, entries: Map<LocalKey, Entry>, rows: Map<LocalKey, RowData>, old: number): Promise<Set<string> | undefined> {
    const wanted = new Set<string>();
    for (const [k, e] of entries) {
      if (e.type === "book") {
        const book = (e.deleted ? e.data : e.base) as Book | undefined;
        if (!e.deleted && !book) return undefined;
        if (book && (!e.deleted || Date.parse(e.at) > old)) wanted.add(await fileKey(keys, book.edition.sha256));
      } else if (isItem(e.type) && !e.deleted) {
        const item = rows.get(k) ?? e.data;
        if (!item) return undefined;
        const asset = assetOf(e.type, item);
        if (asset) wanted.add(await fileKey(keys, asset.sha256));
      }
    }
    return wanted;
  }
}
