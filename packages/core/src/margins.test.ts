import { describe, expect, it } from "vitest";
import cases from "../fixtures/margins-v1.json";
import { BackupError, joinMarginText, marginId, marginPage, parseLibraryData, type Book, type Manifest } from "./index";

describe("shared margin cases", () => {
  it.each(cases.page)("page $page has the margin of $margin", (c) => {
    expect(marginPage(c.page)).toBe(c.margin);
    expect(marginId("e1", c.page)).toBe(c.id);
  });
  it.each(cases.join)("joins $mine and $other", (c) => {
    expect(joinMarginText(c.mine, c.other)).toBe(c.expect);
    expect(joinMarginText(c.expect, c.other)).toBe(c.expect);
  });
});

describe("backup with margins", () => {
  const edition = { id: "e1", format: "pdf", fileName: "x", sha256: "a".repeat(64), sizeBytes: 1, importedAt: "" };
  const book = { id: "b", title: "", author: "", direction: "rtl", status: "reading", favorite: false, createdAt: "", updatedAt: "", edition } as Book;
  const manifest: Manifest = { format: "folio-backup", version: 1, exportedAt: "", dataSha256: "", files: [{ sha256: edition.sha256, sizeBytes: 1 }] };
  const old = { books: [book], positions: [], bookmarks: [], annotations: [], ink: [] };
  const read = (more: object) => parseLibraryData(JSON.stringify({ ...old, ...more }), manifest);

  it("keeps the ink of a margin apart from the ink of the pages", () => {
    const data = read({ sheets: cases.sheets, sheetInk: cases.sheetInk });
    expect(data.sheets).toEqual(cases.sheets);
    expect(data.sheetInk).toEqual(cases.sheetInk);
    expect(data.ink).toEqual([]);
    expect(cases.sheetInk.some((s) => "pageIndex" in s)).toBe(false);
  });
  it("reads a backup from before margins", () => {
    expect(read({}).sheets).toBeUndefined();
  });
  it("refuses ink without its sheet and sheets without their book", () => {
    expect(() => read({ sheetInk: cases.sheetInk })).toThrow(BackupError);
    expect(() => read({ sheets: "x" })).toThrow(BackupError);
    expect(() => read({ sheets: [{ ...cases.sheets[0], editionId: "other" }] })).toThrow(BackupError);
  });
});
