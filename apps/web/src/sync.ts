import { type Arrival, type Book, type Edition } from "@folio/core";
import { acceptBooks, fingerprint, FolioSync, idbFiles, idbLibrary, idbSecrets, RemoteError, type Entry, type Handed, type Problem, type Status } from "@folio/sync";
import { unwrap } from "idb";
import { useEffect, useEffectEvent, useSyncExternalStore } from "react";
import { importBook } from "./books";
import { addBookSource, db, onWrite, writeCount } from "./db";
import { BookError } from "./epub";
import { toast } from "./ui";

/** Address of the owner's server, fixed when this copy was built. Undefined: this copy has no sync. */
export const SERVER = __SYNC_SERVER__ || undefined;

const open = async () => unwrap(await db());
const library = idbLibrary(open);

const arrivals = new Set<() => void>();
const arrived = () => arrivals.forEach((l) => l());
/** Runs when something from another device was written here. Read the rows again then. */
export function useArrivals(refresh: () => void) {
  const latest = useEffectEvent(refresh);
  useEffect(() => {
    const l = () => latest();
    arrivals.add(l);
    return () => void arrivals.delete(l);
  }, []);
}
/** Reads until no write by the reader happened meanwhile, so an older answer never replaces a newer note on the screen. */
export async function readSettled<T>(read: () => Promise<T>): Promise<T> {
  for (;;) {
    const before = writeCount();
    const result = await read();
    if (before === writeCount()) return result;
  }
}

/** For the list of devices. Sealed before it is sent. */
export function deviceName(agent = navigator.userAgent): string {
  const browser = /Edg\//.test(agent) ? "Edge" : /Firefox\//.test(agent) ? "Firefox" : /Chrome\//.test(agent) ? "Chrome" : /Safari\//.test(agent) ? "Safari" : "Browser";
  const system = /iPhone/.test(agent) ? "iPhone" : /iPad/.test(agent) ? "iPad" : /Android/.test(agent) ? "Android" : /Mac/.test(agent) ? "Mac" : /Windows/.test(agent) ? "Windows" : /Linux/.test(agent) ? "Linux" : "";
  return system ? `${browser}, ${system}` : browser;
}

/** A book from the extension goes through the same import, with the same checks, as one that the reader picks. */
async function take(file: Blob, { fileName, source }: Arrival): Promise<Handed> {
  try {
    const r = await importBook(new File([file], fileName, { type: file.type }));
    if (r.kind === "duplicate") return "alreadyHere";
    if (source) await addBookSource(r.book.id, source);
    arrived();
    toast(`«${r.book.title}» از افزونه رسید.`);
    return "added";
  } catch (e) {
    // This browser could not try. The book waits on the server.
    if (!(e instanceof BookError) || e.reason === "engine") throw e;
    toast(`«${fileName}» از افزونه رسید، ولی کتاب سالمی نبود و نگه داشته نشد.`, { error: true });
    return "refused";
  }
}

export const sync = SERVER
  ? new FolioSync({
      library: {
        ...library,
        async commit(batch) {
          const written = await library.commit(batch);
          if (written && batch.rows?.length) arrived();
          return written;
        },
      },
      files: idbFiles(open),
      secrets: idbSecrets(open),
      deviceName: deviceName(),
      receive: async (file, arrival) => ((await take(file, arrival)) === "refused" ? "refused" : "added"),
    })
  : undefined;

const NONE: Status = { phase: "notConnected", pending: 0, unread: 0, tooLarge: 0, filesPending: false, arrivalsWaiting: 0 };
export const useSync = (): Status => useSyncExternalStore((l) => sync?.subscribe(l) ?? (() => undefined), () => sync?.status ?? NONE);
export const isConnected = (s: Status) => s.phase !== "notConnected" && s.phase !== "otherServer";

export const problemOf = (e: unknown): Problem => (e instanceof RemoteError ? e.problem : "failed");

/** Brings the file of one book. Throws a RemoteError, "notConnected" without a server. */
export async function fetchFile(edition: Edition, progress?: (share: number) => void): Promise<void> {
  if (!sync) throw new RemoteError("notConnected");
  await sync.download(edition, ({ part, parts }) => progress?.(part / parts));
}

export interface Outstanding {
  /** Changes made here that the server does not have. */
  changes: number;
  /** Books whose file is not in this browser. */
  withoutFile: number;
  /** Margins, sheets and notebooks of other devices. They are kept and passed on, but not shown here. */
  hidden: number;
}
/** Counts on this device alone; asks nothing of the network. */
export async function outstanding(): Promise<Outstanding> {
  const [{ rows, entries, deletions }, files] = await Promise.all([library.load(), db().then((d) => d.getAllKeys("files"))]);
  const here = new Set(files);
  const edited = rows.filter(({ type, id, data }) => {
    const e = entries.get(`${type}/${id}`);
    return !e || e.deleted || e.dirty || e.print !== fingerprint(data);
  });
  const present = new Set(rows.map((r) => `${r.type}/${r.id}`));
  const others = [...entries].filter(([k, e]) => !present.has(k) && e.dirty);
  const erased = deletions.filter((k) => !present.has(k) && entries.has(k) && !entries.get(k)!.dirty);
  return {
    changes: edited.length + others.length + erased.length,
    withoutFile: rows.filter((r) => r.type === "book" && !here.has((r.data as Book).edition.sha256)).length,
    hidden: hiddenIn([...entries.values()]),
  };
}
const hiddenIn = (entries: Entry[], edition?: string) =>
  entries.filter((e) => (e.type === "sheet" || (e.type === "notebook" && edition === undefined)) && !e.deleted && (edition === undefined || e.edition === edition)).length;
/** Margins and sheets that lie in this book on other devices. Deleting the book here deletes them too. */
export const hiddenSheets = async (edition: string) => hiddenIn((await (await db()).getAll("syncEntries")) as Entry[], edition);

const DAY = 86_400_000;
/**
 * Files of books that are gone. A deleted book can come back for 30 days when another device wrote in it, and without
 * R2 this may be the only copy, so its file waits as long.
 */
export async function dropOldFiles(now = Date.now()): Promise<number> {
  const tx = (await db()).transaction(["books", "files", "syncEntries"], "readwrite");
  const files = tx.objectStore("files");
  const [books, entries, keys] = await Promise.all([tx.objectStore("books").getAll(), tx.objectStore("syncEntries").getAll() as Promise<Entry[]>, files.getAllKeys()]);
  const needed = new Set(books.map((b) => b.edition.sha256));
  for (const e of entries) {
    const book = (e.data ?? e.base) as Book | undefined;
    if (e.type === "book" && book && (!e.deleted || now - Date.parse(e.at) < 30 * DAY)) needed.add(book.edition.sha256);
  }
  const old = keys.filter((k) => !needed.has(k));
  await Promise.all([...old.map((k) => files.delete(k)), tx.done]);
  return old.length;
}

/** Coming back to the tab within this time does not ask the server again. */
const FRESH = 15_000;
/** Once, when the app opens. Without a server, or before it is connected, nothing here uses the network. */
export function startSync() {
  // The extension can hand a book over inside this browser, also without any server.
  acceptBooks(take);
  void dropOldFiles().catch(() => undefined);
  if (!sync) return;
  onWrite(() => sync.changed());
  let last = 0;
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState !== "visible" || Date.now() - last < FRESH) return;
    last = Date.now();
    void sync.syncNow();
  });
  void sync.start().catch(() => undefined);
}
