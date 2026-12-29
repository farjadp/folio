import { normalizeForSearch, notesToJson, notesToMarkdown, safeFileName, type Annotation, type Book } from "@folio/core";
import { useEffect, useMemo, useState } from "react";
import { openNote } from "./App";
import { db } from "./db";
import { readSettled, useArrivals } from "./sync";
import { date, download, fa } from "./ui";

/** Reading order inside a book. */
export function byPlace(a: Annotation, b: Annotation) {
  const [p, q] = [a.locator, b.locator];
  if (p.kind === "pdf" && q.kind === "pdf") return p.pageIndex - q.pageIndex || (p.rects?.[0]?.[1] ?? 0) - (q.rects?.[0]?.[1] ?? 0);
  if (p.kind === "epub" && q.kind === "epub" && p.href === q.href) return p.start - q.start;
  return a.createdAt.localeCompare(b.createdAt);
}

const KIND: Record<Annotation["type"], string> = { highlight: "هایلایت", underline: "زیرخط", note: "یادداشت" };

export function NoteBody({ a }: { a: Annotation }) {
  return (
    <>
      <p className="kind muted"><i className={`dot ${a.color}`} /><bdi>{a.place}</bdi>{a.forReview && <span>برای مرور</span>}</p>
      <blockquote className="quote" dir="auto">{a.quote}</blockquote>
      {a.conflictOf && <p className="warn">این یادداشت روی دو دستگاه با هم عوض شده بود. هر دو نسخه مانده‌اند؛ هر کدام را نمی‌خواهی حذف کن.</p>}
      {a.personalText && <p className="mine" dir="auto">{a.personalText}</p>}
    </>
  );
}

export function Notes() {
  const [books, setBooks] = useState<Book[]>([]);
  const [notes, setNotes] = useState<Annotation[]>();
  const [query, setQuery] = useState("");
  const [bookId, setBookId] = useState("");
  const [kind, setKind] = useState<"all" | "note" | "review">("all");
  const load = () =>
    void readSettled(async () => {
      const d = await db();
      return Promise.all([d.getAll("books"), d.getAll("annotations")]);
    }).then(([books, notes]) => {
      setBooks(books);
      setNotes(notes);
    }, () => undefined);
  useEffect(load, []);
  useArrivals(load);

  const groups = useMemo(() => {
    const q = normalizeForSearch(query).text.trim();
    return books
      .filter((b) => !bookId || b.id === bookId)
      .map((book) => ({
        book,
        notes: (notes ?? [])
          .filter((n) => n.editionId === book.edition.id)
          .filter((n) => kind === "all" || (kind === "note" ? n.personalText : n.forReview))
          .filter((n) => !q || normalizeForSearch(`${n.quote} ${n.personalText} ${n.place}`).text.includes(q))
          .sort(byPlace),
      }))
      .filter((g) => g.notes.length);
  }, [books, notes, query, bookId, kind]);
  const count = groups.reduce((s, g) => s + g.notes.length, 0);

  if (notes && !notes.length)
    return (
      <section className="empty">
        <h1>هنوز یادداشتی نیست</h1>
        <p>وقت خواندن، متنی را انتخاب کن و هایلایت یا یادداشت بساز. همه این‌جا جمع می‌شوند.</p>
        <a className="primary" href="#/">برو به کتابخانه</a>
      </section>
    );
  return (
    <section className="notes">
      <header className="page-head">
        <h1>یادداشت‌ها</h1>
        <span className="muted" role="status">{fa(count)} مورد</span>
        <input type="search" aria-label="جستجو در یادداشت‌ها" placeholder="جستجو در نقل‌قول‌ها و نوشته‌های خودت" value={query} onChange={(e) => setQuery(e.target.value)} />
        <select aria-label="کتاب" value={bookId} onChange={(e) => setBookId(e.target.value)}>
          <option value="">همهٔ کتاب‌ها</option>
          {books.map((b) => <option key={b.id} value={b.id}>{b.title}</option>)}
        </select>
        <select aria-label="نوع" value={kind} onChange={(e) => setKind(e.target.value as typeof kind)}>
          <option value="all">همه</option>
          <option value="note">با نوشتهٔ من</option>
          <option value="review">برای مرور</option>
        </select>
        <button type="button" disabled={!count} onClick={() => download(new Blob([notesToJson(groups.map((g) => g.book), groups.flatMap((g) => g.notes))], { type: "application/json" }), "folio-notes.json")}>خروجی JSON</button>
      </header>
      {groups.map(({ book, notes: list }) => (
        <section key={book.id} className="note-group">
          <header>
            <h2><bdi>{book.title}</bdi></h2>
            <button type="button" onClick={() => download(new Blob([notesToMarkdown(book, list)], { type: "text/markdown" }), `${safeFileName(book.title)}.md`)}>خروجی Markdown</button>
          </header>
          <ul>
            {list.map((a) => (
              <li key={a.id}>
                <NoteBody a={a} />
                <footer>
                  <span className="muted">{KIND[a.type]}، {date(a.createdAt)}</span>
                  <button type="button" onClick={() => openNote(book.id, a)}>برو به صفحه</button>
                </footer>
              </li>
            ))}
          </ul>
        </section>
      ))}
    </section>
  );
}
