import type { Annotation, AnnotationColor, Book, Bookmark, InkStroke, Locator, ReadingPosition } from "@folio/core";
import { lazy, Suspense, useEffect, useEffectEvent, useRef, useState } from "react";
import { bookData, db, put, remove, saveNote } from "./db";
import type { TocItem } from "./epub";
import { EpubView } from "./EpubView";
import { bookErrorText } from "./Library";
import { newId, now } from "./books";
import { byPlace, NoteBody } from "./Notes";
import { COLORS, ThemePicker, TintSwitch } from "./Preferences";
import { SERVER_WORDS } from "./serverWords";
import { currentSettings, updateSettings, useSettings } from "./settings";
import { fetchFile, isConnected, problemOf, readSettled, sync, useArrivals } from "./sync";
import { clearToasts, date, Dialog, fa, Icon, IconButton, percent, save, toast } from "./ui";
import type { Hit, Position, Selected, ViewHandle, ViewProps } from "./view";

const PdfView = lazy(() => import("./PdfView").then((m) => ({ default: m.PdfView })));

interface Loaded {
  book: Book;
  file: Uint8Array;
  start?: Locator;
}
type Panel = "toc" | "search" | "notes" | "type";

const sameSpot = (a: Locator, b: Locator) =>
  a.kind === "pdf" && b.kind === "pdf" ? a.pageIndex === b.pageIndex : a.kind === "epub" && b.kind === "epub" && a.href === b.href && a.start === b.start;

