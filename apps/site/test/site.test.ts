import { existsSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { eased, turn } from "../src/client/turn";
import { CONTENT, type Chapter, type Leaf } from "../src/content";
import { CHAPTERS, pathOf, ROUTES } from "../src/routes";
import { SCREEN_WORDS } from "../src/sync/words";

const shape = (v: unknown): unknown => (Array.isArray(v) ? v.length : v && typeof v === "object" ? Object.fromEntries(Object.entries(v).map(([k, x]) => [k, shape(x)])) : typeof v);

describe("the turning page", () => {
  it("lies flat at both ends", () => {
    expect(turn(0)).toMatchObject({ angle: 0, lift: 0, edge: 1 });
    const over = turn(1);
    expect(over.angle).toBe(180);
    expect(over.edge).toBeCloseTo(-1);
    expect(over.lift).toBeCloseTo(0);
  });
  it("stands upright half way, with its edge over the spine", () => {
    const up = turn(0.5);
    expect(up.angle).toBe(90);
    expect(up.lift).toBeCloseTo(1);
    expect(up.edge).toBeCloseTo(0);
  });
  it("never stretches: the edge stays one page width from the spine", () => {
    for (let t = 0; t <= 1; t += 0.05) { const g = turn(t); expect(g.edge ** 2 + g.lift ** 2).toBeCloseTo(1); }
  });
  it("rests before and after it moves", () => {
    expect(eased(0.2)).toBe(0);
    expect(eased(0.8)).toBe(1);
    expect(eased(0.5)).toBeCloseTo(0.5);
  });
});

describe("content", () => {
  it("says the same things in both languages", () => {
    for (const id of CHAPTERS) {
      const [fa, en] = [CONTENT.fa.chapters[id], CONTENT.en.chapters[id]] as [Chapter, Chapter];
      expect(fa.sections.map((s) => [s.text.length, s.list?.length ?? 0, s.code, s.after?.length ?? 0, !!s.note]), id).toEqual(en.sections.map((s) => [s.text.length, s.list?.length ?? 0, s.code, s.after?.length ?? 0, !!s.note]));
    }
    expect(CONTENT.fa.home.leaves.map((l: Leaf) => [l.text.length, l.states?.length ?? 0, !!l.shot])).toEqual(CONTENT.en.home.leaves.map((l) => [l.text.length, l.states?.length ?? 0, !!l.shot]));
    expect(shape(SCREEN_WORDS.fa)).toEqual(shape(SCREEN_WORDS.en));
  });
  it("fills five spreads, as the height in styles.css expects", () => expect(CONTENT.en.home.leaves).toHaveLength(10));
  it("shows only screenshots that exist, each with a description", () => {
    for (const c of Object.values(CONTENT)) for (const s of [...c.home.leaves, ...Object.values(c.chapters).flatMap((x) => x.sections)]) {
      if (!s.shot) continue;
      expect(existsSync(join(import.meta.dirname, "../public", s.shot.src)), s.shot.src).toBe(true);
      expect(s.shot.alt.length).toBeGreaterThan(20);
    }
  });
  it("uses Persian letters and no dashes in Persian text", () => {
    const text = JSON.stringify([CONTENT.fa, SCREEN_WORDS.fa]).replace("«ي»", "");
    expect(text).not.toMatch(/[يك—–]/);
  });
  it("gives every page its own address", () => expect(new Set(ROUTES.map((r) => pathOf(r))).size).toBe(ROUTES.length));
});
