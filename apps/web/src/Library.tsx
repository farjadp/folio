import { normalizeForSearch, type Book, type BookStatus, type ReadingPosition } from "@folio/core";
import { useEffect, useMemo, useRef, useState } from "react";
import { openBook, openNote } from "./App";
import { bookData, db, deleteBook, editBook } from "./db";
import { BookError } from "./epub";
import { importBook, now } from "./books";
import { NoteBody } from "./Notes";
import { updateSettings, useSettings, type Settings } from "./settings";
import { hiddenSheets, isConnected, readSettled, useArrivals, useSync } from "./sync";
import { date, Dialog, fa, Icon, IconButton, percent, save, toast } from "./ui";

const REASONS: Record<BookError["reason"], string> = {
  drm: "این کتاب قفل DRM دارد. Folio قفل را دور نمی‌زند؛ نسخهٔ بدون قفل را وارد کن.",
  corrupt: "این فایل سالم نیست و باز نشد. چیزی ذخیره نشد.",
  tooLarge: "حجم بازشدهٔ این فایل غیرعادی است و برای امنیت باز نشد.",
  password: "این PDF رمز دارد. نسخهٔ بدون رمز را وارد کن.",
  engine: "موتور PDF در این مرورگر اجرا نشد. فایل تو مشکلی ندارد. مرورگر را به‌روز کن یا با Chrome امتحان کن.",
  unsupported: "فقط PDF و EPUB پشتیبانی می‌شود.",
};
export const bookErrorText = (reason: string) => REASONS[reason as BookError["reason"]] ?? REASONS.corrupt;
const STATUS: Record<BookStatus, string> = { reading: "در حال خواندن", later: "برای بعد", finished: "تمام‌شده" };
const SORTS: [Settings["sort"], string][] = [["recent", "آخرین خوانده‌شده"], ["title", "عنوان"], ["author", "نویسنده"], ["added", "تاریخ افزودن"]];
type Filter = "all" | "favorite" | BookStatus;

export function Cover({ book }: { book: Book }) {
  return book.cover ? (
    <img className="cover" src={book.cover} alt="" />
  ) : (
    <div className="cover plain" aria-hidden="true">
      <strong>{book.title}</strong>
    </div>
  );
}

