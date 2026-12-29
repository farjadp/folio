import {
  bookFormat, cleanSource, fileKey, FILE_PART, fromHex, libraryKeys, partCount, readConnection, sealPart, sealRecord, type Arrival, type Connection,
} from "@folio/core";
import { senderKeyId } from "./client";
import { hashFile, type Progress } from "./files";
import { remote, RemoteError, type Fetch, type Problem } from "./remote";
import type { SecretStore } from "./store";

interface Waiting {
  arrival: Arrival;
  file: Blob;
}
export interface SenderStatus {
  connected: boolean;
  /** Books kept here until the server can be reached. */
  waiting: number;
  /** "offline", "dayLimit", "filesFull"…: try again later. "notConnected": the owner removed this extension. */
  problem?: Problem;
  retryAfterMs?: number;
}
export type Added = "sent" | "waiting" | "notABook";

/**
 * The browser extension's side. It can add a book to the library and nothing else: its token opens no other door on the
 * server, and its key opens only what it sealed itself. Every step can be repeated, because the browser may stop an
 * extension at any moment. Call `sendWaiting` from an alarm and when the browser starts.
 */
export class Sender {
  private running?: Promise<SenderStatus>;
  /** `store` must hold Blobs: IndexedDB, not chrome.storage. */
  constructor(private options: { store: SecretStore; fetch?: Fetch; now?: () => number; progress?: Progress }) {}

  private connection = () => this.options.store.get<Extract<Connection, { kind: "add" }>>("sender");
  private queue = async () => (await this.options.store.get<Waiting[]>("waiting")) ?? [];
  /** False when it is not a code for an extension. The whole library's code is refused too: an extension must not hold it. */
  async connect(typed: string): Promise<boolean> {
    const c = readConnection(typed);
    if (c?.kind !== "add") return false;
    await this.options.store.set("sender", c);
    return true;
  }
  async disconnect(): Promise<void> {
    const c = await this.connection();
    if (c) await remote(c.url, c.token, this.options.fetch).removeDevice("me").catch(() => undefined);
    await this.options.store.set("sender", undefined);
  }
  async status(): Promise<SenderStatus> {
    return { connected: !!(await this.connection()), waiting: (await this.queue()).length };
  }

  /** The reader clicked. The book is safe here before anything is sent, so it also works offline. */
  async add(file: Blob, about: { title: string; fileName: string; source?: string }): Promise<{ added: Added; status: SenderStatus }> {
    const format = bookFormat(new Uint8Array(await file.slice(0, 1024).arrayBuffer()));
    if (!format) return { added: "notABook", status: await this.status() };
    const source = about.source && cleanSource(about.source);
    const arrival: Arrival = {
      v: 1, title: about.title.slice(0, 1000), fileName: about.fileName.slice(0, 1000), format, sha256: await hashFile(file), sizeBytes: file.size,
      ...(source && source.length <= 4000 && { source }), at: new Date(this.options.now?.() ?? Date.now()).toISOString(),
    };
    await this.change((q) => (q.some((w) => w.arrival.sha256 === arrival.sha256) ? q : [...q, { arrival, file }]));
    await this.running;
    const status = await this.sendWaiting();
    return { added: (await this.queue()).some((w) => w.arrival.sha256 === arrival.sha256) ? "waiting" : "sent", status };
  }
  private changes: Promise<unknown> = Promise.resolve();
  private change(how: (q: Waiting[]) => Waiting[]): Promise<void> {
    const next = this.changes.then(async () => this.options.store.set("waiting", how(await this.queue())));
    this.changes = next.catch(() => undefined);
    return next;
  }

  /** Never throws. */
  sendWaiting(): Promise<SenderStatus> {
    return (this.running ??= this.send().finally(() => (this.running = undefined)));
  }
  private async send(): Promise<SenderStatus> {
    const c = await this.connection();
    if (!c) return this.status();
    const { sender } = remote(c.url, c.token, this.options.fetch);
    const keys = await libraryKeys(senderKeyId(c.device), fromHex(c.key));
    try {
      for (const { arrival, file } of await this.queue()) {
        const key = await fileKey(keys, arrival.sha256);
        const there = await sender.state(key);
        if (!there.waiting) {
          const parts = partCount(file.size);
          for (let i = 0; i < parts; i++) {
            if (!there.parts.includes(String(i))) {
              await sender.put(key, i, await sealPart(keys, key, i, parts, new Uint8Array(await file.slice(i * FILE_PART, (i + 1) * FILE_PART).arrayBuffer())));
            }
            this.options.progress?.({ sha256: arrival.sha256, part: i + 1, parts });
          }
          await sender.finish(key, await sealRecord(keys, key, JSON.stringify(arrival)), parts);
        }
        await this.change((q) => q.filter((w) => w.arrival.sha256 !== arrival.sha256));
      }
      return this.status();
    } catch (e) {
      const { problem, retryAfterMs } = e instanceof RemoteError ? e : new RemoteError("failed");
      // The books stay, for a new code or for the web reader on this computer.
      if (problem === "notConnected") await this.options.store.set("sender", undefined);
      return { ...(await this.status()), problem, ...(retryAfterMs && { retryAfterMs }) };
    }
  }
  /** For readers without a server: the books that wait, to hand to the web reader with `offerBook`. */
  waiting = this.queue;
  taken = (sha256: string) => this.change((q) => q.filter((w) => w.arrival.sha256 !== sha256));
}
