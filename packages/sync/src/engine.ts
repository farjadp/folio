import {
  canonical, editionOf, editRecord, mergeRecords, moveToEdition, openRecord, parseSyncRecord, recordKey, sealRecord, SYNC_TYPES, SYNC_VERSION,
  type Book, type LibraryKeys, type SyncRecord, type SyncType,
} from "@folio/core";
import { RemoteError, type LibraryInfo, type RecordRemote } from "./remote";
import { localKey, type Batch, type Entry, type LibraryStore, type LocalKey, type RowChange, type RowData, type Snapshot, type SyncState } from "./store";

const READER = `${SYNC_VERSION}:${SYNC_TYPES.join()}`;
const MAX_BODY = 1_500_000;
const PUSH_COUNT = 200;
const PUSH_BYTES = 1_000_000;
export const TRASH_DAYS = 30;
export const DAY = 86_400_000;

/** Not for secrecy: only tells whether a row changed. Two 32-bit halves of cyrb53. */
export function fingerprint(data: RowData): string {
  const s = canonical(data);
  let a = 0xdeadbeef;
  let b = 0x41c6ce57;
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i);
    a = Math.imul(a ^ c, 2654435761);
    b = Math.imul(b ^ c, 1597334677);
  }
  a = Math.imul(a ^ (a >>> 16), 2246822507) ^ Math.imul(b ^ (b >>> 13), 3266489909);
  b = Math.imul(b ^ (b >>> 16), 2246822507) ^ Math.imul(a ^ (a >>> 13), 3266489909);
  return `${(b >>> 0).toString(36)}.${(a >>> 0).toString(36)}.${s.length}`;
}

const iso = (time: string | undefined, otherwise: string) => {
  const t = time ? Date.parse(time) : NaN;
  return Number.isNaN(t) ? otherwise : new Date(t).toISOString();
};
const editTime = (data: RowData, now: string) => {
  const d = data as { updatedAt?: string; createdAt?: string };
  return iso(d.updatedAt ?? d.createdAt, now);
};

/** The library as sync sees it, plus the changes not yet written. */
class Work {
  readonly rows = new Map<LocalKey, RowData>();
  readonly entries: Map<LocalKey, Entry>;
  readonly deletions: Set<LocalKey>;
  state: SyncState;
  private original = new Map<LocalKey, RowData>();
  private changedRows = new Set<LocalKey>();
  private changedEntries = new Set<LocalKey>();
  private patch: Partial<SyncState> = {};
  private cleared: LocalKey[] = [];
  private byEdition = new Map<string, Set<LocalKey>>();
  private live = new Map<string, number>();

  constructor(s: Snapshot & { state: SyncState }) {
    this.state = { ...s.state };
    this.entries = s.entries;
    this.deletions = new Set(s.deletions);
    for (const r of s.rows) {
      const k = localKey(r.type, r.id);
      this.rows.set(k, r.data);
      this.original.set(k, r.data);
      if (r.type === "book") this.countLive(r.data as Book, 1);
    }
    for (const [k, e] of this.entries) this.index(k, e);
  }
  private index(k: LocalKey, e: Entry) {
    let set = this.byEdition.get(e.edition);
    if (!set) this.byEdition.set(e.edition, (set = new Set()));
    set.add(k);
  }
  private countLive(b: Book, by: number) {
    this.live.set(b.edition.id, (this.live.get(b.edition.id) ?? 0) + by);
  }
  isLive = (edition: string) => (this.live.get(edition) ?? 0) > 0;
  ofEdition = (edition: string) => [...(this.byEdition.get(edition) ?? [])];

