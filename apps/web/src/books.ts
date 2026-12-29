import {
  BACKUP_FORMAT, BACKUP_VERSION, BackupError, bookTitle, guessDirection, guessPdfDirection, parseLibraryData, parseManifest,
  type Book, type LibraryData, type Manifest,
} from "@folio/core";
import { unzipSync, Zip, ZipPassThrough } from "fflate";
import { addBook, addFile, db, readAll, writeAll } from "./db";
import { BookError, Epub } from "./epub";
import { fa } from "./ui";

export const now = () => new Date().toISOString();
export const newId = () => crypto.randomUUID();

export async function sha256(data: BufferSource): Promise<string> {
  return [...new Uint8Array(await crypto.subtle.digest("SHA-256", data))].map((b) => b.toString(16).padStart(2, "0")).join("");
}

export type ImportResult = { kind: "added"; book: Book } | { kind: "duplicate"; book: Book };

const RTL_LANG = /^(fa|ar|he|ur|ps|ckb|yi|dv|sd|ug)\b/i;

/** Reads and checks the whole book before anything is saved. The bytes are stored exactly as received. */
export async function importBook(file: File, keepSecondCopy = false): Promise<ImportResult> {
  const data = new Uint8Array(await file.arrayBuffer());
  const hash = await sha256(data);
  const same = (await (await db()).getAll("books")).filter((b) => b.edition.sha256 === hash);
  if (same[0] && !keepSecondCopy) {
    if (await (await db()).getKey("files", hash)) return { kind: "duplicate", book: same[0] };
    // Sync brought the book without its file, and this is that file. The hash covers every byte.
    await addFile(hash, new Blob([data], { type: file.type }));
    return { kind: "added", book: same[0] };
  }

  const isPdf = new TextDecoder("latin1").decode(data.subarray(0, 1024)).includes("%PDF-");
  const isZip = data[0] === 0x50 && data[1] === 0x4b;
  if (!isPdf && !isZip) throw new BookError("unsupported");
  const meta = isPdf ? await readPdfMeta(data.slice(), file.name) : await readEpubMeta(data);
  const at = now();
  const title = bookTitle(meta.title, file.name);
  const book: Book = {
    id: newId(), title: title + (same.length ? ` (نسخهٔ ${fa(same.length + 1)})` : ""), author: meta.author, direction: meta.direction,
    ...(meta.language && { language: meta.language }), ...(meta.cover && { cover: meta.cover }),
    status: "reading", favorite: false, createdAt: at, updatedAt: at,
    edition: { id: newId(), format: isPdf ? "pdf" : "epub", fileName: file.name, sha256: hash, sizeBytes: data.length, importedAt: at },
  };
  await addBook(book, new Blob([data], { type: isPdf ? "application/pdf" : "application/epub+zip" }));
  return { kind: "added", book };
}

async function readPdfMeta(data: Uint8Array, fileName: string) {
  const { openPdf, pageText, renderCover } = await import("./pdf");
  const doc = await openPdf(data);
  try {
    const info = (await doc.getMetadata().catch(() => null))?.info as { Title?: string; Author?: string; Language?: string } | undefined;
    let sample = "";
    for (let i = 1; i <= Math.min(5, doc.numPages) && sample.length < 2000; i++) sample += (await pageText(await doc.getPage(i))).text;
    const title = info?.Title?.trim() ?? "";
    const cover = await renderCover(await doc.getPage(1)).catch(() => undefined);
    return { title, author: info?.Author?.trim() ?? "", language: info?.Language, direction: guessPdfDirection(sample, title, fileName), cover };
  } finally {
    await doc.loadingTask.destroy();
  }
}

async function readEpubMeta(data: Uint8Array) {
  const epub = new Epub(data);
  let sample = "";
  for (let i = 0; i < Math.min(6, epub.spine.length) && sample.length < 2000; i++) sample += epub.chapter(i).body.textContent;
  const direction = epub.direction ?? (epub.language ? (RTL_LANG.test(epub.language) ? "rtl" : "ltr") : guessDirection(sample));
  const blob = epub.coverHref ? epub.blob(epub.coverHref) : undefined;
  return { title: epub.title, author: epub.author, language: epub.language, direction, cover: blob && (await thumbnail(blob).catch(() => undefined)) };
}

async function thumbnail(blob: Blob): Promise<string> {
  const url = URL.createObjectURL(blob);
  try {
    const img = new Image();
    img.src = url;
    await img.decode();
    const canvas = document.createElement("canvas");
    canvas.width = 360;
    canvas.height = Math.min(720, Math.round((360 * img.naturalHeight) / img.naturalWidth) || 540);
    canvas.getContext("2d")!.drawImage(img, 0, 0, canvas.width, canvas.height);
    return canvas.toDataURL("image/jpeg", 0.8);
  } finally {
    URL.revokeObjectURL(url);
  }
}

