import { cleanSource, partCount } from "@folio/core";
import { hashFile, remote, RemoteError, Sender, type Fetch, type Problem, type SecretStore, type SenderStatus } from "@folio/sync";
import { describe } from "./book";
import { GetError, type Got, type Report, type Trouble } from "./get";

/** What the reader sees. Kept in memory only (chrome.storage.session), so names of books do not stay on disk here. */
export type Step =
  | { is: "fetching"; got: number; total?: number }
  | { is: "sending"; part: number; parts: number }
  | { is: "sent" }
  /** Sent earlier from this browser. The extension cannot look into the library, so it knows no more than this. */
  | { is: "already" }
  /** Safe in the extension, not on the server yet. */
  | { is: "waiting"; why: Problem }
  /** The same, but no server is connected. */
  | { is: "notConnected"; removed?: true }
  | { is: Trouble }
  /** The browser stopped the extension in the middle of the download. */
  | { is: "stopped" };
export interface Job {
  id: string;
  title: string;
  host?: string;
  size?: number;
  sha256?: string;
  step: Step;
}
export const working = (j: Job) => j.step.is === "fetching" || j.step.is === "sending";

export interface Waiting {
  sha256: string;
  title: string;
  fileName: string;
  size: number;
}
export type Connected = "connected" | "noFiles" | "notACode" | "libraryCode" | "removed" | "unreachable" | "busy";

interface Options {
  store: SecretStore;
  /** Called for every change. */
  show: (job: Job) => void;
  /** Books are waiting: call `flush` again after this time. Undefined: nothing waits. */
  later: (ms: number | undefined, waiting: number) => void;
  fetch?: Fetch;
  now?: () => number;
}
/** Newest last. Only so many are remembered. */
const REMEMBER = 2000;
const SOON = 5 * 60_000;
/** Asks for a book that cannot exist, only to hear whether the server still knows this extension. */
const NOBODY = "0".repeat(64);

export class Jobs {
  private sender: Sender;
  private jobs = new Map<string, Job>();
  private held = new Map<string, { got: Got; about: { title: string; fileName: string } }>();
  constructor(private options: Options) {
    this.sender = new Sender({
      store: options.store,
      ...(options.fetch && { fetch: options.fetch }),
      ...(options.now && { now: options.now }),
      progress: ({ sha256, part, parts }) => {
        for (const j of this.jobs.values()) if (j.sha256 === sha256) this.set(j, { step: { is: "sending", part, parts } });
      },
    });
  }
  private set(job: Job, change: Partial<Job>) {
    Object.assign(job, change);
    this.options.show({ ...job });
  }
  private sent = async () => (await this.options.store.get<string[]>("sent")) ?? [];

