/**
 * End-to-end encryption of what sync uploads. Only standard parts that WebCrypto and Apple's CryptoKit both have:
 * HKDF-SHA256, AES-256-GCM, HMAC-SHA256. Records are packed first with raw DEFLATE, which browsers and Apple's systems
 * have too. Test vectors: fixtures/seal-v1.json, and seal-v2.json for packed records.
 *
 * library key (32 random bytes, never uploaded in the clear)
 *   HKDF "folio/records/1" -> seals records       HKDF "folio/files/1" -> seals book files
 *   HKDF "folio/names/1"   -> hides ids and file hashes behind HMAC
 * the owner's code (125 random bits)
 *   HKDF "folio/wrap/1"    -> seals the library key for the next device
 *   HKDF "folio/join/1"    -> proves to the owner's server that a device knows the code, without showing it
 */
type Bytes = Uint8Array<ArrayBuffer>;

/** Non-extractable, so a browser can keep it in IndexedDB without ever holding the raw key again. */
export interface LibraryKeys {
  keyId: string;
  records: CryptoKey;
  files: CryptoKey;
  names: CryptoKey;
}

export class SealError extends Error {}
/** Not damaged: an update of this app may open it, so it must not be thrown away. */
export class NewerSealError extends SealError {}

const utf8 = new TextEncoder();
const bytes = (s: string) => utf8.encode(s) as Bytes;
export const toHex = (b: Uint8Array) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
/** Only for text that was checked to be hex. */
export const fromHex = (s: string): Bytes => Uint8Array.from(s.match(/../g) ?? [], (x) => parseInt(x, 16));
export function toBase64(b: Uint8Array): string {
  let s = "";
  for (let i = 0; i < b.length; i += 0x8000) s += String.fromCharCode(...b.subarray(i, i + 0x8000));
  return btoa(s);
}
export function fromBase64(s: string): Bytes {
  try {
    return Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
  } catch {
    throw new SealError("not base64");
  }
}

const derive = async (from: Bytes, salt: string, info: string, use: AesKeyGenParams | HmacKeyGenParams, usages: KeyUsage[]) =>
  crypto.subtle.deriveKey(
    { name: "HKDF", hash: "SHA-256", salt: bytes(salt), info: bytes(info) },
    await crypto.subtle.importKey("raw", from, "HKDF", false, ["deriveKey"]),
    use, false, usages,
  );
const AES: AesKeyGenParams = { name: "AES-GCM", length: 256 };

/** iv (12 bytes), ciphertext, tag (16 bytes). `about` is not secret, but opening fails when it differs. */
async function seal(key: CryptoKey, plain: Bytes, about: string, iv = crypto.getRandomValues(new Uint8Array(12))): Promise<Bytes> {
  const sealed = await crypto.subtle.encrypt({ name: "AES-GCM", iv, additionalData: bytes(about) }, key, plain);
  const out = new Uint8Array(12 + sealed.byteLength);
  out.set(iv);
  out.set(new Uint8Array(sealed), 12);
  return out;
}
async function open(key: CryptoKey, box: Bytes, about: string): Promise<Bytes> {
  try {
    const iv = box.slice(0, 12);
    return new Uint8Array(await crypto.subtle.decrypt({ name: "AES-GCM", iv, additionalData: bytes(about) }, key, box.slice(12)));
  } catch {
    throw new SealError("cannot open: wrong key or changed data");
  }
}

export async function libraryKeys(keyId: string, raw: Bytes): Promise<LibraryKeys> {
  const [records, files, names] = await Promise.all([
    derive(raw, "", "folio/records/1", AES, ["encrypt", "decrypt"]),
    derive(raw, "", "folio/files/1", AES, ["encrypt", "decrypt"]),
    derive(raw, "", "folio/names/1", { name: "HMAC", hash: "SHA-256", length: 256 }, ["sign"]),
  ]);
  return { keyId, records, files, names };
}

/** Crockford base32: no I, L, O or U. */
const LETTERS = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
export function newRecoveryCode(): string {
  const letters = Array.from(crypto.getRandomValues(new Uint8Array(25)), (b) => LETTERS[b & 31]).join("");
  return letters.match(/.{5}/g)!.join("-");
}
/** Forgives case, spaces, dashes and the letters people confuse. Undefined when it cannot be a code. */
export function readRecoveryCode(typed: string): string | undefined {
  const s = typed.toUpperCase().replace(/[\s-]/g, "").replace(/O/g, "0").replace(/[IL]/g, "1");
  return s.length === 25 && [...s].every((c) => LETTERS.includes(c)) ? s : undefined;
}

const wrapKey = (code: string, keyId: string) => {
  const s = readRecoveryCode(code);
  if (!s) throw new SealError("not a recovery code");
  return derive(bytes(s), keyId, "folio/wrap/1", AES, ["encrypt", "decrypt"]);
};
/** Seals the library key with the recovery code. This is all the server ever gets of it. */
export const wrapLibraryKey = async (raw: Bytes, code: string, keyId: string, iv?: Bytes) =>
  toBase64(await seal(await wrapKey(code, keyId), raw, `folio/key/1/${keyId}`, iv));
