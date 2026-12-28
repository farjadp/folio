import { bookFormat } from "@folio/core";

/** What a website sends is hostile: nothing here trusts an address, a header or a title. */
export type Format = "pdf" | "epub";

/** One book. More than this fails on phones, where a file is held in memory while it is checked. */
export const MOST_BYTES = 500_000_000;

const latin1 = new TextDecoder("latin1");

/** By content, never by name. The library calls every zip an EPUB at first; here a zip must really hold a book. */
export async function detect(file: Blob): Promise<Format | undefined> {
  const start = new Uint8Array(await file.slice(0, 1024).arrayBuffer());
  const format = bookFormat(start);
  if (format !== "epub") return format;
  // The standard puts "mimetype" first and unpacked. Some books break that rule, so the list of files counts too.
  if (latin1.decode(start.subarray(30, 58)) === "mimetypeapplication/epub+zip") return "epub";
  return (await zipNames(file))?.includes("META-INF/container.xml") ? "epub" : undefined;
}
/** The list at the end of a zip, as text. */
async function zipNames(file: Blob): Promise<string | undefined> {
  const tail = new Uint8Array(await file.slice(-65_557).arrayBuffer());
  const view = new DataView(tail.buffer);
  for (let i = tail.length - 22; i >= 0; i--) {
    if (view.getUint32(i, true) !== 0x06054b50) continue;
    const [size, at] = [view.getUint32(i + 12, true), view.getUint32(i + 16, true)];
    return size > 16_000_000 ? undefined : latin1.decode(await file.slice(at, at + size).arrayBuffer());
  }
  return undefined;
}

/** One line without control characters or the marks that make a name look like another one. */
export const plain = (s: string, max = 300) =>
  Array.from(s.replace(/[\u0000-\u001f\u007f-\u009f\u200e\u200f\u202a-\u202e\u2066-\u2069]+/g, " ").replace(/\s+/g, " ").trim()).slice(0, max).join("");

/** From "Content-Disposition". Undefined when it names no file. */
export function headerName(header: string | null): string | undefined {
  if (!header) return undefined;
  const wide = /(?:^|;)\s*filename\*\s*=\s*utf-8'[^']*'([^;]+)/i.exec(header)?.[1];
  if (wide) {
    try {
      return decodeURIComponent(wide.trim());
    } catch {
      // The plain name may still do.
    }
  }
  const name = /(?:^|;)\s*filename\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^;]+))/i.exec(header);
  const text = (name?.[1]?.replace(/\\(.)/g, "$1") ?? name?.[2])?.trim();
  if (!text) return undefined;
  // Browsers hand over header bytes one by one. Many sites send UTF-8 there against the rules.
  if (/^[\u0000-\u00ff]*$/.test(text) && /[\u0080-\u00ff]/.test(text)) {
    try {
      return new TextDecoder("utf-8", { fatal: true }).decode(Uint8Array.from(text, (c) => c.charCodeAt(0)));
    } catch {
      return text;
    }
  }
  return text;
}
function addressName(address: string): string | undefined {
  try {
    const u = new URL(address);
    if (u.protocol === "blob:") return undefined;
    const last = u.pathname.split("/").filter(Boolean).at(-1);
    return last && decodeURIComponent(last);
  } catch {
    return undefined;
  }
}

export interface About {
  title: string;
  fileName: string;
}
/** `title` is the tab's. Chrome shows the address there when a file has no title, and an address can hold a private key. */
export function describe(from: { title?: string; header?: string | null; url: string }, format: Format): About {
  const clean = (s?: string) => plain((s ?? "").replace(/[\\/:*?"<>|]+/g, " ")).replace(/^[.\s]+/, "");
  const ending = `.${format}`;
  const bare = (s: string) => (s.toLowerCase().endsWith(ending) ? s.slice(0, -ending.length).trim() : s);
  const file = bare(clean(headerName(from.header ?? null)) || clean(addressName(from.url)));
  const tab = plain(from.title ?? "");
  const title = tab && !looksLikeAddress(tab, from.url) ? bare(tab) : "";
  const name = file || clean(title) || "book";
  return { title: title || name, fileName: `${name}${ending}` };
}
function looksLikeAddress(title: string, url: string): boolean {
  if (/^[a-z][a-z0-9+.-]*:/i.test(title) && !/\s/.test(title)) return true;
  try {
    const host = new URL(url.replace(/^blob:/, "")).host;
    return host !== "" && title.startsWith(host);
  } catch {
    return false;
  }
}
