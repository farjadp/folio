import { describe, expect, it } from "vitest";
import contract from "../fixtures/contract-v1.json";
import {
  plainArabic, readingOrder,
  BackupError, bookTitle, fromDisplay, guessDirection, guessPdfDirection, makeTextAnchor, notesToMarkdown, parseLibraryData, parseManifest, rectFromDisplay,
  rectToDisplay, resolveTextAnchor, safeFileName, searchText, toDisplay, type Annotation, type Book, type NormPoint, type Rotation,
} from "./index";

const near = (a: readonly number[], b: readonly number[]) => a.forEach((v, i) => expect(v).toBeCloseTo(b[i]!, 10));

describe("shared contract cases", () => {
  it.each(contract.rotation)("rotates $rotation", (c) => {
    const r = c.rotation as Rotation;
    near(toDisplay(c.point as NormPoint, r), c.display);
    near(fromDisplay(c.display as NormPoint, r), c.point);
  });
  it.each(contract.search)("finds $query", (c) => {
    expect(searchText(c.text, c.query)[0]).toMatchObject({ start: c.start, end: c.end });
  });
  it.each(contract.anchor)("anchors in $text", (c) => {
    expect(resolveTextAnchor(c.text, c)).toMatchObject(c.expect);
  });
  it.each(contract.plain)("writes $expect in plain letters", (c) => {
    expect(plainArabic(c.text)).toBe(c.expect);
  });
  it.each(contract.title)("names $file", (c) => {
    expect(bookTitle(c.title, c.file)).toBe(c.expect);
  });
  it("exports the same Markdown everywhere", () => {
    expect(notesToMarkdown(contract.markdown.book as Book, contract.markdown.notes as Annotation[])).toBe(contract.markdown.expect);
  });
});

it("rects survive every rotation", () => {
  for (const r of [0, 90, 180, 270] as Rotation[]) near(rectFromDisplay(rectToDisplay([0.1, 0.2, 0.4, 0.05], r), r), [0.1, 0.2, 0.4, 0.05]);
});

it("re-anchors after text is inserted before the quote", () => {
  const text = "او گفت کتاب خوب است. من گفتم کتاب خوب است؟";
  const at = text.lastIndexOf("کتاب");
  const a = makeTextAnchor(text, at, at + 4);
  expect(resolveTextAnchor("پیش‌گفتار. " + text, a)).toMatchObject({ start: at + 11, status: "exact" });
});

describe("reading order of PDF text", () => {
  const read = (words: string[], eolAt = words.length - 1) =>
    readingOrder(words.map((str, i) => ({ str, x: i * 10, y: 0, height: 10, eol: i === eolAt }))).map((i) => words[i]).join("");
  it("turns a visually stored Persian line into words", () => {
    expect(plainArabic(read(["ﻞ", "ﺼ", "ﻓ"]))).toBe("فصل");
    expect(read(["1", "2", " ", "ل", "ص", "ف"])).toBe("فصل 12");
    expect(read(["دوباره", " ", "Being", " ", "and", " ", "کتاب"])).toBe("کتاب Being and دوباره");
  });
  it("leaves logically stored and English lines alone", () => {
    const stored = [["کتاب", 90], [" ", 80], ["خوب", 50]] as const;
    expect(readingOrder(stored.map(([str, x]) => ({ str, x, y: 0, height: 10, eol: false })))).toEqual([0, 1, 2]);
    expect(read(["The", " ", "word"])).toBe("The word");
    expect(read(["The", " ", "ب", "ا", " ", "word"])).toBe("The اب word");
  });
});

it("guesses direction by majority", () => {
  expect(guessDirection("نقد کتاب Being and Time از هایدگر، فیلسوف آلمانی قرن بیستم")).toBe("rtl");
  expect(guessDirection("The word کتاب means book in Persian")).toBe("ltr");
  expect(guessDirection("123")).toBe("ltr");
});

// The same cases as testPdfDirection in FolioKit.
it.each([
  ["", "تاریخ یک شهر", "scan0001.pdf", "rtl"],
  ["", "", "تاریخ یک شهر.pdf", "rtl"],
  ["", "Untitled scan by Some Scanner 2000", "تاریخ شهر.pdf", "rtl"],
  ["- 1 -", "تاریخ یک شهر", "scan.pdf", "rtl"],
  ["www.example.com www.example.com www.example.com www.example.com www.example.com ", "", "تاریخ.pdf", "rtl"],
  ["تاریخ", "History", "history.pdf", "rtl"],
  ["- 1 -", "A History", "a history.pdf", "ltr"],
  ["", "", "tarikh_shahr.pdf", "ltr"],
  ["Reading is a slow conversation. Reading is a slow conversation. Reading is a slow conversation. Reading is a slow conversation. Reading is a slow conversation. ", "کتاب", "کتاب.pdf", "ltr"],
])("guesses the direction of a PDF from %j, %j, %j: %s", (sample, title, fileName, expected) => {
  expect(guessPdfDirection(sample, title, fileName)).toBe(expected);
});

const book: Book = {
  id: "b", title: 'A "quoted": title', author: "نویسنده", direction: "rtl", status: "reading", favorite: false, createdAt: "", updatedAt: "",
  edition: { id: "e", format: "epub", fileName: "x", sha256: "a".repeat(64), sizeBytes: 1, importedAt: "" },
};
const note: Annotation = {
  id: "n", editionId: "e", type: "note", quote: "سطر یک\nسطر دو", personalText: "نظر من", color: "sun", place: "فصل ۱", forReview: false,
  revision: 1, createdAt: "", updatedAt: "",
  locator: { v: 1, kind: "epub", editionId: "e", href: "a--b.xhtml", start: 0, end: 1, quote: "x", prefix: "", suffix: "", progression: 0 },
};

it("keeps the author's words apart from the reader's in Markdown", () => {
  const md = notesToMarkdown(book, [note]);
  expect(md).toContain("> سطر یک\n> سطر دو\n\nنظر من");
  expect(md).toContain('title: "A \\"quoted\\": title"');
  expect(md.match(/<!--(.*?)-->/s)![1]).not.toContain("--");
});

it("makes safe file names", () => {
  expect(safeFileName("../a/b: ج")).toBe("a b ج");
  expect(safeFileName("???")).toBe("folio");
});

describe("backup", () => {
  const manifest = { format: "folio-backup", version: 1, exportedAt: "", dataSha256: "", files: [{ sha256: "a".repeat(64), sizeBytes: 1 }] };
  const data = { books: [book], positions: [], bookmarks: [], annotations: [note], ink: [] };
  const problem = (f: () => unknown) => {
    try { f(); } catch (e) { return (e as BackupError).problem; }
    return "none";
  };
  it("accepts good data", () => {
    const m = parseManifest(JSON.stringify(manifest));
    expect(parseLibraryData(JSON.stringify(data), m).annotations).toHaveLength(1);
  });
  it("refuses foreign, newer and damaged files", () => {
    const m = parseManifest(JSON.stringify(manifest));
    expect(problem(() => parseManifest("{}"))).toBe("notFolio");
    expect(problem(() => parseManifest(JSON.stringify({ ...manifest, version: 2 })))).toBe("newerVersion");
    expect(problem(() => parseManifest(JSON.stringify({ ...manifest, files: [{ sha256: "../x" }] })))).toBe("damaged");
    expect(problem(() => parseLibraryData(JSON.stringify({ ...data, books: [] }), m))).toBe("damaged");
    expect(problem(() => parseLibraryData(JSON.stringify(data), { ...m, files: [] }))).toBe("damaged");
  });
});