export const unwrapLibraryKey = async (wrapped: string, code: string, keyId: string) =>
  open(await wrapKey(code, keyId), fromBase64(wrapped), `folio/key/1/${keyId}`);

const sha256 = async (text: string) => toHex(new Uint8Array(await crypto.subtle.digest("SHA-256", bytes(text))));
/** Sent when a device connects. The server keeps only its hash, and cannot get the code or the library key from it. */
export async function joinProof(code: string): Promise<string> {
  const s = readRecoveryCode(code);
  if (!s) throw new SealError("not a recovery code");
  const from = await crypto.subtle.importKey("raw", bytes(s), "HKDF", false, ["deriveBits"]);
  return toHex(new Uint8Array(await crypto.subtle.deriveBits({ name: "HKDF", hash: "SHA-256", salt: bytes(""), info: bytes("folio/join/1") }, from, 256)));
}
/** The owner puts this into their own server before its first use. Not a secret: only the code itself opens the server. */
export const setupValue = async (code: string) => sha256(await joinProof(code));
/** A device makes its own token and tells the server only this. */
export const newToken = () => toHex(crypto.getRandomValues(new Uint8Array(32)));
export const tokenHash = sha256;

const hidden = async (keys: LibraryKeys, name: string) => toHex(new Uint8Array(await crypto.subtle.sign("HMAC", keys.names, bytes(name))));
/** The name of a record on the server. Tells neither the type nor the id. */
export const recordKey = (keys: LibraryKeys, type: string, id: string) => hidden(keys, `${type}/${id}`);
/** The name of a book file on the server. A plain hash would show which book it is. */
export const fileKey = (keys: LibraryKeys, sha256: string) => hidden(keys, `file/${sha256}`);

/** The newest seal of a record that this code opens. */
export const SEAL_VERSION = 2;
/** The most a record may open to. A sender holds a key of its own and could pack endless zeros. */
export const RECORD_MAX = 4 * 1024 * 1024;
const pack = async (plain: Bytes) =>
  new Uint8Array(await new Response(new Blob([plain]).stream().pipeThrough(new CompressionStream("deflate-raw"))).arrayBuffer());
async function unpack(packed: Bytes): Promise<Bytes> {
  const out: Uint8Array[] = [];
  let size = 0;
  try {
    const reader = new Blob([packed]).stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader();
    for (let next = await reader.read(); !next.done; next = await reader.read()) {
      size += next.value.length;
      if (size > RECORD_MAX) {
        void reader.cancel().catch(() => undefined);
        break;
      }
      out.push(next.value);
    }
  } catch {
    throw new SealError("damaged");
  }
  if (size > RECORD_MAX) throw new SealError("too large");
  const all = new Uint8Array(size);
  let at = 0;
  for (const part of out) {
    all.set(part, at);
    at += part.length;
  }
  return all;
}

const sealAs = async (version: 1 | 2, keys: LibraryKeys, key: string, inside: Bytes, iv?: Bytes) =>
  `${version}.${keys.keyId}.${toBase64(await seal(keys.records, inside, `folio/record/${version}/${key}`, iv))}`;
/**
 * "<version>.<key id>.<base64>". Bound to its name, so the server cannot swap two records. Version 2 is packed, version 1
 * is not: for the few that packing does not make smaller, and for those over RECORD_MAX, which are too large to send anyway.
 */
export async function sealRecord(keys: LibraryKeys, key: string, json: string, iv?: Bytes): Promise<string> {
  const plain = bytes(json);
  const packed = plain.length > RECORD_MAX ? plain : await pack(plain);
  return packed.length < plain.length ? sealAs(2, keys, key, packed, iv) : sealAs(1, keys, key, plain, iv);
}
/** Always version 1: names of devices and arrivals. They are tiny, and an app from before version 2 throws away an arrival it cannot open. */
export const sealSmall = (keys: LibraryKeys, key: string, json: string, iv?: Bytes) => sealAs(1, keys, key, bytes(json), iv);
export async function openRecord(keys: LibraryKeys, key: string, body: string): Promise<string> {
  const [version, keyId, box, ...rest] = body.split(".");
  if (!version || !/^[1-9]\d{0,3}$/.test(version) || keyId !== keys.keyId || !box || rest.length) throw new SealError("damaged or sealed with another key");
  if (Number(version) > SEAL_VERSION) throw new NewerSealError("sealed by a newer Folio");
  const inside = await open(keys.records, fromBase64(box), `folio/record/${version}/${key}`);
  return new TextDecoder().decode(version === "2" ? await unpack(inside) : inside);
}

/** Book files travel in parts, so an interrupted upload continues where it stopped. */
export const FILE_PART = 4 * 1024 * 1024;
export const partCount = (sizeBytes: number) => Math.max(1, Math.ceil(sizeBytes / FILE_PART));
const partName = (key: string, index: number, parts: number) => `folio/file/1/${key}/${index}/${parts}`;
export const sealPart = (keys: LibraryKeys, key: string, index: number, parts: number, plain: Bytes, iv?: Bytes) =>
  seal(keys.files, plain, partName(key, index, parts), iv);
export const openPart = (keys: LibraryKeys, key: string, index: number, parts: number, box: Bytes) =>
  open(keys.files, box, partName(key, index, parts));