  setState(patch: Partial<SyncState>) {
    Object.assign(this.state, patch);
    Object.assign(this.patch, patch);
  }
  setEntry(k: LocalKey, e: Entry | null) {
    const old = this.entries.get(k);
    if (old) this.byEdition.get(old.edition)?.delete(k);
    if (e) {
      this.entries.set(k, e);
      this.index(k, e);
    } else this.entries.delete(k);
    this.changedEntries.add(k);
  }
  setRow(k: LocalKey, data: RowData | null) {
    const old = this.rows.get(k);
    if (old && k.startsWith("book/")) this.countLive(old as Book, -1);
    if (data) {
      this.rows.set(k, data);
      if (k.startsWith("book/")) this.countLive(data as Book, 1);
    } else this.rows.delete(k);
    this.changedRows.add(k);
  }
  clearDeletions() {
    this.cleared.push(...this.deletions);
    this.deletions.clear();
  }

  /** False: the reader changed one of these rows meanwhile. Load again and repeat. */
  async commit(store: LibraryStore): Promise<boolean> {
    const rows: RowChange[] = [];
    for (const k of this.changedRows) {
      const was = this.original.get(k);
      const data = this.rows.get(k) ?? null;
      if (was === undefined && data === null) continue;
      if (was && data && canonical(was) === canonical(data)) continue;
      const slash = k.indexOf("/");
      rows.push({ type: k.slice(0, slash) as SyncType, id: k.slice(slash + 1), data, ...(was && { was }) });
    }
    const batch: Batch = {
      entries: [...this.changedEntries].map((k) => [k, this.entries.get(k) ?? null]),
      rows, state: this.patch, clearDeletions: this.cleared,
    };
    if (!rows.length && !batch.entries!.length && !this.cleared.length && !Object.keys(this.patch).length) return true;
    if (!(await store.commit(batch))) return false;
    for (const r of rows) {
      const k = localKey(r.type, r.id);
      if (r.data) this.original.set(k, r.data);
      else this.original.delete(k);
    }
    this.changedRows.clear();
    this.changedEntries.clear();
    this.patch = {};
    this.cleared = [];
    return true;
  }
}

export interface Report {
  pulled: number;
  pushed: number;
  /** Conflict copies made on this device in this run. */
  copies: number;
  /** Still to send. */
  pending: number;
  /** On the server, but this version of the app cannot read them. */
  unread: number;
  /** Rows above the size limit. They stay on this device. */
  tooLarge: number;
}

/** Brings the library on this device and the sealed records on the server to the same state. One run at a time. */
export class SyncEngine {
  constructor(
    private store: LibraryStore,
    private remote: RecordRemote,
    private now: () => number = Date.now,
  ) {}
  private time = () => new Date(this.now()).toISOString();

  async sync(info: LibraryInfo, keys: LibraryKeys): Promise<Report> {
    const report: Report = { pulled: 0, pushed: 0, copies: 0, pending: 0, unread: 0, tooLarge: 0 };
    // Each round starts from what is on disk. More than one is needed when the reader or another device was faster.
    for (let round = 0; round < 10; round++) {
      const snapshot = await this.store.load();
      if (!snapshot.state) throw new RemoteError("failed", "sync is off");
      const work = new Work({ ...snapshot, state: snapshot.state });
      const done = (await this.prepare(work, info, keys, round === 0)) && (await this.pull(work, info, keys, report)) && (await this.push(work, info, keys, report));
      report.pending = [...work.entries.values()].filter((e) => e.dirty).length;
      report.unread = Object.keys(work.state.unread).length;
      if (!done) continue;
      work.setState({ lastSyncedAt: this.time() });
      await work.commit(this.store);
      break;
    }
    return report;
  }