  /** Never throws. */
  async run(id: string, from: { url: string; title?: string }, get: (report: Report) => Promise<Got>): Promise<Step> {
    let host: string | undefined;
    try {
      host = new URL(from.url.replace(/^blob:/, "")).hostname || undefined;
    } catch {
      // Shown without one.
    }
    const job: Job = { id, title: "", ...(host && { host }), step: { is: "fetching", got: 0 } };
    this.jobs.set(id, job);
    this.held.delete(id);
    this.set(job, {});
    try {
      const got = await get((done, total) => this.set(job, { step: { is: "fetching", got: done, ...(total && { total }) } }));
      const about = describe({ ...from, header: got.header, url: got.url }, got.format);
      this.held.set(id, { got, about });
      this.set(job, { title: about.title, size: got.file.size, sha256: await hashFile(got.file) });
      if ((await this.sent()).includes(job.sha256!)) this.set(job, { step: { is: "already" } });
      else await this.send(id);
    } catch (e) {
      this.set(job, { step: { is: e instanceof GetError ? e.trouble : "stopped" } });
    }
    return job.step;
  }
  /** Also for "send again". False when the file is not at hand any more. */
  async send(id: string): Promise<boolean> {
    const [job, held] = [this.jobs.get(id), this.held.get(id)];
    if (!job || !held) return false;
    this.set(job, { step: { is: "sending", part: 0, parts: partCount(held.got.file.size) } });
    const source = cleanSource(held.got.url);
    const before = await this.waiting();
    // Set first: if the browser stops the extension in the middle, the alarm is what goes on.
    this.options.later(SOON, before.length);
    const { status } = await this.sender.add(held.got.file, { ...held.about, ...(source && { source }) });
    await this.settle([...before.map((w) => w.sha256), job.sha256!], status);
    this.held.delete(id);
    return true;
  }
  /** The tab is closed. A file that waits stays; only the copy for "send again" goes. */
  forget(id: string): void {
    this.jobs.delete(id);
    this.held.delete(id);
  }
  /** Tries everything that waits. Call when the browser starts, from the alarm, and after connecting. */
  async flush(): Promise<void> {
    const before = await this.waiting();
    if (before.length) await this.settle(before.map((w) => w.sha256), await this.sender.sendWaiting());
  }
  private async settle(tried: string[], status: SenderStatus) {
    const still = new Set((await this.waiting()).map((w) => w.sha256));
    const gone = tried.filter((s) => !still.has(s));
    // The server forgot this extension, and with it every book that no device had fetched.
    if (status.problem === "notConnected") await this.options.store.set("sent", undefined);
    else if (gone.length) await this.options.store.set("sent", [...(await this.sent()).filter((s) => !gone.includes(s)), ...gone].slice(-REMEMBER));
    for (const j of this.jobs.values()) {
      if (!j.sha256 || !tried.includes(j.sha256)) continue;
      if (!still.has(j.sha256)) this.set(j, { step: { is: "sent" } });
      else if (!status.connected) this.set(j, { step: { is: "notConnected", ...(status.problem === "notConnected" && { removed: true }) } });
      else this.set(j, { step: { is: "waiting", why: status.problem ?? "busy" } });
    }
    this.plan(status, still.size);
  }
  private plan(status: SenderStatus, waiting: number) {
    this.options.later(waiting && status.connected ? Math.max(60_000, status.retryAfterMs ?? SOON) : undefined, waiting);
  }

  waiting = async (): Promise<Waiting[]> =>
    (await this.sender.waiting()).map(({ arrival: a }) => ({ sha256: a.sha256, title: a.title, fileName: a.fileName, size: a.sizeBytes }));
  /** The reader saved the file by hand or does not want it any more. */
  async drop(sha256: string): Promise<void> {
    await this.sender.taken(sha256);
    this.plan(await this.sender.status(), (await this.waiting()).length);
  }

  /** The address of the server, or undefined. The keys never leave this class. */
  server = async () => (await this.options.store.get<{ url: string }>("sender"))?.url;
  private ask = async (): Promise<Problem | undefined> => {
    const c = await this.options.store.get<{ url: string; token: string }>("sender");
    if (!c) return "notConnected";
    return remote(c.url, c.token, this.options.fetch).sender.state(NOBODY).then(() => undefined, (e) => (e instanceof RemoteError ? e.problem : "failed"));
  };
  async connect(typed: string): Promise<Connected> {
    if (await this.server()) return "connected";
    if (!(await this.sender.connect(typed))) return /#\s*add\./.test(typed) || !/#/.test(typed) ? "notACode" : "libraryCode";
    const problem = await this.ask();
    if (problem && problem !== "noFiles") {
      await this.options.store.set("sender", undefined);
      return problem === "notConnected" ? "removed" : problem === "offline" ? "unreachable" : "busy";
    }
    await this.options.store.set("sent", undefined);
    void this.flush();
    return problem === "noFiles" ? "noFiles" : "connected";
  }
  /** False: gone from this browser, but the server could not be told, so the owner must remove it in Folio too. */
  async disconnect(): Promise<boolean> {
    const c = await this.options.store.get<{ url: string; token: string }>("sender");
    await this.sender.disconnect();
    await this.options.store.set("sent", undefined);
    this.plan(await this.sender.status(), (await this.waiting()).length);
    if (!c) return true;
    return remote(c.url, c.token, this.options.fetch).sender.state(NOBODY).then(() => false, (e) => e instanceof RemoteError && e.problem === "notConnected");
  }
}
