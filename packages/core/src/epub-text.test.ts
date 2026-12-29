import { expect, test } from "vitest";
import fixture from "../fixtures/epub-text-v1.json";
import { makeTextAnchor, resolveTextAnchor } from "./locator";

// The iPad tests read the same file. If one side sees other text or other places, notes would move between devices.
test("places made by the web reader are found again and are whole records", () => {
  const odd = fixture.books.find((b) => b.name === "odd")!;
  expect(odd.chapters.length).toBeGreaterThan(10);
  for (const c of odd.chapters) {
    const text = (c as { text?: string }).text!;
    expect(text.length).toBe(c.length);
    for (const p of c.places) {
      expect(resolveTextAnchor(text, p)).toEqual({ start: p.start, end: p.end, status: "exact" });
      expect(makeTextAnchor(text, p.start, p.end)).toEqual(p);
    }
  }
});
