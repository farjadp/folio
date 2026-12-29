import { expect, it } from "vitest";
import v from "../fixtures/seal-v1.json";
import v2 from "../fixtures/seal-v2.json";
import {
  fileKey, fromBase64, libraryKeys, NewerSealError, newRecoveryCode, openPart, openRecord, partCount, readRecoveryCode, RECORD_MAX, recordKey, SealError, sealPart,
  sealRecord, sealSmall, toBase64, toHex, unwrapLibraryKey, wrapLibraryKey,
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

it("packs a record when that makes it smaller, and opens what either side packed", async () => {
  const keys = await libraryKeys(v2.keyId, hex(v2.libraryKeyHex));
  expect(await recordKey(keys, v2.type, v2.id)).toBe(v2.key);
  for (const c of v2.opens) expect(await openRecord(keys, v2.key, c.body), c.by).toBe(v2.json);
  const mine = await sealRecord(keys, v2.key, v2.json);
  expect(mine).toMatch(/^2\./);
  const unpacked = await sealPart(keys, v2.key, 0, 1, new TextEncoder().encode(v2.json)); // The same box around the text as it is.
  expect(mine.length).toBeLessThan(toBase64(unpacked).length);
  expect(await openRecord(keys, v2.key, mine)).toBe(v2.json);
  for (const text of ["", "{}", "é", "x".repeat(RECORD_MAX)]) expect(await openRecord(keys, v2.key, await sealRecord(keys, v2.key, text))).toBe(text);
  // Too large to send. It must not look small enough to go, because nobody would open it.
  const large = await sealRecord(keys, v2.key, "x".repeat(RECORD_MAX + 1));
  expect(large).toMatch(/^1\./);
  expect(large.length).toBeGreaterThan(1_500_000);
});

it("refuses a packed record that is damaged, endless or posing as another version", async () => {
  const keys = await libraryKeys(v2.keyId, hex(v2.libraryKeyHex));
  for (const c of v2.refused) await expect(openRecord(keys, v2.key, c.body), c.why).rejects.toThrow(SealError);
  await expect(openRecord(keys, v2.key, v2.opens[0]!.body.replace(/^2/, "1"))).rejects.toThrow(SealError);
  await expect(openRecord(keys, v2.key, v2.opens[0]!.body.replace(/^2/, "3"))).rejects.toThrow(NewerSealError);
  for (const c of [...v2.refused.map((r) => r.body), "x.y.z", `03.${v2.keyId}.AAAA`, `3.other.AAAA`]) await expect(openRecord(keys, v2.key, c)).rejects.not.toThrow(NewerSealError);
  // What an app from before version 2 has to open stays as it was.
  expect(await sealSmall(keys, v2.key, v2.json)).toMatch(/^1\./);
});