/** `fetchFile` brings the file of a book that sync brought here without it. A backup is complete or it is not made. */
export async function createBackup(fetchFile?: (book: Book) => Promise<unknown>): Promise<Blob> {
  const data = await readAll();
  const here = new Set(await (await db()).getAllKeys("files"));
  for (const b of data.books) if (!here.has(b.edition.sha256)) await fetchFile?.(b);
  const encoder = new TextEncoder();
  const json = encoder.encode(JSON.stringify(data));
  const manifest: Manifest = {
    format: BACKUP_FORMAT, version: BACKUP_VERSION, exportedAt: now(), dataSha256: await sha256(json),
    // Two copies of one book share one file.
    files: [...new Map(data.books.map((b) => [b.edition.sha256, { sha256: b.edition.sha256, sizeBytes: b.edition.sizeBytes }])).values()],
  };
  const parts: BlobPart[] = [];
  let failure: Error | null = null;
  const zip = new Zip((err, chunk) => (err ? (failure = err) : parts.push(chunk as Uint8Array<ArrayBuffer>)));
  const add = (name: string, bytes: Uint8Array) => {
    const entry = new ZipPassThrough(name);
    zip.add(entry);
    entry.push(bytes, true);
  };
  add("manifest.json", encoder.encode(JSON.stringify(manifest, null, 2)));
  add("data.json", json);
  for (const f of manifest.files) {
    const blob = await (await db()).get("files", f.sha256);
    if (!blob) throw new Error("book file missing");
    add(`books/${f.sha256}`, new Uint8Array(await blob.arrayBuffer()));
  }
  zip.end();
  if (failure) throw failure;
  return new Blob(parts, { type: "application/zip" });
}

/** Everything is checked first; a damaged backup changes nothing. Items already on the device win unless the backup is newer. */
export async function restoreBackup(file: Blob): Promise<{ books: number; notes: number }> {
  let entries: Record<string, Uint8Array>;
  try {
    entries = unzipSync(new Uint8Array(await file.arrayBuffer()));
  } catch {
    throw new BackupError("notFolio", "not a zip");
  }
  const read = (name: string) => {
    const e = entries[name];
    if (!e) throw new BackupError(name === "manifest.json" ? "notFolio" : "damaged", name);
    return e as Uint8Array<ArrayBuffer>;
  };
  const manifest = parseManifest(new TextDecoder().decode(read("manifest.json")));
  if ((await sha256(read("data.json"))) !== manifest.dataSha256) throw new BackupError("damaged", "data checksum");
  const data = parseLibraryData(new TextDecoder().decode(read("data.json")), manifest);
  const files = new Map<string, Blob>();
  for (const f of manifest.files) {
    const bytes = read(`books/${f.sha256}`);
    if ((await sha256(bytes)) !== f.sha256) throw new BackupError("damaged", "book checksum");
    files.set(f.sha256, new Blob([bytes]));
  }
  const merged = merge(await readAll(), data);
  await writeAll(merged, files);
  return { books: merged.books.length, notes: merged.annotations.length };
}

function merge(here: LibraryData, incoming: LibraryData): LibraryData {
  // The same file imported separately on two devices has two ids. Notes move to the copy already here.
  // Each copy here takes at most one incoming copy, so a deliberate second copy stays separate.
  const editions = new Map<string, string>();
  const taken = new Set(incoming.books.map((b) => b.edition.id));
  const books = incoming.books.filter((b) => {
    if (here.books.some((h) => h.edition.id === b.edition.id)) return false;
    const mine = here.books.find((h) => h.edition.sha256 === b.edition.sha256 && !taken.has(h.edition.id));
    if (!mine) return true;
    taken.add(mine.edition.id);
    editions.set(b.edition.id, mine.edition.id);
    return false;
  });
  const move = <T extends { editionId: string; locator?: { editionId: string } }>(r: T): T => {
    const editionId = editions.get(r.editionId) ?? r.editionId;
    return { ...r, editionId, ...(r.locator && { locator: { ...r.locator, editionId } }) };
  };
  const fresh = <T extends { editionId: string }>(rows: T[], mine: T[], key: (r: T) => string) => {
    const stamp = (r: T) => (r as { updatedAt?: string }).updatedAt ?? "";
    const known = new Map(mine.map((r) => [key(r), r]));
    return rows.map(move).filter((r) => {
      const old = known.get(key(r));
      return !old || stamp(r) > stamp(old);
    });
  };
  return {
    books,
    positions: fresh(incoming.positions, here.positions, (r) => r.editionId),
    bookmarks: fresh(incoming.bookmarks, here.bookmarks, (r) => r.id),
    annotations: fresh(incoming.annotations, here.annotations, (r) => r.id),
    ink: fresh(incoming.ink, here.ink, (r) => r.id),
  };
}
