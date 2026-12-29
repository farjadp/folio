/** What the "your own server" screens need, and nothing more. There is no central Folio service and no account:
    each person runs one server for their own devices and connects with a code or an address.
    The exact fields wait for docs/13-ACCOUNT-SYNC.md, which was being rewritten for this plan on 2026-12-28. */
import type { Lang } from "../lang";

export interface Server { address: string }
export interface Device { id: string; name: string; lastSeen: string; current: boolean }
export interface StorageUse { books: number; notes: number; /** Left out when the server sets none. */ limit?: number }

export interface SyncService {
  /** Only a fake has this: the label that every screen then shows. */
  readonly fake?: Record<Lang, string>;
  current(): Promise<Server | undefined>;
  /** Takes what the reader pasted: a connection code or the address of a server. */
  connect(codeOrAddress: string): Promise<Server>;
  /** Only this browser forgets the server. Everything on the server and on the devices stays. */
  disconnect(): Promise<void>;
  devices(): Promise<Device[]>;
  removeDevice(id: string): Promise<void>;
  storage(): Promise<StorageUse>;
  /** The devices and sizes the server keeps, as a file. Books and notes leave through a backup in the reader. */
  exportInfo(): Promise<Blob>;
  /** Erases everything on the server and disconnects. The library on every device stays. */
  eraseServer(): Promise<void>;
}

export type SyncProblem = "code" | "offline" | "not-connected";
export class SyncError extends Error {
  readonly problem: SyncProblem;
  constructor(problem: SyncProblem) {
    super(problem);
    this.problem = problem;
  }
}

/** No service exists yet, so a build for readers has none and these pages say that sync is coming.
    The fake is loaded only by the development server; the build drops this branch, and e2e/run.mjs checks that. */
export async function openSyncService(): Promise<SyncService | undefined> {
  if (import.meta.env.DEV) return (await import("./fake")).fakeSyncService();
  return undefined;
}
