import {
  fileKey, fromHex, joinProof, libraryKeys, newRecoveryCode, newSenderKey, NewerSealError, newToken, openRecord, parseArrival, readConnection, SealError, sealSmall,
  serverAddress, setupValue, toHex, tokenHash, unwrapLibraryKey, wrapLibraryKey, writeConnection, type Arrival, type Book, type Edition, type LibraryKeys,
} from "@folio/core";
import { SyncEngine, waitingRows, type Report } from "./engine";
import { FileSync, openFile, type Progress } from "./files";
import { remote, RemoteError, type Fetch, type Problem, type Remote } from "./remote";
import type { FileStore, LibraryStore, SecretStore } from "./store";

export type Phase =
  /** No server. The library works as always. */
  | "notConnected"
  /** Connected, nothing is sent. */
  | "off"
  /** This library was in sync with another server. Ask the reader before `connect(code, { takeOver: true })`. */
  | "otherServer"
  | "idle"
  | "syncing"
  /** Will try again at `retryAt`. */
  | "waiting";

export interface Status {
  phase: Phase;
  /** Address of the server. */
  server?: string;
  problem?: Problem;
  pending: number;
  unread: number;
  tooLarge: number;
  /** Files are still to be sent. With the problem "filesFull" or "noFiles" they wait, and notes go on. */
  filesPending: boolean;
  /** Books from the extension that could not be added yet. */
  arrivalsWaiting: number;
  lastSyncedAt?: string;
  retryAt?: number;
}
export interface Device {
  id: string;
  /** Undefined when it has not said one yet. */
  name?: string;
  /** "add": a browser extension that can only add books. */
  role: "full" | "add";
  created: number;
  /** About an hour exact. */
  seen: number;
  me: boolean;
}

export interface FolioSyncOptions {
  library: LibraryStore;
  files: FileStore;
  secrets: SecretStore;
  /** For the list of devices: "iPad", "Safari on this Mac". Sealed before it is sent. */
  deviceName: string;
  /**
   * Adds a book that the extension sent. Use the app's own import with all its checks, because this file is as untrusted
   * as any other. "refused" throws it away; an exception tries again later. It is not called for a file already here.
   */
  receive?: (file: Blob, arrival: Arrival) => Promise<"added" | "refused">;
  fetch?: Fetch;
  now?: () => number;
  /** Runs one sync at a time across tabs. By default the browser's Web Locks. */
  exclusive?: <T>(work: () => Promise<T>) => Promise<T>;
}

/** What this device keeps to reach the server. */
interface Connected {
  url: string;
  code: string;
  /** Set while a code change is on its way, because its answer can be lost. */
  nextCode?: string;
  device: string;
  token: string;
  server?: string;
}
const KEYS = "libraryKeys";
const CONNECTION = "connection";
/** A connection that has not been confirmed. Trying again with the same token does not make a second device. */
const TRYING = "connecting";
const SETUP = "setupCode";
const FIRST_WAIT = 5_000;
const LONGEST_WAIT = 15 * 60_000;
const QUIET = 2_000;
const EVERY = 5 * 60_000;

const webLock = <T>(work: () => Promise<T>): Promise<T> =>
  globalThis.navigator?.locks ? (navigator.locks.request("folio-sync", work) as Promise<T>) : work();

/**
 * Optional sync through the reader's own server. Until `connect`, nothing leaves the device. Losing the connection,
 * disconnecting or erasing the server never removes anything from the library here.
 */
export class FolioSync {
  private now: () => number;
  private exclusive: <T>(work: () => Promise<T>) => Promise<T>;
  private listeners = new Set<(s: Status) => void>();
  private current: Status = { phase: "notConnected", pending: 0, unread: 0, tooLarge: 0, filesPending: false, arrivalsWaiting: 0 };
  private timer?: ReturnType<typeof setTimeout>;
  private failures = 0;
  private running?: Promise<Status>;
  private started = false;
  private cleaned = false;

