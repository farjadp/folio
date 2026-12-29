import { newRecoveryCode, readConnection, writeConnection } from "@folio/core";
import { describe, expect, it } from "vitest";
import { isEndOf, readTyped } from "../src/connection";
import { qr } from "../src/qr";
import { policy, syncServer } from "../src/server";
import { SERVER_WORDS } from "../src/serverWords";

const SERVER = "https://folio-sync.example.workers.dev";

describe("the address of the build", () => {
  it("is one exact origin or nothing", () => {
    expect(syncServer(undefined)).toBeUndefined();
    expect(syncServer("  ")).toBeUndefined();
    expect(syncServer(` ${SERVER}/ `)).toBe(SERVER);
    expect(syncServer("http://127.0.0.1:8787")).toBe("http://127.0.0.1:8787");
  });
  it.each(["https:", "https://", "*", "https://*", "https://*.workers.dev", "https://com", "http://folio.example.com", "ws://a.example.com", "https://a.example.com/path",
    "https://a.example.com/?x", "https://a.example.com/#x", "https://me:pw@a.example.com", "https://a.example.com https://b.example.com", "https://a.example.com;script-src *", "'unsafe-inline'", "a.example.com"])(
    "refuses %s", (value) => expect(() => syncServer(value)).toThrow("FOLIO_SYNC_SERVER"));
  it("adds itself to connect-src and changes nothing else", () => {
    expect(policy(undefined)).toContain("connect-src 'self' blob:;");
    expect(policy(undefined)).not.toContain("http");
    expect(policy(SERVER).replace(` ${SERVER}`, "")).toBe(policy(undefined));
    expect(policy(SERVER)).toContain(`connect-src 'self' blob: ${SERVER};`);
  });
});

describe("a typed code", () => {
  const code = newRecoveryCode();
  it("is read with or without the address", () => {
    const whole = writeConnection({ kind: "library", url: SERVER, code });
    expect(readTyped(whole, SERVER)).toEqual({ code: whole });
    const alone = readTyped(` ${code.toLowerCase()} `, SERVER);
    expect("code" in alone && readConnection(alone.code)).toEqual(readConnection(whole));
  });
  it("is refused before anything is sent", () => {
    expect(readTyped("", SERVER)).toEqual({ problem: "notACode" });
    expect(readTyped(SERVER, SERVER)).toEqual({ problem: "notACode" });
    expect(readTyped(writeConnection({ kind: "library", url: "https://other.example.com", code }), SERVER)).toEqual({ problem: "otherAddress" });
  });
  it("counts as kept when its end is typed", () => {
    const whole = `${SERVER}/#ABCDE-FGH01-23456-789AB-C0D1E`;
    for (const typed of ["C0D1E", " c0d1e ", "coDlE", "789ABC0D1E", "C۰D۱E"]) expect(isEndOf(whole, typed), typed).toBe(true);
    for (const typed of ["", "0D1E", "ABCDE", "C0D1F"]) expect(isEndOf(whole, typed), typed).toBe(false);
  });
});

describe("the QR code", () => {
  it("has the size of its version and its three corners", () => {
    for (const [length, size] of [[5, 21], [90, 41], [213, 57]] as const) {
      const m = qr("a".repeat(length));
      expect(m.length).toBe(size);
      for (const [y, x] of [[0, 0], [0, size - 7], [size - 7, 0]] as const) {
        expect(m[y]!.slice(x, x + 7).every(Boolean)).toBe(true);
        expect(m[y + 1]!.slice(x, x + 7)).toEqual([true, false, false, false, false, false, true]);
        expect(m[y + 3]![x + 3]).toBe(true);
      }
    }
  });
  it("does not draw what it cannot hold", () => expect(() => qr("a".repeat(214))).toThrow());
  // Read correctly by Apple's CIDetector when it was written, 26 of 26 texts from 5 to 213 bytes. This keeps it that way.
  it("has not changed", () => expect(qr(`${SERVER}/#ABCDE-FGH01-23456-789AB-C0D1E`).map((r) => r.map((on) => (on ? "█" : " ")).join("")).join("\n")).toMatchSnapshot());
});

describe("the words", () => {
  const list = (x: unknown): string[] => (typeof x === "string" ? [x] : typeof x === "function" ? [(x as (s: string) => string)("7")] : Object.values(x as object).flatMap(list));
  it("are there in both languages", () => {
    const [fa, en] = [list(SERVER_WORDS.fa), list(SERVER_WORDS.en)];
    expect(fa.length).toBe(en.length);
    for (const s of fa) expect(s).toMatch(/[؀-ۿ]/);
    for (const s of en) expect(s).not.toMatch(/[؀-ۿ]/);
  });
  it("never speak of an account", () => expect(list(SERVER_WORDS.en).join(" ")).not.toMatch(/\baccount|sign in|log ?in\b/i));
});