  /** Notes what changed on this device since the last run, also while signed out. */
  private async prepare(work: Work, info: LibraryInfo, keys: LibraryKeys, firstRound: boolean): Promise<boolean> {
    const { state } = work;
    // Later rounds have moved past `info` themselves.
    if (firstRound && (state.library !== info.library || info.version < state.cursor)) {
      // The cloud library was replaced or went back in time. What is here is complete, so offer all of it again.
      for (const [k, e] of work.entries) {
        const { base: _, ...rest } = e;
        work.setEntry(k, { ...rest, name: await recordKey(keys, e.type, e.id), version: 0, dirty: true, sent: true });
      }
      work.setState({ library: info.library, cursor: 0, unread: {}, reader: READER });
    }
    if (state.reader !== READER) {
      // An updated app may read what the old one could not.
      const first = Math.min(...Object.values(state.unread));
      work.setState({ reader: READER, unread: {}, ...(Number.isFinite(first) && { cursor: Math.min(state.cursor, first - 1) }) });
    }

    for (const [k, data] of work.rows) {
      const e = work.entries.get(k);
      const print = fingerprint(data);
      if (e && !e.deleted && e.print === print) continue;
      const slash = k.indexOf("/");
      const type = k.slice(0, slash) as SyncType;
      const id = k.slice(slash + 1);
      const at = editTime(data, this.time());
      // Edits nobody has seen yet are one revision, so a long offline session does not outrank a short one.
      if (e && !e.deleted && e.dirty && !e.sent) {
        work.setEntry(k, { ...e, print, at, edition: editionOf(type, data) });
        continue;
      }
      const r = editRecord(e && this.record(e, undefined), type, id, data, { device: state.device, at });
      work.setEntry(k, {
        ...this.entry(r, e?.name ?? (await recordKey(keys, type, id)), editionOf(type, data)),
        version: e?.version ?? 0, dirty: true, sent: false, print, ...(e?.base && { base: e.base }),
      });
    }
    for (const [k, e] of [...work.entries]) {
      if (e.deleted || e.data || work.rows.has(k)) continue;
      if (work.deletions.has(k) || this.bookDeleted(work, e.edition)) this.remove(work, k, e);
      else {
        // Gone without the reader's wish. Forget it here, so that it comes back from the server.
        work.setEntry(k, null);
        work.setState({ cursor: 0 });
      }
    }
    work.clearDeletions();
    return work.commit(this.store);
  }
  private bookDeleted(work: Work, edition: string): boolean {
    return !work.isLive(edition) && work.ofEdition(edition).some((k) => k.startsWith("book/") && work.deletions.has(k));
  }
  private remove(work: Work, k: LocalKey, e: Entry) {
    if (e.version === 0 && !e.sent) return work.setEntry(k, null); // Nobody else ever saw it.
    const before = this.record(e, e.type === "book" ? e.base : undefined);
    const r = editRecord(before, e.type, e.id, null, { device: work.state.device, at: this.time() });
    work.setEntry(k, {
      ...this.entry(r, e.name, e.edition), version: e.version, dirty: true, sent: false, print: "",
      ...(r.data && { data: r.data }), ...(e.base && { base: e.base }),
    });
  }

  private record(e: Entry, data: RowData | undefined): SyncRecord {
    const { type, id, clock, rev, at, by } = e;
    return { v: SYNC_VERSION, type, id, clock, rev, at, by, ...(e.deleted && { deleted: true as const }), data: data ?? e.data ?? null };
  }
  private entry(r: SyncRecord, name: string, edition: string) {
    const { type, id, clock, rev, at, by } = r;
    return { type, id, name, edition, clock, rev, at, by, ...(r.deleted && { deleted: true as const }) };
  }

  private async pull(work: Work, info: LibraryInfo, keys: LibraryKeys, report: Report): Promise<boolean> {
    for (;;) {
      const page = await this.remote.pull(info.library, work.state.cursor);
      const opened = await Promise.all(
        page.items.map(async (item) => {
          try {
            const r = parseSyncRecord(await openRecord(keys, item.key, item.body));
            if ((await recordKey(keys, r.type, r.id)) !== item.key) throw new Error("wrong name");
            return { item, r };
          } catch {
            return { item };
          }
        }),
      );
      const unread = { ...work.state.unread };
      for (const { item, r } of opened) {
        if (r) {
          delete unread[item.key];
          if (await this.receive(work, keys, r, item.key, item.version, report)) report.pulled++;
        } else unread[item.key] = item.version;
      }
      const last = page.items.at(-1)?.version;
      if (last !== undefined) work.setState({ cursor: last, unread });
      if (!page.more) this.reviveBooks(work);
      if (!(await work.commit(this.store))) return false;
      if (!page.more) return true;
    }
  }

