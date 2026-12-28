import type { Annotation, Book } from "./types";

export const EXPORT_VERSION = 1;

/** JSON strings are valid YAML scalars, so titles with quotes or colons stay safe. */
const yaml = (v: string) => JSON.stringify(v);
const quoteBlock = (s: string) => s.trim().split(/\r?\n/).map((l) => `> ${l}`.trimEnd()).join("\n");

export function notesToMarkdown(book: Book, notes: Annotation[]): string {
  const head = [
    "---",
    `schema_version: ${EXPORT_VERSION}`,
    `book_id: ${yaml(book.id)}`,
    `edition_id: ${yaml(book.edition.id)}`,
    `title: ${yaml(book.title)}`,
    `author: ${yaml(book.author)}`,
    "source: folio",
    "---",
    "",
    `# ${book.title}`,
    ...(book.author ? ["", book.author] : []),
  ];
  const body = notes.flatMap((n) => [
    "",
    `## ${n.place || "—"}`,
    ...(n.quote ? ["", quoteBlock(n.quote)] : []),
    ...(n.personalText ? ["", n.personalText.trim()] : []),
    "",
    `<!-- folio ${JSON.stringify({ id: n.id, createdAt: n.createdAt, locator: slimLocator(n) }).replaceAll("--", "\\u002d\\u002d")} -->`,
  ]);
  return [...head, ...body, ""].join("\n");
}

/** The quote is already in the visible text. */
function slimLocator(n: Annotation) {
  const { quote: _q, ...rest } = n.locator;
  return rest;
}

export function notesToJson(books: Book[], notes: Annotation[], now = new Date()): string {
  return JSON.stringify(
    {
      format: "folio-notes",
      schema_version: EXPORT_VERSION,
      exported_at: now.toISOString(),
      books: books.map(({ cover: _c, ...b }) => b),
      notes,
    },
    null,
    2,
  );
}

export function safeFileName(name: string): string {
  const clean = name.replace(/[\\/:*?"<>|\u0000-\u001f\u202a-\u202e\u2066-\u2069]/g, " ").replace(/\s+/g, " ").trim().replace(/^\.+/, "");
  return Array.from(clean).slice(0, 80).join("").trim() || "folio";
}
