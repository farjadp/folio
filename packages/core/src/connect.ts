import { readRecoveryCode, toHex } from "./seal";

/**
 * How a device finds the owner's own server. One line of text, also shown as a QR code:
 *   https://<server>/#XXXXX-XXXXX-XXXXX-XXXXX-XXXXX        connects a reading device to the whole library
 *   https://<server>/#add.<device id>.<token>.<key>        lets a browser extension add books, and nothing else
 * A browser never sends the part after # to a server. Shared cases: fixtures/connect-v1.json.
 */
export type Connection =
  | { kind: "library"; url: string; code: string }
  | { kind: "add"; url: string; device: string; token: string; key: string };

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const HEX = /^[0-9a-f]{64}$/;
const HERE = ["localhost", "127.0.0.1", "[::1]"];

/** The bare address of a server, or undefined. Only https, except on this computer. */
export function serverAddress(typed: string): string | undefined {
  try {
    const u = new URL(/^[a-z]+:\/\//i.test(typed.trim()) ? typed.trim() : `https://${typed.trim()}`);
    const safe = u.protocol === "https:" || (u.protocol === "http:" && HERE.includes(u.hostname));
    return safe && !u.username && !u.password ? u.origin : undefined;
  } catch {
    return undefined;
  }
}

export function writeConnection(c: Connection): string {
  if (c.kind === "add") return `${c.url}/#add.${c.device}.${c.token}.${c.key}`;
  return `${c.url}/#${readRecoveryCode(c.code)!.match(/.{5}/g)!.join("-")}`;
}
/** Undefined when it is not a connection code. */
export function readConnection(typed: string): Connection | undefined {
  const at = typed.indexOf("#");
  const url = at < 0 ? undefined : serverAddress(typed.slice(0, at));
  if (!url) return undefined;
  const secret = typed.slice(at + 1).trim();
  if (secret.startsWith("add.")) {
    const [, device = "", token = "", key = "", ...rest] = secret.split(".");
    return UUID.test(device) && HEX.test(token) && HEX.test(key) && !rest.length ? { kind: "add", url, device, token, key } : undefined;
  }
  const code = readRecoveryCode(secret);
  return code ? { kind: "library", url, code } : undefined;
}
export const newSenderKey = () => toHex(crypto.getRandomValues(new Uint8Array(32)));

/** What the extension says about a file it sends. A hint only: the library reads and checks the file itself. */
export interface Arrival {
  v: 1;
  title: string;
  fileName: string;
  format: "pdf" | "epub";
  sha256: string;
  sizeBytes: number;
  source?: string;
  /** UTC with milliseconds. */
  at: string;
}
/** Undefined when it is damaged or from a newer version. */
export function parseArrival(json: string): Arrival | undefined {
  try {
    const a = JSON.parse(json) as Arrival;
    const text = (s: unknown, max: number) => typeof s === "string" && s.length <= max;
    const fits =
      a.v === 1 && text(a.title, 1000) && text(a.fileName, 1000) && (a.format === "pdf" || a.format === "epub") && HEX.test(a.sha256) &&
      Number.isSafeInteger(a.sizeBytes) && a.sizeBytes > 0 && (a.source === undefined || (text(a.source, 4000) && cleanSource(a.source) === a.source)) &&
      typeof a.at === "string" && !Number.isNaN(Date.parse(a.at));
    return fits ? a : undefined;
  } catch {
    return undefined;
  }
}
/** Web address without user name, password, query and fragment: those can hold a private key to the file. */
export function cleanSource(address: string): string | undefined {
  try {
    const u = new URL(address);
    return u.protocol === "https:" || u.protocol === "http:" ? `${u.origin}${u.pathname}` : undefined;
  } catch {
    return undefined;
  }
}
/** By its first bytes, like the web reader's own import. */
export function bookFormat(start: Uint8Array): "pdf" | "epub" | undefined {
  if (start[0] === 0x50 && start[1] === 0x4b) return "epub";
  return new TextDecoder("latin1").decode(start.subarray(0, 1024)).includes("%PDF-") ? "pdf" : undefined;
}