  private async receive(work: Work, keys: LibraryKeys, r: SyncRecord, name: string, version: number, report: Report): Promise<boolean> {
    const k = localKey(r.type, r.id);
    const e = work.entries.get(k);
    if (e && e.version >= version) return false;
    const base = r.type === "book" && !r.deleted ? { base: r.data as Book } : {};
    if (!e) {
      const twin = r.type === "book" && !r.deleted ? this.twin(work, r.data as Book) : undefined;
      const moved = twin && this.takeApart(work, twin);
      this.place(work, k, r, { name, version, dirty: false, sent: true, ...base });
      for (const m of moved ?? []) {
        const data = moveToEdition(m.data as never, (r.data as Book).edition.id) as RowData;
        const id = m.type === "position" ? (r.data as Book).edition.id : m.id;
        const mk = localKey(m.type, id);
        const mine = editRecord(undefined, m.type as SyncType, id, data, { device: work.state.device, at: m.at });
        const known = work.entries.get(mk);
        const merged = known ? mergeRecords(this.record(known, work.rows.get(mk)), mine).record : mine;
        this.place(work, mk, merged, { name: await recordKey(keys, m.type, id), version: known?.version ?? 0, dirty: true, sent: !!known });
      }
      return true;
    }
    const local = this.record(e, work.rows.get(k));
    const { record, copies } = mergeRecords(local, r, e.base);
    const clean = canonical(record) === canonical(r);
    this.place(work, k, record, { name, version, dirty: !clean, sent: record === local ? e.sent : true, ...base });
    for (const c of copies) {
      const ck = localKey(c.type, c.id);
      if (work.entries.has(ck)) continue;
      this.place(work, ck, c, { name: await recordKey(keys, c.type, c.id), version: 0, dirty: true, sent: true });
      report.copies++;
    }
    return true;
  }

  /** The same file, imported here on its own and never uploaded. */
  private twin(work: Work, book: Book): Book | undefined {
    for (const [k, data] of work.rows) {
      const mine = data as Book;
      if (!k.startsWith("book/") || mine.edition.sha256 !== book.edition.sha256 || mine.edition.id === book.edition.id) continue;
      const e = work.entries.get(k);
      if (e && e.version === 0 && !e.sent) return mine;
    }
    return undefined;
  }
  /** Removes the local copy of a book and returns its rows, to put them into the other copy. */
  private takeApart(work: Work, book: Book) {
    const rows: { type: Exclude<SyncType, "book">; id: string; at: string; data: RowData }[] = [];
    for (const k of work.ofEdition(book.edition.id)) {
      const e = work.entries.get(k)!;
      const data = work.rows.get(k);
      if (data && e.type !== "book") rows.push({ type: e.type, id: e.id, at: e.at, data });
      work.setRow(k, null);
      work.setEntry(k, null);
    }
    return rows;
  }

  /** Writes a record where it belongs: the library, or aside until its book is here. */
  private place(work: Work, k: LocalKey, r: SyncRecord, meta: Pick<Entry, "name" | "version" | "dirty" | "sent" | "base">) {
    const edition = r.data ? editionOf(r.type, r.data) : (work.entries.get(k)?.edition ?? "");
    const entry: Entry = { ...this.entry(r, meta.name, edition), ...meta, print: "" };
    const show = !r.deleted && (r.type === "book" || work.isLive(edition));
    if (show) entry.print = fingerprint(r.data!);
    else if (r.data) entry.data = r.data;
    // The server no longer has the details, but this device still does, in case a note here needs its book back.
    else if (r.type === "book" && work.rows.has(k)) entry.data = work.rows.get(k)!;
    work.setRow(k, show ? r.data : null);
    work.setEntry(k, entry);
    if (r.type !== "book") return;
    for (const child of work.ofEdition(edition)) {
      const c = work.entries.get(child)!;
      const row = work.rows.get(child);
      if (c.type === "book" || c.deleted) continue;
      if (show && c.data) {
        const { data, ...rest } = c;
        work.setRow(child, data);
        work.setEntry(child, { ...rest, print: fingerprint(data) });
      } else if (!work.isLive(edition) && row) {
        work.setRow(child, null);
        work.setEntry(child, { ...c, data: row, print: "" });
      }
    }
  }

