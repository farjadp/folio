import { libraryKeys, newRecoveryCode, readRecoveryCode, SealError, toHex, unwrapLibraryKey, wrapLibraryKey, type Edition, type LibraryKeys } from "@folio/core";
import { SyncEngine, type Report } from "./engine";
import { FileSync, type Progress } from "./files";
import { connect, RemoteError, type Fetch, type FileRemote, type LibraryInfo, type Problem, type RecordRemote, type ServerAddress } from "./remote";
import { Session, type User } from "./session";
import type { FileStore, LibraryStore, SecretStore } from "./store";

export type Phase =
  | "signedOut"
  /** Signed in, nothing is sent. */
  | "off"
  /** This device needs the recovery code. */
  | "locked"
  /** This library belongs to another account. Ask the reader before `turnOn({ takeOver: true })`. */
  | "otherAccount"
  | "idle"
  | "syncing"
  /** Will try again at `retryAt`. */
  | "waiting";

export interface Status {
  phase: Phase;
  user?: User;
  problem?: Problem;
  pending: number;
  unread: number;
  tooLarge: number;
  /** Files are still to be sent. */
  filesPending: boolean;
  lastSyncedAt?: string;
  retryAt?: number;
}

export interface FolioSyncOptions {
  server: ServerAddress;
  library: LibraryStore;
  files: FileStore;
  secrets: SecretStore;
  fetch?: Fetch;
  now?: () => number;
  /** Runs one sync at a time across tabs. By default the browser's Web Locks. */
  exclusive?: <T>(work: () => Promise<T>) => Promise<T>;
  /** For tests. */
  remote?: RecordRemote & { files: FileRemote };
}

const KEYS = "libraryKeys";
const FIRST_WAIT = 5_000;
const LONGEST_WAIT = 15 * 60_000;
const QUIET = 2_000;
const EVERY = 5 * 60_000;

const webLock = <T>(work: () => Promise<T>): Promise<T> =>
  globalThis.navigator?.locks ? (navigator.locks.request("folio-sync", work) as Promise<T>) : work();

/**
 * One optional account for a library that works without it. Until `turnOn`, nothing leaves the device. Losing the
 * connection, signing out or deleting the account never removes anything from the library here.
 */
export class FolioSync {
  readonly session: Session;
  private remote: RecordRemote & { files: FileRemote };
  private engine: SyncEngine;
  private fileSync: FileSync;
  private now: () => number;
  private exclusive: <T>(work: () => Promise<T>) => Promise<T>;
  private listeners = new Set<(s: Status) => void>();
  private current: Status = { phase: "signedOut", pending: 0, unread: 0, tooLarge: 0, filesPending: false };
  private timer?: ReturnType<typeof setTimeout>;
  private failures = 0;
  private running?: Promise<Status>;
  private started = false;
  private cleaned = false;

  constructor(private options: FolioSyncOptions) {
    this.now = options.now ?? Date.now;
    this.exclusive = options.exclusive ?? webLock;
    this.session = new Session(options.server, options.secrets, options.fetch, this.now);
    this.remote = options.remote ?? connect(options.server, this.session, options.fetch);
    this.engine = new SyncEngine(options.library, this.remote, this.now);
    this.fileSync = new FileSync(options.library, options.files, this.remote.files, this.now);
  }

  get status(): Status {
    return this.current;
  }
  subscribe(listener: (s: Status) => void): () => void {
    this.listeners.add(listener);
    return () => void this.listeners.delete(listener);
  }
  private show(patch: Partial<Status>): Status {
    this.current = { ...this.current, problem: undefined, retryAt: undefined, ...patch };
    for (const l of this.listeners) l(this.current);
    return this.current;
  }

