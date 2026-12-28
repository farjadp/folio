/** In-memory parts for tests, here and in the extension. Not exported from the package index. */
import { canonical, type Annotation, type Book, type Edition, type InkStroke, type MarginSheet, type Notebook, type NotebookPage, type SheetAsset, type SheetItem, type SheetStroke, type SyncType } from "@folio/core";
import { RemoteError, type Change, type LibraryInfo, type RecordRemote } from "./remote";
import { localKey, type Batch, type Entry, type FileStore, type LibraryStore, type LocalKey, type RowData, type SecretStore, type Snapshot, type SyncState } from "./store";

const copy = <T>(x: T): T => structuredClone(x);

export const WITHOUT_SHEETS: readonly SyncType[] = ["book", "position", "bookmark", "annotation", "ink"];

/** A device's database. */
export class MemoryLibrary implements LibraryStore {
  rows = new Map<LocalKey, { type: SyncType; id: string; data: RowData }>();
  entries = new Map<LocalKey, Entry>();
  deletions = new Set<LocalKey>();
  uploaded = new Set<string>();
  current?: SyncState;
  /** An app without margins and sheets: `MemoryLibrary(WITHOUT_SHEETS)`. */
  constructor(readonly kinds?: readonly SyncType[]) {}
  /** Runs before a commit is applied: a reader who is faster than sync, or a crash. */
  beforeCommit?: (batch: Batch) => void;

  put(type: SyncType, data: RowData) {
    const { id: own, notebookId, editionId } = data as { id?: string; notebookId?: string; editionId?: string };
    const id = own ?? notebookId ?? editionId!;
    this.rows.set(localKey(type, id), { type, id, data: copy(data) });
  }
  /** What the app does: removes the row and says so. A book, a notebook, a sheet and a page take their rows with them. */
  remove(type: SyncType, id: string) {
    const k = localKey(type, id);
    const row = this.rows.get(k);
    this.rows.delete(k);
    this.deletions.add(k);
    if (type === "sheet" || type === "notebookPage") for (const [c, r] of this.rows) if ((r.data as { sheetId?: string }).sheetId === id) this.rows.delete(c);
    if (type === "notebook")
      for (const [c, r] of this.rows) if (r.type.startsWith("notebook") && [(r.data as NotebookPage).notebookId, (r.data as SheetItem).editionId].includes(id)) this.rows.delete(c);
    if (type !== "book" || !row) return;
    const edition = (row.data as Book).edition.id;
    for (const [c, r] of this.rows) if ((r.data as { editionId?: string }).editionId === edition) this.rows.delete(c);
  }
  get<T extends RowData>(type: SyncType, id: string) {
    return this.rows.get(localKey(type, id))?.data as T | undefined;
  }
  all<T extends RowData>(type: SyncType) {
    return [...this.rows.values()].filter((r) => r.type === type).map((r) => r.data as T);
  }
  /** Rows only, in a fixed order, to compare two devices. */
  picture = () => canonical([...this.rows.entries()].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, r]) => [k, r.data]));

  state = async () => copy(this.current);
  async load(): Promise<Snapshot> {
    return copy({
      ...(this.current && { state: this.current }), entries: this.entries, rows: [...this.rows.values()], deletions: [...this.deletions], uploaded: this.uploaded,
    });
  }
  async commit(batch: Batch): Promise<boolean> {
    this.beforeCommit?.(batch);
    for (const r of batch.rows ?? []) {
      const now = this.rows.get(localKey(r.type, r.id))?.data;
      if ((now && canonical(now)) !== (r.was && canonical(r.was))) return false;
    }
    const b = copy(batch);
    for (const r of b.rows ?? []) {
      if (r.data) this.rows.set(localKey(r.type, r.id), { type: r.type, id: r.id, data: r.data });
      else this.rows.delete(localKey(r.type, r.id));
    }
    if (b.startOver) for (const m of [this.entries, this.deletions, this.uploaded]) m.clear();
    for (const [k, e] of b.entries ?? []) {
      if (e) this.entries.set(k, e);
      else this.entries.delete(k);
    }
    for (const k of b.clearDeletions ?? []) this.deletions.delete(k);
    for (const n of b.uploaded ?? []) this.uploaded.add(n);
    for (const n of b.notUploaded ?? []) this.uploaded.delete(n);
    if (b.state) this.current = { ...this.current, ...b.state } as SyncState;
    return true;
  }
}

export class MemoryFiles implements FileStore {
  files = new Map<string, Blob>();
  read = async (sha256: string) => this.files.get(sha256);
  async write(edition: Edition, file: Blob) {
    this.files.set(edition.sha256, file);
  }
  images = new Map<string, Blob>();
  pictures = {
    has: async (sha256: string) => this.images.has(sha256),
    read: async (sha256: string) => this.images.get(sha256),
    write: async (asset: SheetAsset, file: Blob) => void this.images.set(asset.sha256, file),
  };
}
export class MemorySecrets implements SecretStore {
  values = new Map<string, unknown>();
  get = async <T>(name: string) => this.values.get(name) as T | undefined;
  async set(name: string, value: unknown) {
    if (value === undefined) this.values.delete(name);
    else this.values.set(name, value);
  }
}

