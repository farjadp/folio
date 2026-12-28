import type { Annotation, Book, Bookmark, InkStroke, MarginSheet, ReadingPosition, SheetItem, SheetStroke } from "./types";

export const BACKUP_FORMAT = "folio-backup";
export const BACKUP_VERSION = 1;

export interface LibraryData {
  books: Book[];
  positions: ReadingPosition[];
  bookmarks: Bookmark[];
  annotations: Annotation[];
  ink: InkStroke[];
  /** Only the iPad app writes these two. Absent in backups made before margins. */
  sheets?: MarginSheet[];
  sheetInk?: SheetStroke[];
  /** Pictures are not in the manifest: `pictures/<sha256>` is checked against the asset of the item. Absent before version 4 of the iPad database. */
  sheetItems?: SheetItem[];
}
export const TABLES = ["books", "positions", "bookmarks", "annotations", "ink"] as const satisfies readonly (keyof LibraryData)[];

/** manifest.json at the root of the .folio zip. data.json and books/<sha256> sit beside it. */
export interface Manifest {
  format: typeof BACKUP_FORMAT;
  version: number;
  exportedAt: string;
  dataSha256: string;
  files: { sha256: string; sizeBytes: number }[];
}

export type BackupProblem = "notFolio" | "newerVersion" | "damaged";
export class BackupError extends Error {
  constructor(readonly problem: BackupProblem, detail: string) {
    super(detail);
  }
}

export function parseManifest(json: string): Manifest {
  let m: Manifest;
  try {
    m = JSON.parse(json);
  } catch {
    throw new BackupError("notFolio", "manifest is not JSON");
  }
  if (m?.format !== BACKUP_FORMAT || !Number.isInteger(m.version)) throw new BackupError("notFolio", "wrong format");
  if (m.version > BACKUP_VERSION) throw new BackupError("newerVersion", `version ${m.version}`);
  if (
    typeof m.dataSha256 !== "string" ||
    !Array.isArray(m.files) ||
    m.files.some((f) => !/^[0-9a-f]{64}$/.test(f?.sha256) || typeof f.sizeBytes !== "number")
  )
    throw new BackupError("damaged", "manifest fields");
  return m;
}

/** Checks shape and references, so a restore never leaves notes that point at a missing book. */
export function parseLibraryData(json: string, manifest: Manifest): LibraryData {
  let d: LibraryData;
  try {
    d = JSON.parse(json);
  } catch {
    throw new BackupError("damaged", "data is not JSON");
  }
  for (const t of TABLES) {
    const key = t === "positions" ? "editionId" : "id";
    const rows = d?.[t] as unknown;
    if (!Array.isArray(rows) || rows.some((r) => typeof r?.[key] !== "string")) throw new BackupError("damaged", t);
  }
  const files = new Set(manifest.files.map((f) => f.sha256));
  if (d.books.some((b) => !b.edition?.id || !files.has(b.edition.sha256))) throw new BackupError("damaged", "missing book file");
  const editions = new Set(d.books.map((b) => b.edition.id));
  for (const t of ["positions", "bookmarks", "annotations", "ink"] as const)
    if (d[t].some((r) => !editions.has(r.editionId))) throw new BackupError("damaged", `${t} without a book`);
  if (d.sheets !== undefined || d.sheetInk !== undefined || d.sheetItems !== undefined) {
    const { sheets = [], sheetInk = [], sheetItems = [] } = d;
    const fits = (rows: unknown) => Array.isArray(rows) && rows.every((r) => typeof r?.id === "string" && editions.has(r.editionId));
    if (!fits(sheets) || !fits(sheetInk) || !fits(sheetItems)) throw new BackupError("damaged", "sheets");
    const known = new Set(sheets.map((s) => s.id));
    if (sheetInk.some((r) => !known.has(r.sheetId))) throw new BackupError("damaged", "ink without a sheet");
    if (sheetItems.some((r) => !known.has(r.sheetId))) throw new BackupError("damaged", "item without a sheet");
    // The checksum becomes the name of a file.
    if (sheetItems.some((r) => r.kind === "image" && !/^[0-9a-f]{64}$/.test(r.asset?.sha256 ?? ""))) throw new BackupError("damaged", "picture");
  }
  return d;
}
