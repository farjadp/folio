import type { Annotation, Book, Bookmark, InkStroke, MarginSheet, ReadingPosition, SheetItem, SheetStroke } from "./types";

/**
 * Sync contract, version 1. Clients merge; the server only stores sealed records and never sees these shapes.
 * Swift must give the same answers: fixtures/sync-v1.json. Design and reasons: docs/13-ACCOUNT-SYNC.md.
 */
export const SYNC_VERSION = 1;

export interface SyncData {
  book: Book;
  position: ReadingPosition;
  bookmark: Bookmark;
  annotation: Annotation;
  ink: InkStroke;
  sheet: MarginSheet;
  sheetInk: SheetStroke;
  sheetItem: SheetItem;
}
export type SyncType = keyof SyncData;
/**
 * A new kind of record needs: its shape in SyncData, its name here, a line in dataFits, and a place in each app's store.
 * An app that does not know a kind yet leaves those records alone and reads them after an update.
 */
export const SYNC_TYPES = ["book", "position", "bookmark", "annotation", "ink", "sheet", "sheetInk", "sheetItem"] as const satisfies readonly SyncType[];
/** Others live inside these. Deleted, they keep their details for a while, in case something unseen inside needs them back. */
export const holdsOthers = (type: SyncType) => type === "book" || type === "sheet";
/** The sheet that a row lies on. It is shown only when that sheet is here. */
export const sheetOf = (type: SyncType, data: SyncData[SyncType]) => (type === "sheetInk" || type === "sheetItem" ? (data as SheetStroke | SheetItem).sheetId : undefined);
/** The picture that a row shows. Its file travels apart from the records, like a book, and can arrive later. */
export const assetOf = (type: SyncType, data: SyncData[SyncType]) => (type === "sheetItem" ? (data as SheetItem).asset : undefined);

/** How many revisions of a record each device has made. Shows whether one version was made knowing the other. */
export type Clock = Record<string, number>;

export interface SyncRecord<T extends SyncType = SyncType> {
  v: typeof SYNC_VERSION;
  type: T;
  /** The id of the row. For a position, the edition id. */
  id: string;
  clock: Clock;
  /** Logical revision: one more than the highest revision its author had seen. Orders concurrent versions. */
  rev: number;
  /** Time of the edit, UTC with milliseconds. Decides only between concurrent versions of equal revision. */
  at: string;
  /** Device that made the edit. */
  by: string;
  /** Tombstone. */
  deleted?: true;
  /** Null in a tombstone, except that a deleted book or sheet keeps its details until they are purged, so it can return. */
  data: SyncData[T] | null;
}

export type SyncProblem = "newerVersion" | "damaged";
export class SyncError extends Error {
  constructor(readonly problem: SyncProblem, detail: string) {
    super(detail);
  }
}

