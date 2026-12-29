import { describe, expect, it } from "vitest";
import cases from "../fixtures/sync-v1.json";
import {
  canonical, compareClocks, conflictId, editRecord, mergeRecords, moveToEdition, parseSyncRecord, SyncError,
  type Annotation, type Clock, type Shared, type SyncRecord,
} from "./index";

type MoveCase = { name: string; type: "annotation"; data: Annotation; to: string; expect: { id: string; data: Annotation } };
type MergeCase = { name: string; a: SyncRecord; b: SyncRecord; base?: Shared; expect: { record: SyncRecord; copies: SyncRecord[] } };

describe("shared sync cases", () => {
  it.each(cases.order as unknown as { a: Clock; b: Clock; expect: string }[])("orders $a and $b", (c) => {
    expect(compareClocks(c.a, c.b)).toBe(c.expect);
  });
  it.each(cases.merge as unknown as MergeCase[])("$name", (c) => {
    expect(mergeRecords(c.a, c.b, c.base)).toEqual(c.expect);
    expect(mergeRecords(c.b, c.a, c.base)).toEqual(c.expect);
    // The result is final: hearing either side again changes nothing.
    for (const again of [c.a, c.b, c.expect.record])
      if (compareClocks(c.a.clock, c.b.clock) !== "same") expect(mergeRecords(c.expect.record, again).record).toEqual(c.expect.record);
    // What a merge writes, another device can read.
    for (const r of [c.expect.record, ...c.expect.copies]) expect(parseSyncRecord(JSON.stringify(r))).toEqual(r);
  });
  it.each(cases.move as unknown as MoveCase[])("moves to another copy of the book: $name", (c) => {
    expect(moveToEdition(c.type, c.data, c.to)).toEqual(c.expect);
  });
  it.each(cases.parse)("reads: $name", (c) => {
    if (!c.problem) return void expect(parseSyncRecord(c.json)).toEqual(JSON.parse(c.json));
    try {
      parseSyncRecord(c.json);
    } catch (e) {
      return void expect((e as SyncError).problem).toBe(c.problem);
    }
    expect.unreachable();
  });
});

const note = (text: string): Annotation => ({
  id: "n", editionId: "e", type: "note", locator: { v: 1, kind: "pdf", editionId: "e", pageIndex: 0 }, quote: "", personalText: text,
  color: "sun", place: "", forReview: false, revision: 1, createdAt: "", updatedAt: "",
});
const at = (n: number) => new Date(Date.UTC(2026, 0, 1) + n).toISOString();

it("an edit counts for its device and passes everything it knew", () => {
  const one = editRecord(undefined, "annotation", "n", note("a"), { device: "A", at: at(1) });
  const two = editRecord(one, "annotation", "n", note("b"), { device: "B", at: at(0) });
  expect(two).toMatchObject({ clock: { A: 1, B: 1 }, rev: 2, by: "B" });
  const gone = editRecord(two, "annotation", "n", null, { device: "A", at: at(2) });
  expect(gone).toMatchObject({ clock: { A: 2, B: 1 }, rev: 3, deleted: true, data: null });
});

it("writes the same text whatever the key order", () => {
  expect(canonical({ b: [1, { d: undefined, c: "é" }], a: null })).toBe('{"a":null,"b":[1,{"c":"é"}]}');
});

/** Small and seeded, so a failure can be repeated. */
const random = (seed: number) => () => {
  seed = (seed + 0x6d2b79f5) | 0;
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return ((t ^ (t >>> 14)) >>> 0) / 2 ** 32;
};

it("in 2000 random histories both orders agree and no unseen words are lost", () => {
  for (let seed = 1; seed <= 2000; seed++) {
    const next = random(seed);
    let shared = editRecord(undefined, "annotation", "n", note("start"), { device: "A", at: at(0) });
    if (next() < 0.5) shared = editRecord(shared, "annotation", "n", note("shared"), { device: "C", at: at(1) });
    const branch = (device: string) => {
      let r = shared;
      for (let i = Math.floor(next() * 4); i > 0; i--)
        r = editRecord(r, "annotation", "n", next() < 0.25 ? null : note(`${device}${i}`), { device, at: at(Math.floor(next() * 5)) });
      return r;
    };
    const [a, b] = [branch("A"), branch("B")];
    const ab = mergeRecords(a, b);
    expect(canonical(mergeRecords(b, a)), `seed ${seed}`).toBe(canonical(ab));
    const kept = [ab.record, ...ab.copies].map((r) => (r.data as Annotation | null)?.personalText);
    const unseen = [a, b].filter((r) => compareClocks(r.clock, shared.clock) === "after" && !r.deleted);
    for (const r of unseen) expect(kept, `seed ${seed}`).toContain((r.data as Annotation).personalText);
    expect(compareClocks(ab.record.clock, a.clock)).toMatch(/same|after/);
    expect(compareClocks(ab.record.clock, b.clock)).toMatch(/same|after/);
  }
});

it("names a conflict copy after the edit it holds", () => {
  expect(conflictId("n", "A", 3)).toBe("n~A~3");
});
