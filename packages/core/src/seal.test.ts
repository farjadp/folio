import { expect, it } from "vitest";
import v from "../fixtures/seal-v1.json";
import {
  fileKey, fromBase64, libraryKeys, newRecoveryCode, openPart, openRecord, partCount, readRecoveryCode, recordKey, SealError, sealPart,
  sealRecord, toBase64, toHex, unwrapLibraryKey, wrapLibraryKey,
} from "./index";

const hex = (s: string) => Uint8Array.from(s.match(/../g)!, (b) => parseInt(b, 16));
const raw = hex(v.libraryKeyHex);

it("matches the shared vectors", async () => {
  const keys = await libraryKeys(v.keyId, raw);
  expect(await wrapLibraryKey(raw, v.recoveryCode, v.keyId, hex(v.wrapped.ivHex))).toBe(v.wrapped.base64);
  expect(toHex(await unwrapLibraryKey(v.wrapped.base64, v.recoveryCode, v.keyId))).toBe(v.libraryKeyHex);
  expect(await recordKey(keys, v.record.type, v.record.id)).toBe(v.record.key);
  expect(await sealRecord(keys, v.record.key, v.record.json, hex(v.record.ivHex))).toBe(v.record.body);
  expect(await openRecord(keys, v.record.key, v.record.body)).toBe(v.record.json);
  expect(await fileKey(keys, v.file.sha256)).toBe(v.file.key);
  const part = await sealPart(keys, v.file.key, v.file.index, v.file.parts, hex(v.file.plainHex), hex(v.file.ivHex));
  expect(toBase64(part)).toBe(v.file.sealedBase64);
  expect(toHex(await openPart(keys, v.file.key, v.file.index, v.file.parts, part))).toBe(v.file.plainHex);
  for (const c of v.typedCodes) expect(readRecoveryCode(c.typed) ?? null).toBe(c.expect);
  for (const c of v.partCounts) expect(partCount(c.sizeBytes)).toBe(c.parts);
});

it("opens nothing with a wrong code, a wrong key, another name or changed bytes", async () => {
  const keys = await libraryKeys(v.keyId, raw);
  const other = await libraryKeys(v.keyId, new Uint8Array(32));
  await expect(unwrapLibraryKey(v.wrapped.base64, newRecoveryCode(), v.keyId)).rejects.toThrow(SealError);
  await expect(unwrapLibraryKey(v.wrapped.base64, "too short", v.keyId)).rejects.toThrow(SealError);
  await expect(openRecord(other, v.record.key, v.record.body)).rejects.toThrow(SealError);
  await expect(openRecord(keys, "0".repeat(64), v.record.body)).rejects.toThrow(SealError);
  await expect(openRecord(keys, v.record.key, `${v.record.body.slice(0, -8)}AAAAAAA=`)).rejects.toThrow(SealError);
  await expect(openRecord(keys, v.record.key, v.record.body.replace(/^1/, "2"))).rejects.toThrow(SealError);
  // Part 1 of 3 cannot pose as part 2, nor as the end of a shorter file.
  await expect(openPart(keys, v.file.key, 2, 3, fromBase64(v.file.sealedBase64))).rejects.toThrow(SealError);
  await expect(openPart(keys, v.file.key, 1, 2, fromBase64(v.file.sealedBase64))).rejects.toThrow(SealError);
});

it("never seals the same text the same way twice, and the keys cannot be read out", async () => {
  const keys = await libraryKeys(v.keyId, raw);
  expect(await sealRecord(keys, v.record.key, "{}")).not.toBe(await sealRecord(keys, v.record.key, "{}"));
  await expect(crypto.subtle.exportKey("raw", keys.records)).rejects.toThrow();
  expect(newRecoveryCode()).toMatch(/^([0-9A-HJKMNP-TV-Z]{5}-){4}[0-9A-HJKMNP-TV-Z]{5}$/);
});