  /** Someone deleted the book without knowing of this note. The note must stay reachable, so the book returns. */
  private reviveBooks(work: Work) {
    for (const [k, e] of [...work.entries]) {
      if (e.type !== "book" || !e.deleted || !e.data || work.isLive(e.edition)) continue;
      const unseen = work.ofEdition(e.edition).some((c) => {
        const child = work.entries.get(c)!;
        return child.type !== "book" && child.type !== "position" && !child.deleted && child.data;
      });
      if (!unseen) continue;
      const r = editRecord(this.record(e, undefined), "book", e.id, e.data as Book, { device: work.state.device, at: this.time() });
      this.place(work, k, r, { name: e.name, version: e.version, dirty: true, sent: false, ...(e.base && { base: e.base }) });
    }
  }

  private async push(work: Work, info: LibraryInfo, keys: LibraryKeys, report: Report): Promise<boolean> {
    // After the trash time, a deleted book loses its details too.
    for (const [k, e] of [...work.entries]) {
      if (e.type !== "book" || !e.deleted || !e.data || this.now() - Date.parse(e.at) < TRASH_DAYS * DAY) continue;
      const r = editRecord(this.record(e, undefined), "book", e.id, null, { device: work.state.device, at: this.time() });
      work.setEntry(k, { ...this.entry(r, e.name, e.edition), version: e.version, dirty: true, sent: false, print: "" });
    }
    // A book goes before its notes. When deleting, the notes go first: a missing book with living notes means a conflict.
    const rank = (e: Entry) => (e.deleted ? (e.type === "book" ? 3 : 2) : e.type === "book" ? 0 : 1);
    const queue = [...work.entries].filter(([, e]) => e.dirty && !(e.name in work.state.unread)).sort(([, a], [, b]) => rank(a) - rank(b));
    report.tooLarge = 0;
    let settled = true;
    for (let i = 0; i < queue.length; ) {
      const part: { k: LocalKey; data: RowData | null; name: string; base: number; body: string }[] = [];
      for (let size = 0; i < queue.length && part.length < PUSH_COUNT && size < PUSH_BYTES; i++) {
        const [k, e] = queue[i]!;
        const r = this.record(e, work.rows.get(k));
        const body = await sealRecord(keys, e.name, JSON.stringify(r));
        if (body.length > MAX_BODY) {
          report.tooLarge++;
          continue;
        }
        size += body.length;
        part.push({ k, data: r.data, name: e.name, base: e.version, body });
        // Written down before it leaves: after a lost answer, the next edit must not reuse this revision.
        if (!e.sent) work.setEntry(k, { ...e, sent: true });
      }
      if (!part.length) continue;
      if (!(await work.commit(this.store))) return false;
      const results = new Map((await this.remote.push(info.library, part.map(({ name, base, body }) => ({ key: name, base, body })))).map((r) => [r.key, r]));
      let next = work.state.cursor;
      for (const { k, data, name } of part) {
        const e = work.entries.get(k)!;
        const result = results.get(name);
        if (result?.ok) {
          report.pushed++;
          if (result.version === next + 1) next++;
          work.setEntry(k, { ...e, version: result.version, dirty: false, ...(e.type === "book" && !e.deleted && { base: data as Book }) });
        } else {
          settled = false;
          if (result?.version === 0) work.setEntry(k, { ...e, version: 0 });
        }
      }
      // When nobody else wrote in between, there is no need to download our own changes.
      if (next > work.state.cursor) work.setState({ cursor: next });
      if (!(await work.commit(this.store))) return false;
    }
    return settled;
  }
}