export function Reader({ bookId, jump }: { bookId: string; jump?: Locator }) {
  const [loaded, setLoaded] = useState<Loaded>();
  const [error, setError] = useState("");
  /** Share of the file that has arrived, while it is fetched from the owner's server. */
  const [coming, setComing] = useState<number>();
  /** The file did not come; pressing again may help. */
  const [missing, setMissing] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const [toc, setToc] = useState<TocItem[]>([]);
  const [annotations, setAnnotations] = useState<Annotation[]>([]);
  const [bookmarks, setBookmarks] = useState<Bookmark[]>([]);
  const [ink, setInk] = useState<InkStroke[]>([]);
  const [position, setPosition] = useState<Position>();
  const [selected, setSelected] = useState<Selected | null>(null);
  const [panel, setPanel] = useState<Panel | undefined>(() => (innerWidth >= 1280 && currentSettings().marginOpen ? "notes" : undefined));
  const [editing, setEditing] = useState<string>();
  const [lost, setLost] = useState<string[]>([]);
  /** Full screen: the page alone. One tap shows or hides the tools. */
  const [full, setFull] = useState(false);
  const [bars, setBars] = useState(false);
  /** The ink bar of a PDF is open. */
  const [writing, setWriting] = useState(false);
  const settings = useSettings();
  const view = useRef<ViewHandle>(null);
  const stage = useRef<HTMLDivElement>(null);

  /** The reading place that this screen knows: where the reader is, and how new the stored place is. */
  const place = useRef<{ spot?: Locator; at: string; first: boolean }>({ at: "", first: true });
  useEffect(() => {
    let gone = false;
    setError("");
    setMissing(false);
    void (async () => {
      const d = await db();
      const book = await d.get("books", bookId);
      if (!book) return setError("این کتاب روی این دستگاه نیست.");
      let file = await d.get("files", book.edition.sha256);
      if (!file) {
        try {
          setComing(0);
          await fetchFile(book.edition, (share) => !gone && setComing(share));
          file = await d.get("files", book.edition.sha256);
        } catch (e) {
          if (gone) return;
          setMissing(true);
          return setError(`فایل این کتاب هنوز در این مرورگر نیست. ${SERVER_WORDS.fa.problems[problemOf(e)]}`);
        } finally {
          if (!gone) setComing(undefined);
        }
      }
      if (!file) return setError("این کتاب روی این دستگاه نیست.");
      const data = await bookData(book.edition.id);
      const bytes = new Uint8Array(await file.arrayBuffer());
      if (gone) return;
      place.current = { spot: data.position?.locator, at: data.position?.updatedAt ?? "", first: true };
      setAnnotations(data.annotations);
      setBookmarks(data.bookmarks);
      setInk(data.ink);
      setLoaded({ book, file: bytes, start: jump ?? data.position?.locator });
    })().catch(() => setError("کتاب باز نشد. صفحه را دوباره باز کن."));
    return () => void (gone = true);
  }, [bookId, attempt]);

  useArrivals(() => {
    if (!loaded) return;
    void readSettled(async () => ({ book: await (await db()).get("books", bookId), ...(await bookData(loaded.book.edition.id)) })).then((d) => {
      if (!d.book) return setError("این کتاب روی دستگاه دیگری حذف شد.");
      setAnnotations(d.annotations);
      setBookmarks(d.bookmarks);
      setInk(d.ink);
      const p = d.position;
      if (!p || p.updatedAt <= place.current.at) return;
      place.current.at = p.updatedAt;
      // Never moves the page by itself: someone may be reading it.
      if (!position || !sameSpot(p.locator, position.locator))
        toast(`روی دستگاه دیگری تا ${p.label} خوانده‌ای.`, { action: { label: "برو آن‌جا", run: () => view.current?.goTo(p.locator) } });
    }, () => undefined);
  });

  // From the notes screen: show exactly which text it was.
  useEffect(() => {
    if (!position || !jump) return;
    const t = setTimeout(() => view.current?.goTo(jump, true), 50);
    return () => clearTimeout(t);
  }, [!!position]);

  const onPosition = (p: Position) => {
    setPosition(p);
    if (!loaded) return;
    const known = place.current;
    // Opening a book is not reading on. Saved as new, it would undo the progress that another device has yet to send.
    const still = (known.first && !jump) || (!!known.spot && sameSpot(known.spot, p.locator));
    known.first = false;
    known.spot = p.locator;
    if (still && sync && isConnected(sync.status)) return;
    const row: ReadingPosition = { ...p, editionId: loaded.book.edition.id, updatedAt: now() };
    known.at = row.updatedAt;
    void save(() => put("positions", row), "جای خواندن ذخیره نشد. فضای دستگاه را بررسی کن.");
  };

  const store = (a: Annotation) => {
    setAnnotations((l) => [...l.filter((x) => x.id !== a.id), a]);
    void save(() => put("annotations", a));
  };
  const edited = (next: Annotation, seen: Annotation) => {
    setAnnotations((l) => [...l.filter((x) => x.id !== next.id), next]);
    const copy = newId();
    void save(async () => {
      const other = await saveNote(next, seen, copy);
      if (other) setAnnotations((l) => [...l.filter((x) => x.id !== other.id), other]);
    });
  };
  const annotate = (type: Annotation["type"], color: AnnotationColor = settings.markColor) => {
    if (!selected || !loaded) return;
    const at = now();
    const a: Annotation = {
      id: newId(), editionId: loaded.book.edition.id, type, locator: selected.locator, quote: selected.quote, personalText: "", color,
      place: selected.place, forReview: false, revision: 1, createdAt: at, updatedAt: at,
    };
    store(a);
    if (type === "highlight") updateSettings({ markColor: color });
    view.current?.clearSelection();
    setSelected(null);
    if (type === "note") setEditing(a.id);
  };
  const erase = (a: Annotation) => {
    setAnnotations((l) => l.filter((x) => x.id !== a.id));
    void save(() => remove("annotations", a.id), "یادداشت حذف نشد.");
    toast("یادداشت حذف شد.", { action: { label: "برگرداندن", run: () => store(a) } });
  };

  const marked = position && bookmarks.find((b) => sameSpot(b.locator, position.locator));
  const toggleBookmark = () => {
    if (!position || !loaded) return;
    if (marked) {
      setBookmarks((l) => l.filter((b) => b !== marked));
      void save(() => remove("bookmarks", marked.id), "نشانه حذف نشد.");
    } else {
      const b: Bookmark = { id: newId(), editionId: loaded.book.edition.id, locator: position.locator, label: position.label, createdAt: now() };
      setBookmarks((l) => [...l, b]);
      void save(() => put("bookmarks", b), "نشانه ذخیره نشد. فضای دستگاه را بررسی کن.");
    }
  };

  const enterFull = () => {
    setFull(true);
    setBars(false);
    setPanel(undefined);
    // iPhone has no full screen for pages; hiding the tools still works there.
    void document.documentElement.requestFullscreen?.().catch(() => undefined);
    toast("برای دیدن یا پنهان کردن ابزارها، یک بار روی صفحه بزن.");
  };
  const leaveFull = () => {
    setFull(false);
    if (document.fullscreenElement) void document.exitFullscreen().catch(() => undefined);
  };
  useEffect(() => {
    const f = () => !document.fullscreenElement && setFull(false);
    document.addEventListener("fullscreenchange", f);
    return () => {
      document.removeEventListener("fullscreenchange", f);
      if (document.fullscreenElement) void document.exitFullscreen().catch(() => undefined);
    };
  }, []);
  const pointer = useRef("");
  const tap = (e: React.MouseEvent) => {
    const el = e.target as Element;
    // Links, notes, buttons, selected text and the pen keep their own meaning.
    if (!full || e.defaultPrevented || el.closest("button, .pdf-tools") || !getSelection()?.isCollapsed) return;
    // A finger never writes, so it can always bring the tools back.
    if (pointer.current !== "touch" && el.closest(pointer.current === "pen" ? ".sheet" : ".sheet:not([data-tool='none'])")) return;
    clearToasts();
    setBars((b) => !b);
  };

  const rtl = loaded?.book.direction === "rtl";
  const keys = useEffectEvent((e: KeyboardEvent) => {
    if ((e.target as Element).closest("input, textarea, select, dialog") || e.ctrlKey || e.metaKey || e.altKey) return;
    const v = view.current;
    if (e.key === "ArrowLeft") rtl ? v?.next() : v?.prev();
    else if (e.key === "ArrowRight") rtl ? v?.prev() : v?.next();
    else if (e.key === "PageDown" || (e.key === " " && !(e.target as Element).closest("button"))) v?.next();
    else if (e.key === "PageUp") v?.prev();
    else if (e.key === "Escape") panel ? setPanel(undefined) : leaveFull();
    else return;
    e.preventDefault();
  });
  useEffect(() => {
    const f = (e: KeyboardEvent) => keys(e);
    addEventListener("keydown", f);
    return () => removeEventListener("keydown", f);
  }, []);

  // Swipe turns the page, but not while text is selected, two fingers are down, or the page can scroll sideways.
  const touch = useRef<{ x: number; y: number; t: number }>(undefined);
  const touchStart = (e: React.TouchEvent) => {
    const t = e.touches[0]!;
    const scroll = (e.target as Element).closest(".pdf-scroll");
    const blocked = e.touches.length > 1 || (t as unknown as { touchType?: string }).touchType === "stylus" || (scroll && scroll.scrollWidth > scroll.clientWidth + 2);
    touch.current = blocked ? undefined : { x: t.clientX, y: t.clientY, t: e.timeStamp };
  };
  const touchEnd = (e: React.TouchEvent) => {
    const from = touch.current;
    touch.current = undefined;
    if (!from || !getSelection()?.isCollapsed) return;
    const dx = e.changedTouches[0]!.clientX - from.x;
    if (Math.abs(dx) < 50 || Math.abs(dx) < 2 * Math.abs(e.changedTouches[0]!.clientY - from.y) || e.timeStamp - from.t > 700) return;
    if (dx < 0 === rtl) view.current?.prev();
    else view.current?.next();
  };

  if (error || !loaded)
    return (
      <div className="reader-message">
        <p role={error ? "alert" : "status"}>{error || (coming === undefined ? "در حال باز کردن کتاب…" : `در حال گرفتن کتاب از سرور خودت… ${percent(coming)}`)}</p>
        {missing && <button type="button" onClick={() => setAttempt(attempt + 1)}>تلاش دوباره</button>}
        <a href="#/">برگشت به کتابخانه</a>
      </div>
    );

  const { book, file, start } = loaded;
  const shared: ViewProps = {
    ref: view, book, file, start, annotations, settings, onPosition, onReady: setToc, onError: (r) => setError(bookErrorText(r)),
    onSelect: setSelected, onOpenAnnotation: setEditing, onUnresolved: setLost,
  };
  const go = (act: (v: ViewHandle) => void) => {
    if (view.current) act(view.current);
    if (innerWidth < 900) setPanel(undefined);
  };
  const note = annotations.find((a) => a.id === editing);
  const toggle = (p: Panel) => {
    const next = panel === p ? undefined : p;
    setPanel(next);
    // Remember only what the reader did with the notes margin itself.
    if (p === "notes") updateSettings({ marginOpen: !!next });
  };

  return (
    <div className={`reader${full ? " full" : ""}${full && !bars ? " bare" : ""}`}>
      <header className="reader-bar">
        <a className="icon-btn" href="#/" aria-label="برگشت به کتابخانه" title="برگشت به کتابخانه"><Icon name="back" /></a>
        <h1 className="title"><bdi>{book.title}</bdi>{book.author && <small className="muted"><bdi>{book.author}</bdi></small>}</h1>
        <span className="page-label muted"><bdi>{position?.label}</bdi></span>
        <IconButton icon="bookmark" label={marked ? "برداشتن نشانه" : "نشانه‌گذاری این صفحه"} fill={!!marked} onClick={toggleBookmark} />
        <IconButton icon="list" label="فهرست" active={panel === "toc"} onClick={() => toggle("toc")} />
        <IconButton icon="search" label="جستجو در کتاب" active={panel === "search"} onClick={() => toggle("search")} />
        <IconButton icon="notes" label="یادداشت‌ها" active={panel === "notes"} onClick={() => toggle("notes")} />
        {book.edition.format === "pdf" && <IconButton icon="pen" label="نوشتن با قلم" active={writing} onClick={() => setWriting(!writing)} />}
        <IconButton icon="type" label="ظاهر" active={panel === "type"} onClick={() => toggle("type")} />
        <IconButton icon={full ? "shrink" : "expand"} label={full ? "خروج از تمرکز" : "تمرکز"} onClick={full ? leaveFull : enterFull} />
      </header>
      <div className="reader-body">
        <div className="stage" ref={stage} onTouchStart={touchStart} onTouchEnd={touchEnd} onClick={tap} onPointerDownCapture={(e) => (pointer.current = e.pointerType)}>
          <button type="button" className="turn" aria-label={rtl ? "صفحهٔ قبل" : "صفحهٔ بعد"} onClick={() => (rtl ? view.current?.prev() : view.current?.next())}><span><Icon name="right" /></span></button>
          {book.edition.format === "epub"
            ? <EpubView {...shared} />
            : <Suspense fallback={<p className="center" role="status">در حال باز کردن کتاب…</p>}><PdfView {...shared} ink={ink} onInk={setInk} writing={writing} onWriting={setWriting} /></Suspense>}
          <button type="button" className="turn" aria-label={rtl ? "صفحهٔ بعد" : "صفحهٔ قبل"} onClick={() => (rtl ? view.current?.next() : view.current?.prev())}><span><Icon name="left" /></span></button>
        </div>
        {panel && (
          <aside className={`panel ${panel}`} aria-label="پنل کتاب">
            <IconButton icon="close" label="بستن پنل" onClick={() => toggle(panel)} />
            {panel === "toc" && (
              <>
                <h2>فهرست</h2>
                {toc.length ? (
                  <ul className="links">{toc.map((t, i) => <li key={i}><button type="button" dir="auto" style={{ paddingInlineStart: 12 + t.depth * 16 }} onClick={() => go((v) => v.goToTarget(t.target))}>{t.label}</button></li>)}</ul>
                ) : <p className="muted">این کتاب فهرست ندارد.</p>}
                <h2>نشانه‌ها</h2>
                {bookmarks.length ? (
                  <ul className="links">{bookmarks.map((b) => <li key={b.id}><button type="button" onClick={() => go((v) => v.goTo(b.locator))}><bdi>{b.label}</bdi> <small className="muted">{date(b.createdAt)}</small></button></li>)}</ul>
                ) : <p className="muted">هنوز نشانه‌ای نگذاشته‌ای.</p>}
              </>
            )}
            {panel === "search" && <SearchPanel view={view} onGo={(h) => go((v) => v.goTo(h.locator, true))} />}
            {panel === "notes" && (
              <>
                <h2>یادداشت‌ها</h2>
                {!annotations.length && <p className="muted">متنی را انتخاب کن تا هایلایت یا یادداشت بسازی.</p>}
                <ul className="note-list">
                  {[...annotations].sort(byPlace).map((a) => (
                    <li key={a.id}>
                      <NoteBody a={a} />
                      {lost.includes(a.id) && <p className="warn">جای دقیق این یادداشت در متن پیدا نشد. متن آن سالم است.</p>}
                      <footer>
                        <button type="button" onClick={() => go((v) => v.goTo(a.locator, true))}>برو به صفحه</button>
                        <button type="button" onClick={() => setEditing(a.id)}>ویرایش</button>
                      </footer>
                    </li>
                  ))}
                </ul>
              </>
            )}
            {panel === "type" && (
              <>
                <h2>ظاهر</h2>
                <ThemePicker />
                {book.edition.format === "epub" ? (
                  <>
                    <div className="stepper"><span>اندازهٔ متن</span>
                      <IconButton icon="minus" label="متن کوچک‌تر" disabled={settings.fontSize <= 14} onClick={() => updateSettings({ fontSize: settings.fontSize - 2 })} />
                      <output>{fa(settings.fontSize)}</output>
                      <IconButton icon="plus" label="متن بزرگ‌تر" disabled={settings.fontSize >= 40} onClick={() => updateSettings({ fontSize: settings.fontSize + 2 })} />
                    </div>
                    <label>فاصلهٔ خط‌ها
                      <select value={settings.lineHeight} onChange={(e) => updateSettings({ lineHeight: Number(e.target.value) })}>
                        <option value={0}>مثل کتاب</option><option value={1.6}>جمع</option><option value={1.9}>معمولی</option><option value={2.3}>باز</option>
                      </select>
                    </label>
                    <label>حاشیهٔ صفحه
                      <select value={settings.margin} onChange={(e) => updateSettings({ margin: e.target.value as typeof settings.margin })}>
                        <option value="narrow">باریک</option><option value="normal">معمولی</option><option value="wide">باز</option>
                      </select>
                    </label>
                    <label className="check"><input type="checkbox" checked={settings.pages === "single"} onChange={(e) => updateSettings({ pages: e.target.checked ? "single" : "auto" })} /> تک‌صفحه‌ای</label>
                    <label>قلم
                      <select value={settings.font} onChange={(e) => updateSettings({ font: e.target.value as typeof settings.font })}>
                        <option value="book">قلم کتاب</option><option value="vazirmatn">وزیرمتن</option><option value="amiri">امیری</option><option value="serif">Crimson Pro</option>
                      </select>
                    </label>
                  </>
                ) : (
                  <>
                    <TintSwitch />
                    <p className="muted">حروف داخل PDF را ناشر ثابت کرده است؛ برای بزرگ دیدن از دکمه‌های زیر صفحه استفاده کن.</p>
                  </>
                )}
                <label className="check"><input type="checkbox" checked={settings.hideNotes} onChange={(e) => updateSettings({ hideNotes: e.target.checked })} /> پنهان کردن یادداشت‌ها و خط قلم</label>
              </>
            )}
          </aside>
        )}
        {!panel && !full && (
          <button type="button" className="margin-tab" onClick={() => toggle("notes")}>
            <Icon name="right" /><span>حاشیه{annotations.length > 0 && ` (${fa(annotations.length)})`}</span>
          </button>
        )}
      </div>
      <footer className="reader-foot">
        <span><bdi>{position?.label}</bdi></span>
        <input type="range" min={0} max={1000} aria-label="جای خواندن" dir={book.direction} value={Math.round((position?.progress ?? 0) * 1000)} aria-valuetext={percent(position?.progress ?? 0)}
          onChange={(e) => view.current?.goToProgress(Number(e.target.value) / 1000)} />
        <span>{percent(position?.progress ?? 0)}</span>
      </footer>
      {selected && (
        <div className="selection-bar" role="toolbar" aria-label="متن انتخاب‌شده" onPointerDown={(e) => e.preventDefault()}
          style={{ left: Math.max(170, Math.min(innerWidth - 170, selected.x)), top: selected.top > 130 ? selected.top - 60 : Math.min(innerHeight - 70, selected.bottom + 14) }}>
          {COLORS.map(([c, name]) => <button key={c} type="button" className={`swatch ${c}`} aria-label={`هایلایت ${name}`} title={`هایلایت ${name}`} aria-pressed={c === settings.markColor} onClick={() => annotate("highlight", c)} />)}
          <IconButton caption icon="underline" label="زیرخط" onClick={() => annotate("underline")} />
          <IconButton caption icon="notes" label="یادداشت" onClick={() => annotate("note")} />
          <IconButton caption icon="copy" label="کپی" onClick={() => void navigator.clipboard.writeText(selected.quote).then(() => toast("کپی شد."), () => toast("مرورگر اجازهٔ کپی نداد.", { error: true }))} />
        </div>
      )}
      {note && <NoteEditor key={note.id} note={note} onSave={edited} onDelete={erase} onClose={() => setEditing(undefined)} />}
    </div>
  );
}