  /** Where this device stands. Asks nothing of the network. */
  async refresh(): Promise<Status> {
    const user = await this.session.user();
    const state = await this.options.library.state();
    const at = { user, unread: Object.keys(state?.unread ?? {}).length, lastSyncedAt: state?.lastSyncedAt };
    if (!user) return this.show({ ...at, phase: "signedOut" });
    if (state && state.account !== user.id) return this.show({ ...at, phase: "otherAccount" });
    if (!state?.on) return this.show({ ...at, phase: "off" });
    return this.show({ ...at, phase: (await this.keys()) ? "idle" : "locked" });
  }
  private keys = () => this.options.secrets.get<LibraryKeys>(KEYS);

  /**
   * The reader said yes to sync. For a new cloud library it returns the recovery code: show it, and let the reader
   * keep it, because nobody can recover it. For an existing one the phase becomes `locked` until `unlock`.
   */
  async turnOn({ takeOver = false } = {}): Promise<{ recoveryCode?: string }> {
    const user = await this.session.user();
    if (!user) throw new RemoteError("signedOut");
    const state = await this.options.library.state();
    const other = !!state && state.account !== user.id;
    if (other && !takeOver) {
      await this.refresh();
      return {};
    }
    let info = await this.remote.open();
    let recoveryCode: string | undefined;
    let keys = other ? undefined : await this.keys();
    if (!info) {
      const raw = crypto.getRandomValues(new Uint8Array(32));
      const keyId = toHex(crypto.getRandomValues(new Uint8Array(8)));
      const code = newRecoveryCode();
      info = await this.remote.create(keyId, await wrapLibraryKey(raw, code, keyId));
      // Another device may have been first. Then its key counts, and this one asks for its code.
      if (info.keyId === keyId) {
        keys = await libraryKeys(keyId, raw);
        recoveryCode = code;
      }
    }
    await this.options.secrets.set(KEYS, keys?.keyId === info.keyId ? keys : undefined);
    await this.options.library.commit({
      startOver: other,
      state: state && !other
        ? { on: true }
        : { on: true, account: user.id, library: info.library, device: state?.device ?? crypto.randomUUID(), cursor: 0, unread: {}, reader: "", lastSyncedAt: undefined },
    });
    await this.refresh();
    this.changed();
    return { ...(recoveryCode && { recoveryCode }) };
  }

  /** False when the code is wrong. */
  async unlock(code: string): Promise<boolean> {
    if (!readRecoveryCode(code)) return false;
    const info = await this.info();
    try {
      const raw = await unwrapLibraryKey(info.wrappedKey, code, info.keyId);
      await this.options.secrets.set(KEYS, await libraryKeys(info.keyId, raw));
    } catch (e) {
      if (e instanceof SealError) return false;
      throw e;
    }
    await this.refresh();
    this.changed();
    return true;
  }
  /** A new code for the same library. The old one stops working for new devices. */
  async changeRecoveryCode(oldCode: string): Promise<string | undefined> {
    if (!readRecoveryCode(oldCode)) return undefined;
    const info = await this.info();
    try {
      const raw = await unwrapLibraryKey(info.wrappedKey, oldCode, info.keyId);
      const code = newRecoveryCode();
      await this.remote.rewrap(info.library, await wrapLibraryKey(raw, code, info.keyId));
      return code;
    } catch (e) {
      if (e instanceof SealError) return undefined;
      throw e;
    }
  }
  private async info(): Promise<LibraryInfo> {
    const info = await this.remote.open();
    if (!info) throw new RemoteError("libraryChanged");
    return info;
  }

  /** Stops sending. The cloud copy and the library here both stay. */
  async turnOff(): Promise<void> {
    await this.halt();
    if (await this.options.library.state()) await this.options.library.commit({ state: { on: false } });
    await this.refresh();
  }
  async signOut(): Promise<void> {
    await this.turnOff();
    await this.options.secrets.set(KEYS, undefined);
    await this.session.signOut();
    await this.refresh();
  }
  /** Also the way out when the code is lost: a device that has the library can then turn sync on again with a new code. */
  async deleteCloudCopy(): Promise<void> {
    await this.turnOff();
    const info = await this.remote.open();
    await this.fileSync.removeAll();
    if (info) await this.remote.reset(info.library);
    await this.options.secrets.set(KEYS, undefined);
    await this.refresh();
  }
  /** Files, records, keys and the account itself. The library on this device stays. */
  async deleteAccount(): Promise<void> {
    await this.deleteCloudCopy();
    await this.remote.deleteAccount();
    await this.options.secrets.set(KEYS, undefined);
    await this.session.signOut();
    await this.refresh();
  }

