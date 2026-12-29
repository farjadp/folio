import { bookFormat } from "@folio/core";
import { detect, MOST_BYTES, type Format } from "./book";

export type Trouble =
  /** The bytes are something else. */
  | "notABook"
  | "tooLarge"
  /** The site refused, needs a sign-in, or did not allow the extension. */
  | "noAccess"
  /** The browser hides the tab, and the switch for files is off: a file from the disk, or one that a page made. */
  | "fileSwitch"
  /** The switch is on, but a press on the toolbar button does not count for files; the reader has to say yes in the popup. */
  | "fileAsk"
  /** The page made the file itself (blob:). The browser does not count the press for it, and does not even tell which site it is. */
  | "pageFile"
  | "offline";
export class GetError extends Error {
  constructor(readonly trouble: Trouble) {
    super(trouble);
  }
}
export interface Got {
  file: Blob;
  format: Format;
  /** Content-Disposition. */
  header: string | null;
  /** After redirects. */
  url: string;
}
export type Report = (got: number, total?: number) => void;

/** Reads to the end, but stops at the first bytes when it is no book, and at the limit when it is too large. */
export async function readBook(res: Response, report: Report = () => undefined, most = MOST_BYTES): Promise<Omit<Got, "url">> {
  const stop = async (trouble: Trouble) => {
    await res.body?.cancel().catch(() => undefined);
    return new GetError(trouble);
  };
  if (!res.ok && !(res.status === 0 && res.url.startsWith("file:"))) throw await stop("noAccess");
  const total = res.headers.has("content-encoding") ? undefined : Number(res.headers.get("content-length")) || undefined;
  const parts: Blob[] = [];
  let open: Uint8Array<ArrayBuffer>[] = [];
  let [got, waiting, checked] = [0, 0, false];
  const reader = res.body?.getReader();
  // Small pieces go into a Blob early: the browser may keep that on disk.
  const pack = () => {
    parts.push(new Blob(open));
    [open, waiting] = [[], 0];
  };
  for (;;) {
    const next = await reader?.read().catch(() => {
      throw new GetError("offline");
    });
    if (next?.value) {
      open.push(next.value);
      got += next.value.length;
      waiting += next.value.length;
    }
    const end = !next || next.done;
    if (!checked && (got >= 1024 || end)) {
      checked = true;
      if (!bookFormat(new Uint8Array(await new Blob(open).slice(0, 1024).arrayBuffer()))) {
        await reader?.cancel().catch(() => undefined);
        throw new GetError("notABook");
      }
    }
    if (got > most || (checked && (total ?? 0) > most)) {
      await reader?.cancel().catch(() => undefined);
      throw new GetError("tooLarge");
    }
    if (end) break;
    if (waiting >= 8_000_000) pack();
    report(got, total);
  }
  pack();
  const file = new Blob(parts);
  // A connection that ends early looks like the end of the file.
  if (total !== undefined && got < total) throw new GetError("offline");
  const format = await detect(file);
  if (!format) throw new GetError("notABook");
  return { file, format, header: res.headers.get("content-disposition") };
}

/** All files or none: Chrome knows nothing in between. Held only while one file is read. */
export const FILES = { origins: ["file:///*"] };
/** What to ask for before this address can be read, or undefined when no yes would help. */
export function accessFor(url: string): { origins: string[] } | undefined {
  if (/^file:/i.test(url)) return FILES;
  // A pattern has no place for a port; without one it means all of them.
  return /^https?:/i.test(url) ? { origins: [`${new URL(url).protocol}//${new URL(url).hostname}/*`] } : undefined;
}
const mayRead = async () => {
  if (!(await chrome.extension.isAllowedFileSchemeAccess())) throw new GetError("fileSwitch");
  if (!(await chrome.permissions.contains(FILES))) throw new GetError("fileAsk");
};