function SearchPanel({ view, onGo }: { view: React.RefObject<ViewHandle | null>; onGo: (h: Hit) => void }) {
  const [query, setQuery] = useState("");
  const [state, setState] = useState<{ hits: Hit[] | undefined; busy: boolean }>();
  useEffect(() => {
    if (!query.trim()) return setState(undefined);
    const stop = new AbortController();
    const t = setTimeout(async () => {
      setState((s) => ({ hits: s?.hits ?? [], busy: true }));
      const hits = await view.current?.search(query, stop.signal).catch(() => []);
      if (!stop.signal.aborted) setState({ hits, busy: false });
    }, 300);
    return () => {
      clearTimeout(t);
      stop.abort();
    };
  }, [query]);
  return (
    <>
      <h2>جستجو در کتاب</h2>
      <input type="search" autoFocus dir="auto" aria-label="عبارت" value={query} onChange={(e) => setQuery(e.target.value)} />
      <p className="muted" role="status">
        {state?.busy ? "در حال جستجو…" : state && (state.hits ? (state.hits.length ? `${fa(state.hits.length)}${state.hits.length >= 200 ? "+" : ""} مورد` : "چیزی پیدا نشد.") : "این PDF لایهٔ متن ندارد (احتمالاً اسکن است)، پس جستجو و انتخاب متن ممکن نیست. قلم کار می‌کند.")}
      </p>
      <ul className="links">
        {state?.hits?.map((h, i) => (
          <li key={i}><button type="button" onClick={() => onGo(h)}><span dir="auto">…{h.before}<mark>{h.match}</mark>{h.after}…</span><small className="muted"><bdi>{h.place}</bdi></small></button></li>
        ))}
      </ul>
    </>
  );
}