  /** Call after every write to the library. Waits for a quiet moment, so turning pages does not send each page. */
  changed(): void {
    if (this.started && !(this.current.phase === "waiting" && (this.current.retryAt ?? 0) > this.now())) this.plan(QUIET);
  }
  /** Begins syncing by itself. An extension's service worker should not use this, but call `syncNow` from an alarm. */
  async start(): Promise<void> {
    this.started = true;
    globalThis.addEventListener?.("online", this.online);
    if ((await this.refresh()).phase === "idle") this.plan(0);
  }
  async stop(): Promise<void> {
    this.started = false;
    globalThis.removeEventListener?.("online", this.online);
    await this.halt();
  }
  private online = () => this.plan(0);
  private async halt() {
    clearTimeout(this.timer);
    await this.running?.catch(() => undefined);
    clearTimeout(this.timer);
  }
  private plan(ms: number) {
    clearTimeout(this.timer);
    if (this.started) this.timer = setTimeout(() => void this.syncNow(), ms);
  }

  /** Never throws: the result is in the status. */
  syncNow(): Promise<Status> {
    return (this.running ??= this.exclusive(() => this.once()).finally(() => (this.running = undefined)));
  }
  private async once(): Promise<Status> {
    clearTimeout(this.timer);
    const before = await this.refresh();
    if (before.phase !== "idle") return before;
    this.show({ phase: "syncing" });
    try {
      const keys = (await this.keys())!;
      const info = await this.remote.open();
      if (!info) {
        // Removed from another device. Do not quietly upload everything again: wait for the reader.
        await this.options.library.commit({ state: { on: false } });
        await this.options.secrets.set(KEYS, undefined);
        await this.refresh();
        return this.show({ phase: "off", problem: "libraryChanged" });
      }
      if (info.keyId !== keys.keyId) {
        await this.options.secrets.set(KEYS, undefined);
        return this.show({ phase: "locked" });
      }
      const report: Report = await this.engine.sync(info, keys);
      const state = await this.options.library.state();
      this.show({ phase: "syncing", pending: report.pending, unread: report.unread, tooLarge: report.tooLarge, lastSyncedAt: state?.lastSyncedAt, filesPending: true });
      await this.fileSync.upload(keys);
      if (!this.cleaned) await this.fileSync.clean(keys);
      this.cleaned = true;
      this.failures = 0;
      // Whatever is left was changed while this ran.
      this.plan(report.pending > report.tooLarge ? QUIET : EVERY);
      return this.show({ phase: "idle", filesPending: false });
    } catch (e) {
      return this.failed(e);
    }
  }
  private failed(e: unknown): Status {
    const { problem, retryAfterMs } = e instanceof RemoteError ? e : new RemoteError(e instanceof SealError ? "damaged" : "failed");
    if (problem === "signedOut") return this.show({ phase: "signedOut", user: undefined, problem });
    const wait = Math.max(retryAfterMs ?? 0, Math.min(LONGEST_WAIT, FIRST_WAIT * 2 ** this.failures++) * (0.75 + Math.random() / 2));
    this.plan(wait);
    return this.show({ phase: "waiting", problem, retryAt: this.now() + wait });
  }

  async download(edition: Edition, progress?: Progress): Promise<void> {
    const keys = await this.keys();
    if (!keys) throw new RemoteError("failed", "locked");
    await this.fileSync.download(keys, edition, progress);
  }
}