export function Library() {
  const [books, setBooks] = useState<Book[]>();
  const [positions, setPositions] = useState(new Map<string, ReadingPosition>());
  const [counts, setCounts] = useState(new Map<string, number>());
  /** Files that are in this browser. Sync brings a book before its file. */
  const [files, setFiles] = useState<ReadonlySet<string>>();
  const { shelf, sort } = useSettings();
  const [filter, setFilter] = useState<Filter>("all");
  const [query, setQuery] = useState("");
  const [busy, setBusy] = useState("");
  const [dragging, setDragging] = useState(false);
  const [editing, setEditing] = useState<Book>();
  const [twins, setTwins] = useState<{ file: File; book: Book }[]>([]);
  const input = useRef<HTMLInputElement>(null);

  const refresh = async () => {
    const d = await db();
    const [positions, annotations, books, files] = await readSettled(() => Promise.all([d.getAll("positions"), d.getAll("annotations"), d.getAll("books"), d.getAllKeys("files")]));
    setPositions(new Map(positions.map((p) => [p.editionId, p])));
    const n = new Map<string, number>();
    for (const a of annotations) n.set(a.editionId, (n.get(a.editionId) ?? 0) + 1);
    setCounts(n);
    setFiles(new Set(files));
    setBooks(books);
  };
  useArrivals(() => void refresh().catch(() => undefined));
  useEffect(() => {
    refresh().catch(() => {
      setBooks([]);
      toast("مرورگر اجازهٔ ذخیره‌سازی نمی‌دهد. پنجرهٔ خصوصی را ببند یا دسترسی را باز کن.", { error: true });
    });
  }, []);

  const bring = async (files: Iterable<File>, keepSecondCopy = false) => {
    for (const file of files) {
      setBusy(file.name);
      try {
        const r = await importBook(file, keepSecondCopy);
        if (r.kind === "duplicate") setTwins((l) => [...l, { file, book: r.book }]);
        else toast(`«${r.book.title}» اضافه شد.`, { action: { label: "خواندن", run: () => openBook(r.book.id) } });
      } catch (e) {
        const full = (e as Error).name === "QuotaExceededError";
        toast(`${file.name}: ${full ? "فضای کافی نیست. کتاب ذخیره نشد." : bookErrorText(e instanceof BookError ? e.reason : "corrupt")}`, { error: true });
      }
    }
    setBusy("");
    // Ask once there is something worth protecting from automatic cleanup.
    void navigator.storage?.persist?.();
    await refresh();
  };

  const shown = useMemo(() => {
    const q = normalizeForSearch(query).text.trim();
    const last = (b: Book) => positions.get(b.edition.id)?.updatedAt ?? b.createdAt;
    return (books ?? [])
      .filter((b) => filter === "all" || (filter === "favorite" ? b.favorite : b.status === filter))
      .filter((b) => !q || normalizeForSearch(`${b.title} ${b.author}`).text.includes(q))
      .sort((a, b) => {
        if (sort === "recent") return last(b).localeCompare(last(a));
        if (sort === "added") return b.createdAt.localeCompare(a.createdAt);
        // Books with no author go last.
        return (sort === "author" && Number(!a.author) - Number(!b.author)) || a[sort].localeCompare(b[sort], "fa") || a.title.localeCompare(b.title, "fa");
      });
  }, [books, positions, filter, query, sort]);

  const resume = !query && filter === "all"
    ? shown.filter((b) => b.status === "reading" && positions.has(b.edition.id)).sort((a, b) => positions.get(b.edition.id)!.updatedAt.localeCompare(positions.get(a.edition.id)!.updatedAt))[0]
    : undefined;
  const at = resume && positions.get(resume.edition.id)!;
  const noted = (b: Book) => (counts.get(b.edition.id) ? `${fa(counts.get(b.edition.id)!)} یادداشت` : "");
  const picker = (
    <>
      <button type="button" className="primary" disabled={!!busy} onClick={() => input.current!.click()}>
        <Icon name="plus" /> {busy ? "در حال وارد کردن…" : "افزودن کتاب"}
      </button>
      <input ref={input} type="file" hidden multiple accept=".pdf,.epub,application/pdf,application/epub+zip" data-testid="import"
        onChange={(e) => { void bring([...e.target.files!]); e.target.value = ""; }} />
    </>
  );

  const twin = twins[0];
  return (
    <div
      className={dragging ? "library dragging" : "library"}
      onDragOver={(e) => { e.preventDefault(); setDragging(true); }}
      onDragLeave={(e) => !e.currentTarget.contains(e.relatedTarget as Node) && setDragging(false)}
      onDrop={(e) => { e.preventDefault(); setDragging(false); void bring([...e.dataTransfer.files]); }}
    >
      {twin && (
        <Dialog key={twins.length} title="این فایل تکراری است" onClose={() => setTwins((l) => l.slice(1))}>
          <p>«<bdi>{twin.book.title}</bdi>» قبلاً در کتابخانه هست. نسخهٔ دوم، یادداشت‌ها و جای خواندن جدای خودش را دارد.</p>
          <div className="row">
            <button type="button" className="primary" autoFocus onClick={() => openBook(twin.book.id)}>باز کردن همان کتاب</button>
            <button type="button" onClick={(e) => { e.currentTarget.closest("dialog")!.close(); void bring([twin.file], true); }}>نگه داشتن نسخهٔ دوم</button>
          </div>
        </Dialog>
      )}
      {books && !books.length ? (
        <section className="empty">
          <img src="./favicon.svg" alt="" width="96" height="96" />
          <h1>اولین کتابت را بیاور</h1>
          <p>فایل PDF یا EPUB خودت را انتخاب کن یا همین‌جا رها کن. کتاب و یادداشت‌ها روی همین دستگاه می‌مانند.</p>
          {picker}
        </section>
      ) : books && (
        <>
          <header className="page-head">
            <h1>کتابخانهٔ تو</h1>
            <span className="muted">{fa(books.length)} کتاب</span>
            <input type="search" placeholder="جستجوی عنوان یا نویسنده" aria-label="جستجو در کتابخانه" value={query} onChange={(e) => setQuery(e.target.value)} />
            {picker}
          </header>
          {resume && at && (
            <section className="resume">
              <Cover book={resume} />
              <div>
                <p className="kicker">ادامهٔ خواندن</p>
                <h2><bdi>{resume.title}</bdi></h2>
                <p className="muted"><bdi>{resume.author}</bdi></p>
                <p className="muted"><bdi>{at.label}</bdi></p>
              </div>
              <div className="progress">
                <span>{percent(at.progress)} خوانده شده</span>
                <span className="track" aria-hidden="true"><i style={{ width: `${at.progress * 100}%` }} /></span>
                <span className="muted">{noted(resume)}</span>
              </div>
              <button type="button" className="primary" onClick={() => openBook(resume.id)}><Icon name="reading" /> ادامه بده</button>
            </section>
          )}
          <div className="shelves">
            <div className="chips filters" role="group" aria-label="فیلتر">
              {([["all", "همه"], ["reading", STATUS.reading], ["later", STATUS.later], ["finished", STATUS.finished], ["favorite", "برگزیده‌ها"]] as [Filter, string][]).map(([k, name]) => (
                <button key={k} type="button" aria-pressed={filter === k} onClick={() => setFilter(k)}>{name}</button>
              ))}
            </div>
            <select aria-label="ترتیب" value={sort} onChange={(e) => updateSettings({ sort: e.target.value as typeof sort })}>
              {SORTS.map(([k, name]) => <option key={k} value={k}>{name}</option>)}
            </select>
            <div className="pair" role="group" aria-label="شکل نمایش">
              <IconButton icon="grid" label="قفسه" active={shelf === "grid"} onClick={() => updateSettings({ shelf: "grid" })} />
              <IconButton icon="list" label="فهرست" active={shelf === "list"} onClick={() => updateSettings({ shelf: "list" })} />
            </div>
          </div>
          <ul className={`shelf ${shelf}`}>
            {shown.map((b) => {
              const p = positions.get(b.edition.id);
              return (
                <li key={b.id}>
                  <button type="button" className="book" onClick={() => openBook(b.id)} aria-label={`خواندن ${b.title}`}>
                    <span className="stand"><Cover book={b} />{b.favorite && <span className="fav"><Icon name="star" fill /><span className="sr">برگزیده</span></span>}</span>
                    <strong dir="auto">{b.title}</strong>
                    <span className="by" dir="auto">{b.author}</span>
                    {p ? <span className="track" aria-hidden="true"><i style={{ width: `${p.progress * 100}%` }} /></span> : <span className="track none" />}
                    <small>{[b.edition.format.toUpperCase(), p ? percent(p.progress) : "شروع نشده", noted(b), files && !files.has(b.edition.sha256) && "هنوز دانلود نشده"].filter((x) => typeof x === "string" && x).map((x, i) => <span key={String(x)}>{i > 0 && "، "}<bdi>{x}</bdi></span>)}</small>
                  </button>
                  <IconButton icon="info" label={`مشخصات ${b.title}`} onClick={() => setEditing(b)} />
                </li>
              );
            })}
          </ul>
          {!shown.length && <p className="muted center">کتابی با این مشخصات نیست.</p>}
        </>
      )}
      {editing && <Details book={editing} position={positions.get(editing.edition.id)} onClose={() => { setEditing(undefined); void refresh(); }} />}
    </div>
  );
}

