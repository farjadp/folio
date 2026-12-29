import { describe, expect, it } from "vitest";
import cases from "../fixtures/notebooks-v1.json";
import { BackupError, byNotebookOrder, orderBetween, parseLibraryData, type Manifest } from "./index";

describe("shared notebook cases", () => {
  it.each(cases.between)("between $before and $after comes $expect", (c) => {
    expect(orderBetween(c.before ?? undefined, c.after ?? undefined)).toBe(c.expect);
  });
  it("puts pages in the same order everywhere", () => {
    expect([...cases.notebookPages].reverse().sort(byNotebookOrder).map((p) => p.id)).toEqual(cases.sorted);
  });
  it("takes a page between two others many times before a new numbering is needed", () => {
    let after = 2;
    let times = 0;
    for (let next = orderBetween(1, after); next !== null; next = orderBetween(1, after)) {
      after = next;
      times++;
    }
    expect(times).toBeGreaterThan(40);
  });
});

describe("backup with notebooks", () => {
  const manifest: Manifest = { format: "folio-backup", version: 1, exportedAt: "", dataSha256: "", files: [] };
  const empty = { books: [], positions: [], bookmarks: [], annotations: [], ink: [] };
  const { notebooks, notebookPages, notebookPlaces, notebookInk, notebookItems } = cases;
  const all = { notebooks, notebookPages, notebookPlaces, notebookInk, notebookItems };
  const read = (more: object) => parseLibraryData(JSON.stringify({ ...empty, ...more }), manifest);

  it("keeps notebooks, also with a colour and a paper it does not know, and makes no book of them", () => {
    const data = read(all);
    expect(data).toMatchObject(all);
    expect(data.books).toEqual([]);
    expect(data.sheets).toBeUndefined();
  });
  it("reads a backup from before notebooks", () => {
    expect(read({}).notebooks).toBeUndefined();
  });
  it("allows a place whose page is gone", () => {
    expect(() => read({ notebooks, notebookPlaces: [{ ...notebookPlaces[0], pageId: "gone" }] })).not.toThrow();
  });
  it.each([
    ["pages without their notebook", { notebookPages }],
    ["a place without its notebook", { notebookPlaces }],
    ["ink without its page", { notebooks, notebookInk }],
    ["ink on a page of another notebook", { ...all, notebookInk: [{ ...notebookInk[0], editionId: "n2" }] }],
    ["an item without its page", { notebooks, notebookItems }],
    ["something that is no list", { notebooks: "x" }],
    ["a page without an id", { notebooks, notebookPages: [{ notebookId: "n1" }] }],
    ["a picture whose name is no checksum", { ...all, notebookItems: [{ ...notebookItems[1], asset: { ...notebookItems[1]!.asset, sha256: "../../books" } }] }],
  ])("refuses %s", (_, more) => {
    expect(() => read(more)).toThrow(BackupError);
  });
});