  constructor(private options: FolioSyncOptions) {
    this.now = options.now ?? Date.now;
    this.exclusive = options.exclusive ?? webLock;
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
  private secret = <T>(name: string) => this.options.secrets.get<T>(name);
  private keys = () => this.secret<LibraryKeys>(KEYS);
  private remote = (c: { url: string; token?: string }): Remote => remote(c.url, c.token, this.options.fetch);
  /** The connection with its keys, for everything that asks the server. */
  private async open() {
    const [c, keys] = [await this.secret<Connected>(CONNECTION), await this.keys()];
    if (!c || !keys) throw new RemoteError("notConnected");
    return { c, keys, remote: this.remote(c) };
  }

  /** Where this device stands. Asks nothing of the network. */
  async refresh(): Promise<Status> {
    const c = await this.secret<Connected>(CONNECTION);
    const state = await this.options.library.state();
    const at = { server: c?.url, unread: Object.keys(state?.unread ?? {}).length, lastSyncedAt: state?.lastSyncedAt };
    if (!c || !(await this.keys())) return this.show({ ...at, phase: (await this.secret<Connected>(TRYING))?.server ? "otherServer" : "notConnected" });
    return this.show({ ...at, phase: state?.on ? "idle" : "off" });
  }

  /** First step of a new server: the value that the reader pastes into Cloudflare. Asking again gives the same one. */
  async prepareServer(): Promise<{ setupValue: string }> {
    const code = (await this.secret<string>(SETUP)) ?? newRecoveryCode();
    await this.options.secrets.set(SETUP, code);
    return { setupValue: await setupValue(code) };
  }

  /**
   * Connects this device. `typed` is a connection code, or only the server's address right after `prepareServer`.
   * Throws a RemoteError: "wrongCode", "notSetUp", "inUse" (see `replace`), "offline"…
   */
  async connect(typed: string, { takeOver = false, replace = false } = {}): Promise<Status> {
    const read = readConnection(typed);
    const url = read?.url ?? serverAddress(typed);
    const code = read ? (read.kind === "library" ? read.code : undefined) : await this.secret<string>(SETUP);
    if (!url || !code) throw new RemoteError("wrongCode");
    await this.halt();

    const { secrets, library } = this.options;
    const old = await this.secret<Connected>(TRYING);
    const c: Connected = old?.url === url && old.code === code ? old : { url, code, device: crypto.randomUUID(), token: newToken() };
    await secrets.set(TRYING, c);
    const fresh = crypto.getRandomValues(new Uint8Array(32));
    const keyId = toHex(crypto.getRandomValues(new Uint8Array(8)));
    const { server, info } = await this.remote({ url }).connect({
      proof: await joinProof(code), device: c.device, tokenHash: await tokenHash(c.token), keyId, wrappedKey: await wrapLibraryKey(fresh, code, keyId), ...(replace && { replace }),
    });
    const state = await library.state();
    const other = !!state && state.server !== server;
    if (other && !takeOver) {
      await secrets.set(TRYING, { ...c, server });
      return this.refresh();
    }
    const keys = await libraryKeys(info.keyId, await unwrapLibraryKey(info.wrappedKey, code, info.keyId));
    // Counting starts again too. Under the old name, a server used before would take new edits for old ones.
    const device = crypto.randomUUID();
    await library.commit({
      startOver: other,
      ...(other && { entries: await waitingRows({ ...(await library.load()), state }, keys, device) }),
      state: state && !other ? { on: true } : { on: true, server, library: info.library, device, cursor: 0, unread: {}, reader: "", lastSyncedAt: undefined },
    });
    // Replaced only now, so that a failure leaves the earlier connection as it was.
    const before = await this.secret<Connected>(CONNECTION);
    await secrets.set(KEYS, keys);
    await secrets.set(CONNECTION, { ...c, server });
    await secrets.set(TRYING, undefined);
    await secrets.set(SETUP, undefined);
    if (before) await this.remote(before).removeDevice("me").catch(() => undefined);
    await this.remote(c).label("me", await sealSmall(keys, c.device, JSON.stringify({ name: this.options.deviceName }))).catch(() => undefined);
    await this.refresh();
    this.plan(0);
    return this.status;
  }

  /** The one code to keep and to enter or scan on the next device. Undefined when another device has changed it. */
  async connectionCode(): Promise<string | undefined> {
    const { c, remote } = await this.open();
    const info = await remote.open();
    if (!info) throw new RemoteError("notConnected");
    for (const code of [c.nextCode, c.code]) {
      if (!code) continue;
      try {
        await unwrapLibraryKey(info.wrappedKey, code, info.keyId);
      } catch {
        continue;
      }
      const { nextCode: _, ...rest } = c;
      if (c.nextCode) await this.options.secrets.set(CONNECTION, { ...rest, code });
      return writeConnection({ kind: "library", url: c.url, code });
    }
    return undefined;
  }
  /** A new code for the same library. The old one no longer connects anything; connected devices stay connected. */
  async changeCode(): Promise<string> {
    const now = await this.connectionCode();
    const read = now && readConnection(now);
    if (!read || read.kind !== "library") throw new RemoteError("wrongCode");
    const { c, remote } = await this.open();
    const info = (await remote.open())!;
    const raw = await unwrapLibraryKey(info.wrappedKey, read.code, info.keyId);
    const code = newRecoveryCode();
    await this.options.secrets.set(CONNECTION, { ...c, nextCode: code });
    await remote.changeCode(info.library, await setupValue(code), await wrapLibraryKey(raw, code, info.keyId));
    await this.options.secrets.set(CONNECTION, { ...c, code });
    return writeConnection({ kind: "library", url: c.url, code });
  }

  async devices(): Promise<Device[]> {
    const { keys, remote } = await this.open();
    return Promise.all((await remote.devices()).map(async ({ label, ...d }) => {
      const said = await this.label(keys, d.id, label);
      return { ...d, ...(said && { name: said.name }) };
    }));
  }
  private async label(keys: LibraryKeys, id: string, label: string | null): Promise<{ name: string; key?: string } | undefined> {
    try {
      const said = label && (JSON.parse(await openRecord(keys, id, label)) as { name: string; key?: string });
      return said && typeof said.name === "string" ? said : undefined;
    } catch {
      return undefined;
    }
  }
  /** A lost or stolen device. It stops at its next request; what it has already is still on it. Then `changeCode`. */
  async removeDevice(id: string): Promise<void> {
    await (await this.open()).remote.removeDevice(id);
  }
  /** Returns the code for one browser extension. It can add books and do nothing else. Shown once. */
  async addExtension(name: string): Promise<string> {
    const { c, keys, remote } = await this.open();
    const [device, token, key] = [crypto.randomUUID(), newToken(), newSenderKey()];
    await remote.addSender({ id: device, tokenHash: await tokenHash(token), label: await sealSmall(keys, device, JSON.stringify({ name, key })) });
    return writeConnection({ kind: "add", url: c.url, device, token, key });
  }

  /** Stops sending. The copy on the server and the library here both stay. */
  async turnOff(): Promise<void> {
    await this.halt();
    if (await this.options.library.state()) await this.options.library.commit({ state: { on: false } });
    await this.refresh();
  }
  async turnOn(): Promise<void> {
    await this.open();
    await this.options.library.commit({ state: { on: true } });
    await this.refresh();
    this.plan(0);
  }
  /** Forgets the server on this device. Also works without a connection; then the device stays in the list until removed there. */
  async disconnect(): Promise<void> {
    await this.turnOff();
    for (const name of [CONNECTION, TRYING]) {
      const c = await this.secret<Connected>(name);
      if (c) await this.remote(c).removeDevice("me").catch(() => undefined);
    }
    await this.forget();
  }
  private async forget() {
    for (const name of [CONNECTION, TRYING, KEYS]) await this.options.secrets.set(name, undefined);
    await this.refresh();
  }
  /** Deletes every note, file and device on the server. The libraries on the devices stay. The code can connect again later. */
  async eraseServer(): Promise<void> {
    const { remote } = await this.open();
    await this.turnOff();
    while (!(await remote.erase()));
    await this.forget();
  }

  /** Call after every write to the library. Waits for a quiet moment, so turning pages does not send each page. */
  changed(): void {
    if (this.started && !(this.current.phase === "waiting" && (this.current.retryAt ?? 0) > this.now())) this.plan(QUIET);
  }
  /** Begins syncing by itself. */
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
      const { library, files } = this.options;
      const { keys, remote } = await this.open();
      const info = await remote.open();
      if (!info || info.keyId !== keys.keyId) throw new RemoteError("notConnected");
      const engine = new SyncEngine(library, remote, this.now);
      let report: Report = await engine.sync(info, keys);
      const fileSync = new FileSync(library, files, remote.files, this.now);
      let filesProblem: Problem | undefined = info.files ? undefined : "noFiles";
      let arrivalsWaiting = 0;
      if (info.files) {
        const arrived = await this.takeArrivals(keys, remote);
        arrivalsWaiting = arrived.waiting;
        if (arrived.added) report = await engine.sync((await remote.open()) ?? info, keys);
      }
      const { lastSyncedAt } = (await library.state())!;
      this.show({ phase: "syncing", pending: report.pending, unread: report.unread, tooLarge: report.tooLarge, lastSyncedAt, arrivalsWaiting, filesPending: true });
      let missing = 0;
      if (info.files) {
        // Cleaning goes first: it makes room, and it notices what has to be sent again.
        if (!this.cleaned) await fileSync.clean(keys);
        this.cleaned = true;
        try {
          await fileSync.upload(keys);
        } catch (e) {
          // Notes matter more: they go on while files wait for room.
          if (!(e instanceof RemoteError) || e.problem !== "filesFull") throw e;
          filesProblem = e.problem;
        }
        missing = await fileSync.fetchPictures(keys);
      }
      this.failures = 0;
      // Whatever is left was changed while this ran.
      this.plan(report.pending > report.tooLarge ? QUIET : EVERY);
      return this.show({ phase: "idle", filesPending: !!filesProblem || missing > 0, problem: filesProblem });
    } catch (e) {
      return this.failed(e);
    }
  }
  private async failed(e: unknown): Promise<Status> {
    const { problem, retryAfterMs } = e instanceof RemoteError ? e : new RemoteError(e instanceof SealError ? "damaged" : "failed");
    if (problem === "notConnected") {
      // Removed from another device, or the server was erased. Do not quietly upload everything again: wait for the reader.
      await this.options.library.commit({ state: { on: false } });
      await this.forget();
      return this.show({ problem });
    }
    const wait = Math.max(retryAfterMs ?? 0, Math.min(LONGEST_WAIT, FIRST_WAIT * 2 ** this.failures++) * (0.75 + Math.random() / 2));
    this.plan(wait);
    return this.show({ phase: "waiting", problem, retryAt: this.now() + wait });
  }

  /** Books from the extension. Each is removed from the server only after the library has it. */
  private async takeArrivals(keys: LibraryKeys, remote: Remote): Promise<{ added: number; waiting: number }> {
    const { receive, library } = this.options;
    if (!receive) return { added: 0, waiting: 0 };
    let added = 0;
    let waiting = 0;
    for (const { sender, key, body, label } of await remote.arrivals()) {
      const said = await this.label(keys, sender, label);
      const done = () => remote.takeArrival(sender, key);
      if (!said?.key) {
        waiting++;
        continue;
      }
      try {
        const with_ = await libraryKeys(senderKeyId(sender), fromHex(said.key));
        const arrival = parseArrival(await openRecord(with_, key, body));
        if (!arrival) {
          waiting++; // From a newer extension, perhaps.
          continue;
        }
        if ((await fileKey(with_, arrival.sha256)) !== key) throw new RemoteError("damaged");
        const { rows } = await library.load();
        if (!rows.some((r) => r.type === "book" && (r.data as Book).edition.sha256 === arrival.sha256)) {
          const file = await openFile(with_, key, arrival, (part) => remote.arrivalPart(sender, key, part));
          if ((await receive(file, arrival)) === "added") added++;
        }
        await done();
      } catch (e) {
        // What does not fit together never will. Anything else may work next time.
        if (e instanceof NewerSealError) waiting++;
        else if (e instanceof SealError || (e instanceof RemoteError && e.problem === "damaged")) await done();
        else if (e instanceof RemoteError && e.problem !== "notUploaded") throw e;
        else waiting++;
      }
    }
    return { added, waiting };
  }

  async download(edition: Edition, progress?: Progress): Promise<void> {
    const { keys, remote } = await this.open();
    await new FileSync(this.options.library, this.options.files, remote.files, this.now).download(keys, edition, progress);
  }
}
/** The extension's key is a small library key of its own. This is its name in the seal. */
export const senderKeyId = (device: string) => device.replaceAll("-", "").slice(0, 16);