function Details({ book, position, onClose }: { book: Book; position?: ReadingPosition; onClose: () => void }) {
  const status = useSync();
  const connected = isConnected(status);
  const [b, setB] = useState(book);
  const [losing, setLosing] = useState<number>();
  const [sheets, setSheets] = useState(0);
  const [data, setData] = useState<Awaited<ReturnType<typeof bookData>>>();
  useEffect(() => void bookData(book.edition.id).then(setData, () => undefined), [book]);
  const latest = [...(data?.annotations ?? [])].sort((a, b) => b.updatedAt.localeCompare(a.updatedAt)).slice(0, 3);
  const change = (patch: Partial<Book>) => {
    const part = { ...patch, updatedAt: now() };
    setB({ ...b, ...part });
    void save(() => editBook(b.id, part), "تغییر ذخیره نشد.");
  };
  return (
    <Dialog title="مشخصات کتاب" onClose={onClose} wide>
      <div className="record">
      <aside>
        <Cover book={b} />
        <div className="progress">
          <span>{position ? `${percent(position.progress)} خوانده شده` : "شروع نشده"}</span>
          <span className="track" aria-hidden="true"><i style={{ width: `${(position?.progress ?? 0) * 100}%` }} /></span>
        </div>
        <button type="button" className="primary" onClick={() => openBook(b.id)}><Icon name="reading" /> {position ? "ادامه بده" : "شروع خواندن"}</button>
        {data && <p className="muted">{fa(data.annotations.length)} یادداشت و هایلایت، {fa(data.bookmarks.length)} نشانه، {fa(data.ink.length)} خط قلم</p>}
      </aside>
      <div>
      <label>عنوان<input dir="auto" value={b.title} onChange={(e) => change({ title: e.target.value })} /></label>
      <label>نویسنده<input dir="auto" value={b.author} onChange={(e) => change({ author: e.target.value })} /></label>
      <label>وضعیت
        <select value={b.status} onChange={(e) => change({ status: e.target.value as BookStatus })}>
          {Object.entries(STATUS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
      </label>
      <label>جهت ورق زدن
        <select value={b.direction} onChange={(e) => change({ direction: e.target.value as Book["direction"] })}>
          <option value="rtl">راست به چپ</option>
          <option value="ltr">چپ به راست</option>
        </select>
      </label>
      <label className="check"><input type="checkbox" checked={b.favorite} onChange={(e) => change({ favorite: e.target.checked })} /> برگزیده</label>
      {!!latest.length && (
        <>
          <h3>آخرین یادداشت‌ها</h3>
          <ul className="latest">{latest.map((a) => <li key={a.id}><button type="button" onClick={() => openNote(b.id, a)}><NoteBody a={a} /></button></li>)}</ul>
        </>
      )}
      <p className="muted"><bdi>{b.edition.fileName}</bdi>، {fa(Math.round(b.edition.sizeBytes / 10485.76) / 100)} مگابایت، {date(b.edition.importedAt)}</p>
      {losing === undefined ? (
        <button type="button" className="danger" onClick={async () => {
          const d = await bookData(b.edition.id);
          setSheets(await hiddenSheets(b.edition.id));
          setLosing(d.annotations.length + d.ink.length + d.bookmarks.length);
        }}><Icon name="trash" /> حذف کتاب</button>
      ) : (
        <div className="confirm" role="alert">
          <p>{losing ? `کتاب با ${fa(losing)} یادداشت، نشانه و خط قلم برای همیشه حذف می‌شود.` : "کتاب از این دستگاه حذف می‌شود."}{sheets > 0 && ` ${fa(sheets)} برگ حاشیه از آیپد هم حذف می‌شود که این‌جا دیده نمی‌شود.`}{connected && " از دستگاه‌های دیگرت هم حذف می‌شود."}</p>
          <button type="button" className="danger" onClick={async () => { if (await save(() => deleteBook(b), "کتاب حذف نشد.")) onClose(); }}>حذف برای همیشه</button>
          <button type="button" onClick={() => setLosing(undefined)}>نگه دار</button>
        </div>
      )}
      </div>
      </div>
    </Dialog>
  );
}
