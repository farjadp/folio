import { describe, expect, it } from "vitest";
import cases from "../fixtures/connect-v1.json";
import {
  bookFormat, cleanSource, joinProof, newRecoveryCode, newSenderKey, newToken, parseArrival, readConnection, SealError, serverAddress, setupValue,
  tokenHash, writeConnection, type Connection,
} from "./index";

describe("shared connection cases", () => {
  it("turns the code into a proof and a setup value", async () => {
    expect(await joinProof(cases.code)).toBe(cases.joinProof);
    expect(await setupValue(cases.code.toLowerCase().replaceAll("-", " "))).toBe(cases.setupValue);
    expect(await tokenHash(cases.token)).toBe(cases.tokenHash);
    await expect(joinProof("too short")).rejects.toThrow(SealError);
  });
  it.each(cases.connections)("reads $typed", (c) => {
    const found = readConnection(c.typed);
    expect(found ?? null).toEqual(c.expect);
    if (found) expect(readConnection(writeConnection(found))).toEqual(found);
  });
  it.each(cases.addresses)("address $typed", (c) => expect(serverAddress(c.typed) ?? null).toBe(c.expect));
  it.each(cases.sources)("source $address", (c) => expect(cleanSource(c.address) ?? null).toBe(c.expect));
  it.each(cases.arrivals)("arrival: $name", (c) => expect(parseArrival(c.json) !== undefined).toBe(c.good));
});

it("makes codes that it can read, and never the same one", () => {
  const add: Connection = { kind: "add", url: "https://folio.example", device: crypto.randomUUID(), token: newToken(), key: newSenderKey() };
  expect(readConnection(writeConnection(add))).toEqual(add);
  const code = newRecoveryCode();
  expect(readConnection(writeConnection({ kind: "library", url: "https://folio.example", code }))).toMatchObject({ code: code.replaceAll("-", "") });
  expect(newToken()).not.toBe(newToken());
});

it("knows a PDF and an EPUB by their first bytes", () => {
  const bytes = (s: string) => new TextEncoder().encode(s);
  expect(bookFormat(bytes("\n%PDF-1.7"))).toBe("pdf");
  expect(bookFormat(bytes("PK\u0003\u0004"))).toBe("epub");
  expect(bookFormat(bytes("<!doctype html>"))).toBeUndefined();
});