function NoteEditor({ note, onSave, onDelete, onClose }: { note: Annotation; onSave: (next: Annotation, seen: Annotation) => void; onDelete: (a: Annotation) => void; onClose: () => void }) {
  const [draft, setDraft] = useState(note);
  const dropped = useRef(false);
  /** The version that the draft was made from. */
  const seen = useRef(note);
  const same = () => draft.personalText === seen.current.personalText && draft.color === seen.current.color && draft.forReview === seen.current.forReview;
  const flush = () => {
    if (dropped.current || same()) return;
    const next: Annotation = { ...draft, type: draft.personalText.trim() ? "note" : draft.type, revision: Math.max(note.revision, seen.current.revision) + 1, updatedAt: now() };
    const from = seen.current;
    seen.current = next;
    onSave(next, from);
  };
  // Another device changed the note. Untouched here, it is simply shown; otherwise saveNote keeps both.
  useEffect(() => {
    if (note === seen.current || !same()) return;
    seen.current = note;
    setDraft(note);
  }, [note]);
  // Saves while typing, so a crash or a closed tab costs at most a second of text.
  useEffect(() => {
    const t = setTimeout(flush, 800);
    return () => clearTimeout(t);
  }, [draft]);
  // Leaving the book any other way (Back button, another link) must not lose the last words either.
  const latest = useRef(flush);
  latest.current = flush;
  useEffect(() => () => latest.current(), []);
  return (
    <Dialog title="یادداشت" onClose={onClose}>
      <p className="muted"><bdi>{note.place}</bdi></p>
      <blockquote className={`quote picked ${draft.color}`} dir="auto">{note.quote}</blockquote>
      <label>نوشتهٔ من
        <textarea className="own" dir="auto" rows={6} autoFocus value={draft.personalText} onChange={(e) => setDraft({ ...draft, personalText: e.target.value })} />
      </label>
      <div className="row">
        {COLORS.map(([c, name]) => <button key={c} type="button" className={`swatch ${c}`} aria-label={name} aria-pressed={draft.color === c} onClick={() => setDraft({ ...draft, color: c })} />)}
        <label className="check"><input type="checkbox" checked={draft.forReview} onChange={(e) => setDraft({ ...draft, forReview: e.target.checked })} /> نگه دار برای مرور</label>
      </div>
      <div className="row">
        <button type="submit" className="primary" onClick={(e) => e.currentTarget.closest("dialog")!.close()}>تمام</button>
        <button type="button" className="danger" onClick={(e) => { dropped.current = true; onDelete(note); e.currentTarget.closest("dialog")!.close(); }}><Icon name="trash" /> حذف</button>
      </div>
    </Dialog>
  );
}