/** JSON with sorted keys and without undefined, so equal records give equal text on every device. */
export function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map((v) => canonical(v ?? null)).join(",")}]`;
  if (value && typeof value === "object")
    return `{${Object.entries(value)
      .filter(([, v]) => v !== undefined)
      .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
      .map(([k, v]) => `${JSON.stringify(k)}:${canonical(v)}`)
      .join(",")}}`;
  return JSON.stringify(value) ?? "null";
}

export type ClockOrder = "same" | "before" | "after" | "concurrent";
export function compareClocks(a: Clock, b: Clock): ClockOrder {
  let ahead = false;
  let behind = false;
  for (const device of new Set([...Object.keys(a), ...Object.keys(b)])) {
    const x = a[device] ?? 0;
    const y = b[device] ?? 0;
    if (x > y) ahead = true;
    if (x < y) behind = true;
  }
  return ahead ? (behind ? "concurrent" : "after") : behind ? "before" : "same";
}

function joinClocks(a: Clock, b: Clock): Clock {
  const out: Clock = { ...a };
  for (const [device, n] of Object.entries(b)) out[device] = Math.max(out[device] ?? 0, n);
  return out;
}

/** The next version of a record, made on this device. `data` null deletes it. */
export function editRecord<T extends SyncType>(
  previous: SyncRecord<T> | undefined,
  type: T,
  id: string,
  data: SyncData[T] | null,
  author: { device: string; at: string },
): SyncRecord<T> {
  const clock = { ...previous?.clock };
  clock[author.device] = (clock[author.device] ?? 0) + 1;
  return {
    v: SYNC_VERSION, type, id, clock, rev: (previous?.rev ?? 0) + 1, at: author.at, by: author.device,
    ...(data === null && { deleted: true as const }),
    data: data ?? (holdsOthers(type) ? (previous?.data ?? null) : null),
  };
}

/** Above 0 when a comes later. A total order, so every device picks the same version. */
function compareEdits(a: SyncRecord, b: SyncRecord): number {
  const text = (x: string, y: string) => (x < y ? -1 : x > y ? 1 : 0);
  return a.rev - b.rev || text(a.at, b.at) || text(a.by, b.by) || text(canonical(a), canonical(b));
}

/** What the reader would notice. Bookkeeping fields may differ between two equal edits. */
function content(r: SyncRecord): string {
  const { updatedAt: _u, revision: _r, ...rest } = (r.data ?? {}) as unknown as Record<string, unknown>;
  return canonical([r.deleted ?? false, rest]);
}

export interface Merged<T extends SyncType = SyncType> {
  record: SyncRecord<T>;
  /** New records that hold the versions that did not win. Their ids are the same on every device. */
  copies: SyncRecord<T>[];
}

export const conflictId = (id: string, device: string, count: number) => `${id}~${device}~${count}`;

function conflictCopy<T extends SyncType>(lost: SyncRecord<T>): SyncRecord<T> {
  const id = conflictId(lost.id, lost.by, lost.clock[lost.by] ?? 0);
  // The copy of a margin becomes a folded sheet, so no page ever has two margins. The copy of a text box lies below it.
  const item = lost.data as SheetItem;
  const mark = lost.type === "sheet" ? { kind: "sheet", folded: true } : lost.type === "sheetItem" ? { y: item.y + item.h } : { conflictOf: lost.id };
  return { ...lost, id, clock: { [lost.by]: 1 }, rev: 1, data: { ...(lost.data as SyncData[T]), id, ...mark } };
}
/** What the reader wrote on a sheet or in a text box. The emoji of a sticker does not count. */
function words(r: SyncRecord): string {
  if (r.type === "sheet") return ((r.data as MarginSheet | null)?.text ?? "").trim();
  const item = r.type === "sheetItem" ? (r.data as SheetItem | null) : null;
  return item?.kind === "text" ? (item.text ?? "").trim() : "";
}
function needsCopy(winner: SyncRecord, loser: SyncRecord): boolean {
  if (winner.type === "sheet" || winner.type === "sheetItem") return !!words(loser) && words(loser) !== words(winner);
  return winner.type === "annotation" || winner.type === "bookmark";
}

/** Field by field: a side that left a field as it was gives way. Where both changed it, the later edit wins. */
function mergeBook(winner: Book, loser: Book, base: Book): Book {
  const w = winner as unknown as Record<string, unknown>;
  const l = loser as unknown as Record<string, unknown>;
  const b = base as unknown as Record<string, unknown>;
  const out: Record<string, unknown> = {};
  for (const key of new Set([...Object.keys(w), ...Object.keys(l)])) {
    const value = canonical(w[key]) === canonical(b[key]) ? l[key] : w[key];
    if (value !== undefined) out[key] = value;
  }
  out.updatedAt = winner.updatedAt > loser.updatedAt ? winner.updatedAt : loser.updatedAt;
  return out as unknown as Book;
}

/**
 * Two clocks can be concurrent only because a third device merged one version again. When the author of `one` had read
 * the very edit that `other` holds, and then replaced or deleted it, that is no conflict. If in doubt: false. A book can
 * hold fields of both sides, so there it is always in doubt.
 */
const hadRead = (one: SyncRecord, other: SyncRecord) => one.type !== "book" && (one.clock[other.by] ?? 0) >= other.clock[other.by]!;

/**
 * Joins two versions of one record. Pure, the same for (a, b) and (b, a), and safe to repeat.
 * - One was made knowing the other: it wins.
 * - One side had read the edit that the other holds (see hadRead): it wins, without a copy.
 * - Deleted on one side, edited on the other without knowing: the edit stays.
 * - Annotation or bookmark edited on both: the later one stays and the other becomes a conflict copy.
 * - Sheet or margin with other words on both: the same, and the copy is a folded sheet. An empty one gives way to words.
 * - Text box with other words on both: the same, and the copy lies below it.
 * - Position, moved stroke, picture or sticker: the later one stays. Book: see mergeBook; `base` is the last version both sides had.
 */
export function mergeRecords<T extends SyncType>(a: SyncRecord<T>, b: SyncRecord<T>, base?: Book): Merged<T> {
  if (a.type !== b.type || a.id !== b.id) throw new SyncError("damaged", "different records");
  const order = compareClocks(a.clock, b.clock);
  if (order === "after") return { record: a, copies: [] };
  if (order === "before") return { record: b, copies: [] };
  let [winner, loser] = compareEdits(a, b) >= 0 ? [a, b] : [b, a];
  const winnerRead = order === "concurrent" && hadRead(winner, loser);
  const loserRead = order === "concurrent" && hadRead(loser, winner);
  if (loserRead && !winnerRead) [winner, loser] = [loser, winner];
  else if (winner.deleted && !loser.deleted && winnerRead === loserRead) [winner, loser] = [loser, winner];
  else if (!winnerRead && !winner.deleted && !loser.deleted && !words(winner) && words(loser)) [winner, loser] = [loser, winner];
  const record: SyncRecord<T> = { ...winner, clock: joinClocks(a.clock, b.clock), rev: Math.max(a.rev, b.rev) };
  if (winnerRead || loserRead || winner.deleted || loser.deleted || content(a) === content(b)) return { record, copies: [] };
  if (a.type === "book" && base) record.data = mergeBook(winner.data as Book, loser.data as Book, base) as SyncData[T];
  return { record, copies: needsCopy(record, loser) ? [conflictCopy(loser)] : [] };
}

/** The book that a row belongs to. */
export function editionOf(type: SyncType, data: SyncData[SyncType]): string {
  return type === "book" ? (data as Book).edition.id : (data as ReadingPosition).editionId;
}

/**
 * Moves a row to another copy of the same file, when two devices imported it separately. The id changes too for a reading
 * position and for a margin, because both are named after the edition.
 */
export function moveToEdition<T extends Exclude<SyncType, "book">>(type: T, data: SyncData[T], editionId: string): { id: string; data: SyncData[T] } {
  const row = data as unknown as { id?: string; editionId: string; locator?: object; anchor?: object; kind?: string; sheetId?: string };
  const old = `margin~${row.editionId}~`;
  const renamed = (id: string) => (id.startsWith(old) && /^\d+$/.test(id.slice(old.length)) ? `margin~${editionId}~${id.slice(old.length)}` : id);
  const moved = {
    ...row, editionId,
    ...(row.locator && { locator: { ...row.locator, editionId } }),
    ...(row.anchor && { anchor: { ...row.anchor, editionId } }),
    ...(type === "sheet" && { id: renamed(row.id!) }),
    ...(row.sheetId !== undefined && { sheetId: renamed(row.sheetId) }),
  };
  return { id: type === "position" ? editionId : moved.id!, data: moved as unknown as SyncData[T] };
}

const isObject = (x: unknown): x is Record<string, unknown> => typeof x === "object" && x !== null && !Array.isArray(x);
const count = (n: unknown) => Number.isSafeInteger(n) && (n as number) > 0;

/** Checks everything that merging and storing rely on. `newerVersion` means: leave it alone and ask for an update. */
export function parseSyncRecord(json: string): SyncRecord {
  let r: unknown;
  try {
    r = JSON.parse(json);
  } catch {
    throw new SyncError("damaged", "not JSON");
  }
  if (!isObject(r) || !count(r.v)) throw new SyncError("damaged", "version");
  if ((r.v as number) > SYNC_VERSION) throw new SyncError("newerVersion", `version ${r.v}`);
  if (typeof r.type !== "string") throw new SyncError("damaged", "type");
  if (!(SYNC_TYPES as readonly string[]).includes(r.type)) throw new SyncError("newerVersion", "unknown type");
  const type = r.type as SyncType;
  const clockFits =
    isObject(r.clock) && Object.values(r.clock).every(count) && typeof r.by === "string" && Object.hasOwn(r.clock, r.by);
  if (typeof r.id !== "string" || !r.id || !clockFits || !count(r.rev)) throw new SyncError("damaged", "revision");
  if (typeof r.at !== "string" || !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3}Z$/.test(r.at)) throw new SyncError("damaged", "time");
  if (r.deleted !== undefined && r.deleted !== true) throw new SyncError("damaged", "deleted");
  if (r.data === null ? !r.deleted : !dataFits(type, r.id, r.data) || (r.deleted && !holdsOthers(type)))
    throw new SyncError("damaged", "data");
  return r as unknown as SyncRecord;
}

function dataFits(type: SyncType, id: string, data: unknown): boolean {
  if (!isObject(data)) return false;
  if (type === "position") return data.editionId === id && isObject(data.locator);
  if (data.id !== id) return false;
  if (type === "book")
    return isObject(data.edition) && typeof data.edition.id === "string" && /^[0-9a-f]{64}$/.test(String(data.edition.sha256));
  if (typeof data.editionId !== "string") return false;
  if (type === "ink") return Array.isArray(data.points);
  if (type === "sheetInk") return Array.isArray(data.points) && typeof data.sheetId === "string";
  if (type === "sheetItem") return typeof data.sheetId === "string" && itemFits(data);
  if (type === "sheet") return isObject(data.anchor) && typeof data.kind === "string" && typeof data.text === "string";
  return isObject(data.locator);
}
function itemFits(item: Record<string, unknown>): boolean {
  if (typeof item.kind !== "string" || !["x", "y", "w", "h", "rotation", "order"].every((k) => typeof item[k] === "number")) return false;
  if (item.text !== undefined && typeof item.text !== "string") return false;
  if (item.asset === undefined) return item.kind !== "image";
  // The checksum becomes the name of a file.
  return isObject(item.asset) && /^[0-9a-f]{64}$/.test(String(item.asset.sha256)) && count(item.asset.sizeBytes) && typeof item.asset.type === "string";
}
