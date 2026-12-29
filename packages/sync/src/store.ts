import type { Clock, Edition, SheetAsset, SyncData, SyncRecord, SyncType } from "@folio/core";

/** "annotation/<id>". Names a row on this device; the server sees Entry.name. */
export type LocalKey = string;
export const localKey = (type: SyncType, id: string): LocalKey => `${type}/${id}`;

export type RowData = SyncData[SyncType];
export interface Row {
  type: SyncType;
  id: string;
  data: RowData;
}

/** What sync knows about one row. Lives beside the library, in the same database. */
export interface Entry {
  type: SyncType;
  id: string;
  /** Name on the server. */
  name: string;
  /** Its book, by edition, or its notebook. */
  edition: string;
  /** The sheet or notebook page it lies on. */
  sheet?: string;
  clock: Clock;
  rev: number;
  at: string;
  by: string;
  deleted?: true;
  within?: SyncRecord["within"];
  /** Server version this row was last equal to or made from. 0: the server does not have it. */
  version: number;
  /** Has something the server does not. */
  dirty: boolean;
  /** This revision may have reached the server, so a further edit needs a new one. */
  sent: boolean;
  /** Fingerprint of the row when sync last looked. A different one now means the reader edited it. */
  print: string;
  /**
   * A row that waits for its book, notebook, sheet or page, or for an app that can show it. In a deleted entry, what may
   * still come back: details of a book, notebook, sheet or page, or a row that went `within` one of them.
   */
  data?: RowData;
  /** Books, notebooks, sheets and pages only: the last version shared with the server. */
  base?: RowData;
}

export interface SyncState {
  on: boolean;
  /** Which server this library belongs to. It outlives erasing the server, but not a new owner. */
  server: string;
  library: string;
  /** Random, made on this device, never copied to another. A new one for each server. */
  device: string;
  cursor: number;
  /** Records on the server this version of the app cannot read: name to version. They are never overwritten. */
  unread: Record<string, number>;
  /** What this app could read when it filled `unread`. */
  reader: string;
  lastSyncedAt?: string;
}

export interface RowChange {
  type: SyncType;
  id: string;
  /** Null removes the row. */
  data: RowData | null;
  /** What sync saw there. When the row differs now, the reader was faster and nothing may be written. */
  was?: RowData;
}

export interface Batch {
  /** Another server: clears all entries, deletions and the uploaded list first, then writes `entries`. */
  startOver?: boolean;
  state?: Partial<SyncState>;
  entries?: [LocalKey, Entry | null][];
  rows?: RowChange[];
  clearDeletions?: LocalKey[];
  /** Names of files whose upload finished. */
  uploaded?: string[];
  /** Names that the server no longer has. */
  notUploaded?: string[];
}

export interface Snapshot {
  state?: SyncState;
  entries: Map<LocalKey, Entry>;
  rows: Row[];
  /**
   * Rows the reader deleted, written by the app in the same transaction as the delete. For a book, a notebook, a
   * sheet or a page, that alone is enough. A row that is only missing counts as lost and is fetched again; it is never deleted elsewhere.
   */
  deletions: LocalKey[];
  uploaded: Set<string>;
}

/** Each platform implements this on its own database. */
export interface LibraryStore {
  /** Kinds this app has a place for. Others are kept beside the library, complete, until it has one. Default: all. */
  readonly kinds?: readonly SyncType[];
  /** Only the state, without reading the library. */
  state(): Promise<SyncState | undefined>;
  /** One consistent read. */
  load(): Promise<Snapshot>;
  /** All or nothing, durable, in one transaction, in the given order: a book before what is in it. False, and nothing written, when a row differs from `was`. */
  commit(batch: Batch): Promise<boolean>;
}

/** The original book files, by SHA-256. */
export interface FileStore {
  read(sha256: string): Promise<Blob | undefined>;
  write(edition: Edition, file: Blob): Promise<void>;
  /** Absent in an app that cannot show sheets: then no picture is fetched. */
  readonly pictures?: PictureStore;
}

/** Pictures on sheets, one file per SHA-256. The rows that show them may be here before them. */
export interface PictureStore {
  has(sha256: string): Promise<boolean>;
  read(sha256: string): Promise<Blob | undefined>;
  write(asset: SheetAsset, file: Blob): Promise<void>;
}

/** Small values: the connection and the library keys. On Apple devices, the Keychain. */
export interface SecretStore {
  get<T>(name: string): Promise<T | undefined>;
  /** Undefined removes it. */
  set(name: string, value: unknown): Promise<void>;
}