/** Records only, for the engine's tests. Everything else is tested on the real server: see ../test/server.ts. */
export class MemoryServer implements RecordRemote {
  info: LibraryInfo | null = null;
  records = new Map<string, { version: number; body: string }>();
  pageSize = 500;
  /** Called with the name of each request, before and after it takes effect. Throw to fail there. */
  before?: (request: string) => void;
  after?: (request: string) => void;

  private async run<T>(request: string, work: () => T): Promise<T> {
    await Promise.resolve();
    this.before?.(request);
    const r = copy(work());
    this.after?.(request);
    return r;
  }
  private check(library: string) {
    if (this.info?.library !== library) throw new RemoteError("libraryChanged");
    return this.info;
  }
  open = () => this.run("open", () => this.info);
  create = (keyId: string, wrappedKey: string) =>
    this.run("create", () => (this.info ??= { library: crypto.randomUUID(), keyId, wrappedKey, version: 0, fileBytes: 0, files: true }));
  push = (library: string, changes: Change[]) =>
    this.run("push", () => {
      const info = this.check(library);
      return changes.map(({ key, base, body }) => {
        const old = this.records.get(key);
        if (old?.body === body) return { key, ok: true, version: old.version };
        if ((old?.version ?? 0) !== base) return { key, ok: false, version: old?.version ?? 0 };
        this.records.set(key, { version: ++info.version, body });
        return { key, ok: true, version: info.version };
      });
    });
  pull = (library: string, after: number) =>
    this.run("pull", () => {
      const info = this.check(library);
      const items = [...this.records].map(([key, r]) => ({ key, ...r })).filter((r) => r.version > after).sort((a, b) => a.version - b.version);
      return { items: items.slice(0, this.pageSize), version: info.version, more: items.length > this.pageSize };
    });
}

const START = Date.UTC(2026, 11, 28, 8);
export const minute = (n: number) => new Date(START + n * 60_000).toISOString();
export const makeBook = (id: string, extra: Partial<Book> = {}, sha256 = "ab".repeat(32), sizeBytes = 10): Book => ({
  id, title: `Book ${id}`, author: "", direction: "rtl", status: "reading", favorite: false, createdAt: minute(0), updatedAt: minute(0),
  edition: { id: `e-${id}`, format: "pdf", fileName: `${id}.pdf`, sha256, sizeBytes, importedAt: minute(0) }, ...extra,
});
const place = (edition: string, pageIndex = 0) => ({ v: 1, kind: "pdf", editionId: edition, pageIndex }) as const;
export const makeNote = (id: string, edition: string, personalText: string, at = 0): Annotation => ({
  id, editionId: edition, type: "note", locator: place(edition), quote: "", personalText, color: "sun", place: "1", forReview: false, revision: 1,
  createdAt: minute(0), updatedAt: minute(at),
});
export const makeStroke = (id: string, edition: string, order = 0): InkStroke => ({
  id, editionId: edition, pageIndex: 0, tool: "pen", color: "#192D42", width: 0.004, points: [[0.1, 0.2, 0.5], [0.2, 0.2, 0.5]], order, createdAt: minute(0),
});
export const makeSheet = (id: string, edition: string, text: string, at = 0): MarginSheet => ({
  id, editionId: edition, anchor: place(edition), kind: id.startsWith("margin~") ? "margin" : "sheet", ordinal: 0, paperStyle: "plain", text, folded: false,
  createdAt: minute(0), updatedAt: minute(at),
});
export const makeSheetStroke = (id: string, edition: string, sheetId: string, order = 0): SheetStroke => ({
  id, editionId: edition, sheetId, tool: "pen", color: "#192D42", width: 0.004, points: [[0.1, 0.2, 0.5], [0.2, 0.2, 0.5]], order, createdAt: minute(0), updatedAt: minute(0),
});
export const makeItem = (id: string, edition: string, sheetId: string, extra: Partial<SheetItem> = {}): SheetItem => ({
  id, editionId: edition, sheetId, kind: "text", x: 0.5, y: 0.25, w: 0.5, h: 0.125, rotation: 0, order: 0, createdAt: minute(0), updatedAt: minute(0), ...extra,
});
export const makeNotebook = (id: string, extra: Partial<Notebook> = {}): Notebook => ({
  id, title: id, cover: "navy", paperStyle: "ruled", direction: "rtl", order: 1, archived: false, createdAt: minute(0), updatedAt: minute(0), ...extra,
});
export const makePage = (id: string, notebookId: string, text = "", extra: Partial<NotebookPage> = {}): NotebookPage => ({
  id, notebookId, order: 1, paperStyle: "ruled", text, folded: false, createdAt: minute(0), updatedAt: minute(0), ...extra,
});
export const makePosition = (edition: string, page: number, at: number) => ({
  editionId: edition, locator: place(edition, page), progress: page / 100, label: String(page), updatedAt: minute(at),
});
