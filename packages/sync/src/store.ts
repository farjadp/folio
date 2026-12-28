import type { Book, Clock, Edition, SyncData, SyncType } from "@folio/core";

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
  edition: string;
  clock: Clock;
  rev: number;
  at: string;
  by: string;
  deleted?: true;
  /** Server version this row was last equal to or made from. 0: the server does not have it. */
  version: number;
  /** Has something the server does not. */
  dirty: boolean;
  /** This revision may have reached the server, so a further edit needs a new one. */
  sent: boolean;
  /** Fingerprint of the row when sync last looked. A different one now means the reader edited it. */
  print: string;
  /** A row that waits for its book, or the details of a deleted book. */
  data?: RowData;
  /** Books only: the last version shared with the server, to merge field by field. */
  base?: Book;
}

export interface SyncState {
  on: boolean;
  account: string;
  library: string;
  /** Random, made on this device, never copied to another. */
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
  /** Clears all entries and the uploaded list first: another account or a new cloud library. */
  startOver?: boolean;
  state?: Partial<SyncState>;
  entries?: [LocalKey, Entry | null][];
  rows?: RowChange[];
  clearDeletions?: LocalKey[];
  /** Names of files whose upload finished. */
  uploaded?: string[];
}

export interface Snapshot {
  state?: SyncState;
  entries: Map<LocalKey, Entry>;
  rows: Row[];
  /**
   * Rows the reader deleted, written by the app in the same transaction as the delete. For a book, the book alone is
   * enough. A row that is only missing counts as lost and is fetched again; it is never deleted elsewhere.
   */
  deletions: LocalKey[];
  uploaded: Set<string>;
}

/** Each platform implements this on its own database. */
export interface LibraryStore {
  /** Only the state, without reading the library. */
  state(): Promise<SyncState | undefined>;
  /** One consistent read. */
  load(): Promise<Snapshot>;
  /** All or nothing, durable, in one transaction. False, and nothing written, when a row differs from `was`. */
  commit(batch: Batch): Promise<boolean>;
}

/** The original book files, by SHA-256. */
export interface FileStore {
  read(sha256: string): Promise<Blob | undefined>;
  write(edition: Edition, file: Blob): Promise<void>;
}

/** Small values: session tokens and library keys. On Apple devices, the Keychain. */
export interface SecretStore {
  get<T>(name: string): Promise<T | undefined>;
  /** Undefined removes it. */
  set(name: string, value: unknown): Promise<void>;
}