export async function getAddress(url: string, report: Report, run: typeof fetch = (...a) => fetch(...a)): Promise<Got> {
  if (!/^(https?|file):/i.test(url)) throw new GetError("noAccess");
  if (/^file:/i.test(url)) await mayRead();
  // With the reader's own sign-in, as when the browser itself loads the file. Folio's server is never asked this way.
  const res = await run(url, { credentials: "include", redirect: "follow" }).catch(() => {
    throw new GetError(navigator.onLine === false ? "offline" : "noAccess");
  });
  return { ...(await readBook(res, report)), url: res.url || url };
}

/** What the tab shows. Runs inside the page, apart from the page's own scripts. */
const look = () => ({ url: location.href, type: document.contentType, pdf: (document.body?.textContent ?? "").trimStart().startsWith("%PDF-") });
/** Loads the shown file once more inside the page: for blob: addresses, and links that work only once but are still in the page's cache. */
async function load(most: number): Promise<number | "tooLarge" | undefined> {
  try {
    const file = await (await fetch(location.href, { credentials: "include", cache: "force-cache" })).blob();
    if (file.size > most) return "tooLarge";
    (globalThis as { folioFile?: Blob }).folioFile = file;
    return file.size;
  } catch {
    return undefined;
  }
}
/** Only text can leave a page. An empty answer means that the page has changed. */
async function piece(at: number, size: number): Promise<string> {
  const file = (globalThis as { folioFile?: Blob }).folioFile;
  if (!file) return "";
  if (at + size >= file.size) delete (globalThis as { folioFile?: Blob }).folioFile;
  const reader = new FileReader();
  return new Promise((ok) => {
    reader.onload = () => ok(String(reader.result).split(",")[1] ?? "");
    reader.onerror = () => ok("");
    reader.readAsDataURL(file.slice(at, at + size));
  });
}
const PIECE = 3 * 1024 * 1024;

export interface Tab {
  id: number;
  url?: string;
  title?: string;
}
export async function getTab(tab: Tab, report: Report): Promise<Got> {
  const inPage = async <A extends unknown[], R>(func: (...args: A) => R, ...args: A) =>
    (await chrome.scripting.executeScript({ target: { tabId: tab.id }, func, args }))[0]?.result as Awaited<R> | undefined;

  if (tab.url?.startsWith("file:")) return getAddress(tab.url, report);
  if (tab.url && !/^(https?|blob):/.test(tab.url)) throw new GetError("notABook");
  let hidden = false;
  const shown = await inPage(look).catch((e) => void (hidden = /access contents of/.test(String(e))));
  // The browser's own pages have no address here either, but they are refused with other words.
  const url = tab.url ?? shown?.url;
  if (!url) throw new GetError(!hidden ? "notABook" : (await chrome.extension.isAllowedFileSchemeAccess()) ? "pageFile" : "fileSwitch");
  // A web page is not loaded a second time only to find out that it is a web page.
  if (shown && /^(text\/html|application\/xhtml\+xml)$/.test(shown.type) && !shown.pdf) throw new GetError("notABook");
  const blob = url.startsWith("blob:");
  let first: unknown = new GetError(blob ? "pageFile" : "noAccess");
  if (!blob) {
    try {
      return await getAddress(url, report);
    } catch (e) {
      if (!(e instanceof GetError) || e.trouble === "tooLarge" || shown?.type !== "application/pdf") throw e;
      first = e;
    }
  }
  const size = await inPage(load, MOST_BYTES).catch(() => undefined);
  if (size === "tooLarge") throw new GetError("tooLarge");
  if (!size) throw first;
  const parts: Uint8Array<ArrayBuffer>[] = [];
  for (let at = 0; at < size; at += PIECE) {
    const text = await inPage(piece, at, PIECE).catch(() => undefined);
    if (!text) throw new GetError("noAccess");
    parts.push(Uint8Array.from(atob(text), (c) => c.charCodeAt(0)));
    report(Math.min(size, at + PIECE), size);
  }
  const file = new Blob(parts);
  const format = file.size === size ? await detect(file) : undefined;
  if (!format) throw new GetError("notABook");
  return { file, format, header: null, url };
}
