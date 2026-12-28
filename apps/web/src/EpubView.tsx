import { makeTextAnchor, resolveTextAnchor, searchText, type Annotation, type AnnotationColor, type EpubLocator, type Locator } from "@folio/core";
import { useCallback, useEffect, useEffectEvent, useImperativeHandle, useLayoutEffect, useRef, useState } from "react";
import { BookError, Epub } from "./epub";
import type { Settings } from "./settings";
import type { Hit, ViewProps } from "./view";

/** Space between two hidden pages. Two visible pages have their own margins between them. */
const GAP = 48;
/** A page narrower than this many letters (em) is harder to read than one wide page. */
const MIN_EM = 14;
/** px. Same as .leaves[data-two] in app.css. */
const MAX_SPREAD = 1160;

type Target =
  | { kind: "offset"; start: number; end?: number; flash?: boolean }
  | { kind: "anchor"; locator: EpubLocator; flash?: boolean }
  | { kind: "id"; id: string }
  | { kind: "fraction"; at: number }
  | { kind: "end" };

/** Maps between text offsets (the locator space) and DOM ranges. */
class TextIndex {
  readonly nodes: Text[] = [];
  readonly starts: number[] = [];
  readonly text: string;
  constructor(root: Node) {
    let text = "";
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const n = walker.currentNode as Text;
      this.nodes.push(n);
      this.starts.push(text.length);
      text += n.data;
    }
    this.text = text;
  }
  private at(offset: number, isEnd: boolean): [Text, number] | undefined {
    let lo = 0;
    let hi = this.nodes.length - 1;
    while (lo < hi) {
      const mid = (lo + hi + 1) >> 1;
      if (isEnd ? this.starts[mid]! < offset : this.starts[mid]! <= offset) lo = mid;
      else hi = mid - 1;
    }
    const node = this.nodes[lo];
    return node && [node, Math.min(Math.max(0, offset - this.starts[lo]!), node.length)];
  }
  range(start: number, end: number): Range | undefined {
    const a = this.at(start, false);
    const b = this.at(end, true);
    if (!a || !b) return undefined;
    const r = document.createRange();
    r.setStart(...a);
    r.setEnd(...b);
    return r;
  }
  offsetOf(container: Node, offset: number): number {
    const i = this.nodes.indexOf(container as Text);
    if (i >= 0) return this.starts[i]! + offset;
    const before = document.createRange();
    before.setStart(container, offset);
    // First text node at or after this point.
    const j = this.nodes.findIndex((n) => before.comparePoint(n, 0) >= 0);
    return j < 0 ? this.text.length : this.starts[j]!;
  }
}

function applyTypography(doc: HTMLElement, s: Settings) {
  const set = (prop: string, value: string) => (value ? doc.style.setProperty(prop, value, "important") : doc.style.removeProperty(prop));
  set("font-size", `${s.fontSize}px`);
  set("--reader-line", s.lineHeight ? String(s.lineHeight) : "");
  doc.classList.toggle("own-line", s.lineHeight > 0);
  doc.dataset.font = s.font;
}

const COLORS: AnnotationColor[] = ["sun", "sage", "clay", "sky"];
const supportsHighlights = "highlights" in CSS;

export function EpubView({ ref, book, file, start, annotations, settings, onReady, onError, onPosition, onSelect, onOpenAnnotation, onUnresolved }: ViewProps) {
  const viewport = useRef<HTMLDivElement>(null);
  const columns = useRef<HTMLDivElement>(null);
  const [epub, setEpub] = useState<Epub>();
  const [chapter, setChapter] = useState<{ index: number; text: TextIndex; doc: HTMLElement }>();
  const loading = useRef(0);
  const gap = useRef(GAP);
  const [head, setHead] = useState("");
  const page = useRef(0);
  const pages = useRef(1);
  /** Text offset at the top of the page. Survives font, size and rotation changes. */
  const anchor = useRef(0);
  const cleanup = useRef<() => void>(undefined);
  const flash = useRef<Range>(undefined);
  const rtl = book.direction === "rtl";

  const step = () => viewport.current!.clientWidth + gap.current;
  const place = (index: number, at = "") => {
    const { href } = epub!.spine[index]!;
    let label = "";
    const order = new Map(epub!.spine.map((s, i) => [s.href, i]));
    for (const t of epub!.toc) {
      const [path, id] = t.target.split("#") as [string, string?];
      if ((order.get(path) ?? Infinity) > index) break;
      if (path === href && id && at && chapter?.index === index) {
        const el = chapter.doc.querySelector(`#${CSS.escape(id)}`);
        if (el && chapter.text.offsetOf(el, 0) > Number(at)) break;
      }
      label = t.label;
    }
    return label || `بخش ${(index + 1).toLocaleString("fa-IR")}`;
  };

  const pageOfRect = (r: DOMRect) => {
    const box = columns.current!.getBoundingClientRect();
    const distance = rtl ? box.right - r.right : r.left - box.left;
    return Math.max(0, Math.min(pages.current - 1, Math.floor((distance + 2) / step())));
  };
  const rectAt = (text: TextIndex, offset: number) => {
    // Whitespace between blocks has no box; look a little further.
    for (let i = offset; i < Math.min(offset + 200, text.text.length); i++) {
      if (/\s/.test(text.text[i]!)) continue;
      const r = text.range(i, i + 1)?.getClientRects()[0];
      if (r) return r;
    }
    return undefined;
  };
  const firstVisible = (text: TextIndex) => {
    let lo = 0;
    let hi = text.text.length;
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      const r = rectAt(text, mid);
      if (r && pageOfRect(r) < page.current) lo = mid + 1;
      else hi = mid;
    }
    return lo;
  };

  const show = (c: NonNullable<typeof chapter>, to: number, keepAnchor = false) => {
    page.current = Math.max(0, Math.min(pages.current - 1, to));
    columns.current!.style.transform = `translateX(${(rtl ? 1 : -1) * page.current * step()}px)`;
    if (!keepAnchor) anchor.current = firstVisible(c.text);
    const total = epub!.spine.reduce((s, i) => s + i.size, 0);
    const before = epub!.spine.slice(0, c.index).reduce((s, i) => s + i.size, 0);
    const last = c.index === epub!.spine.length - 1 && page.current === pages.current - 1;
    const progress = last ? 1 : (before + (epub!.spine[c.index]!.size * page.current) / pages.current) / total;
    const at = Math.min(anchor.current, c.text.text.length);
    const label = place(c.index, String(at));
    setHead(label);
    onPosition({
      progress,
      label,
      locator: { v: 1, kind: "epub", editionId: book.edition.id, href: epub!.spine[c.index]!.href, ...makeTextAnchor(c.text.text, at, Math.min(at + 40, c.text.text.length)) },
    });
  };

  const layout = () => {
    const v = viewport.current!;
    const c = columns.current!;
    const leaves = v.parentElement!;
    const desk = getComputedStyle(leaves.parentElement!);
    const room = leaves.parentElement!.clientWidth - parseFloat(desk.paddingLeft) - parseFloat(desk.paddingRight);
    const pad = parseFloat(getComputedStyle(leaves).paddingLeft);
    // Decided from the desk, not from the page itself, so the answer cannot flip back and forth.
    const two = settings.pages === "auto" && (Math.min(room, MAX_SPREAD) - 4 * pad) / 2 >= MIN_EM * settings.fontSize;
    leaves.toggleAttribute("data-two", two);
    gap.current = two ? 2 * pad : GAP;
    const width = v.clientWidth;
    const column = two ? (width - gap.current) / 2 : width;
    c.style.setProperty("--view-w", `${width}px`);
    c.style.setProperty("--page-h", `${v.clientHeight}px`);
    c.style.setProperty("--cols", two ? "2" : "1");
    c.style.setProperty("--gap", `${gap.current}px`);
    const all = Math.round((c.scrollWidth + gap.current) / (column + gap.current));
    pages.current = Math.max(1, Math.ceil(all / (two ? 2 : 1)));
  };

  const paint = (c: NonNullable<typeof chapter>, list: Annotation[]) => {
    if (!supportsHighlights) return;
    const sets = new Map<string, Range[]>();
    const lost: string[] = [];
    const { href } = epub!.spine[c.index]!;
    for (const a of list) {
      if (a.locator.kind !== "epub" || a.locator.href !== href) continue;
      const r = resolveTextAnchor(c.text.text, a.locator);
      if (r.status !== "exact") {
        lost.push(a.id);
        continue;
      }
      const range = c.text.range(r.start, r.end);
      if (!range) continue;
      const key = a.type === "underline" ? "folio-underline" : `folio-${a.color}`;
      sets.set(key, [...(sets.get(key) ?? []), range]);
      if (a.type === "note") sets.set("folio-note", [...(sets.get("folio-note") ?? []), range]);
    }
    for (const key of [...COLORS.map((x) => `folio-${x}`), "folio-underline", "folio-note"]) {
      const ranges = settings.hideNotes ? undefined : sets.get(key);
      if (ranges) CSS.highlights.set(key, new Highlight(...ranges));
      else CSS.highlights.delete(key);
    }
    if (flash.current) CSS.highlights.set("folio-flash", new Highlight(flash.current));
    else CSS.highlights.delete("folio-flash");
    onUnresolved(lost);
  };

  const apply = (c: NonNullable<typeof chapter>, target: Target) => {
    layout();
    flash.current = undefined;
    if (target.kind === "end" || target.kind === "fraction" || target.kind === "id") {
      const el = target.kind === "id" ? c.doc.querySelector(`#${CSS.escape(target.id)}`) : undefined;
      if (target.kind === "end") show(c, pages.current - 1);
      else if (target.kind === "fraction") show(c, Math.floor(target.at * pages.current));
      else show(c, el ? pageOfRect(el.getClientRects()[0] ?? el.getBoundingClientRect()) : 0);
      return paint(c, annotations);
    }
    let at = target.kind === "offset" ? target.start : 0;
    let end = target.kind === "offset" ? target.end : undefined;
    if (target.kind === "anchor") {
      const r = resolveTextAnchor(c.text.text, target.locator);
      at = r.start;
      if (r.status === "exact") end = r.end;
    }
    if (target.flash && end) flash.current = c.text.range(at, end);
    const rect = rectAt(c.text, at);
    anchor.current = at;
    show(c, rect ? pageOfRect(rect) : 0, true);
    paint(c, annotations);
  };

  const load = async (index: number, target: Target) => {
    if (!epub || index < 0 || index >= epub.spine.length) return;
    if (chapter?.index === index) return apply(chapter, target);
    const ticket = ++loading.current;
    const { body, css } = epub.chapter(index);
    const urls: string[] = [];
    const url = (path: string) => {
      const blob = epub.blob(path);
      if (!blob) return "";
      urls.push(URL.createObjectURL(blob));
      return urls.at(-1)!;
    };
    const fonts: FontFace[] = [];
    const sheets = css.map((text) => {
      const sheet = new CSSStyleSheet();
      sheet.replaceSync(text.replace(/url\("folio-font:([^"]+)"\)/g, (_, p: string) => `url("${url(decodeURIComponent(p))}")`));
      return sheet;
    });
    const images = [...body.querySelectorAll("img")];
    for (const img of images) if (img.dataset.src) img.src = url(img.dataset.src);
    applyTypography(body, settings);
    // The spine's direction is only a default. Text inside keeps its own.
    if (!body.dir) body.dir = book.direction;

    const previous = cleanup.current;
    cleanup.current = () => {
      document.adoptedStyleSheets = document.adoptedStyleSheets.filter((s) => !sheets.includes(s));
      urls.forEach((u) => URL.revokeObjectURL(u));
      fonts.length = 0;
    };
    columns.current!.style.visibility = "hidden";
    columns.current!.replaceChildren(body);
    // Measuring starts the font downloads, so fonts.ready below really waits for them.
    void columns.current!.offsetWidth;
    previous?.();
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, ...sheets];
    await Promise.race([
      Promise.all([...images.map((i) => i.decode().catch(() => undefined)), document.fonts.ready]),
      new Promise((r) => setTimeout(r, 4000)),
    ]);
    if (ticket !== loading.current || !columns.current) return;
    const c = { index, text: new TextIndex(body), doc: body };
    setChapter(c);
    apply(c, target);
    columns.current.style.visibility = "";
    onSelect(null);
  };

  const goTo = (l: Locator, withFlash = false) => {
    if (l.kind !== "epub" || !epub) return;
    void load(Math.max(0, epub.spine.findIndex((s) => s.href === l.href)), { kind: "anchor", locator: l, flash: withFlash });
  };
  const next = () => {
    if (!chapter) return;
    if (page.current < pages.current - 1) show(chapter, page.current + 1);
    else void load(chapter.index + 1, { kind: "offset", start: 0 });
  };
  const prev = () => {
    if (!chapter) return;
    if (page.current > 0) show(chapter, page.current - 1);
    else void load(chapter.index - 1, { kind: "end" });
  };
  const goToTarget = (target: string) => {
    const [path, id] = target.split("#") as [string, string?];
    const index = epub?.spine.findIndex((s) => s.href === path) ?? -1;
    if (index >= 0) void load(index, id ? { kind: "id", id } : { kind: "offset", start: 0 });
  };

  useImperativeHandle(ref, () => ({
    next, prev, goTo, goToTarget,
    goToProgress(p) {
      if (!epub) return;
      let left = p * epub.spine.reduce((s, i) => s + i.size, 0);
      const index = epub.spine.findIndex((s) => (left < s.size ? true : ((left -= s.size), false)));
      if (index < 0) void load(epub.spine.length - 1, { kind: "end" });
      else void load(index, { kind: "fraction", at: left / epub.spine[index]!.size });
    },
    clearSelection: () => getSelection()?.removeAllRanges(),
    async search(query, signal) {
      const hits: Hit[] = [];
      for (let i = 0; epub && i < epub.spine.length && hits.length < 200; i++) {
        await new Promise((r) => setTimeout(r)); // Keep typing responsive.
        if (signal.aborted) break;
        const text = epub.chapter(i).body.textContent ?? "";
        for (const h of searchText(text, query, 200 - hits.length))
          hits.push({
            ...h, place: place(i),
            locator: { v: 1, kind: "epub", editionId: book.edition.id, href: epub.spine[i]!.href, ...makeTextAnchor(text, h.start, h.end) },
          });
      }
      return hits;
    },
  }));

  useEffect(() => {
    try {
      const e = new Epub(file);
      setEpub(e);
      onReady(e.toc);
    } catch (e) {
      onError(e instanceof BookError ? e.reason : "corrupt");
    }
    return () => {
      cleanup.current?.();
      if (supportsHighlights) CSS.highlights.clear();
    };
  }, [file]);

  const begin = useEffectEvent(() => (start ? goTo(start) : void load(0, { kind: "offset", start: 0 })));
  useEffect(() => {
    if (epub) begin();
  }, [epub]);

  const relayout = useEffectEvent(() => {
    if (!chapter) return;
    applyTypography(chapter.doc, settings);
    layout();
    const rect = rectAt(chapter.text, anchor.current);
    show(chapter, rect ? pageOfRect(rect) : page.current, true);
  });
  useLayoutEffect(() => relayout(), [settings.fontSize, settings.lineHeight, settings.font, settings.margin, settings.pages]);
  useEffect(() => {
    const o = new ResizeObserver(() => relayout());
    o.observe(viewport.current!);
    // The desk can grow while the page keeps its size; then one page may become two.
    o.observe(viewport.current!.parentElement!.parentElement!);
    // A font can arrive late (bold on page nine) and move the text.
    const late = () => relayout();
    document.fonts.addEventListener("loadingdone", late);
    return () => {
      o.disconnect();
      document.fonts.removeEventListener("loadingdone", late);
    };
  }, []);
  useEffect(() => {
    if (chapter) paint(chapter, annotations);
  }, [chapter, annotations, settings.hideNotes]);

  const readSelection = useEffectEvent(() => {
    const sel = getSelection();
    if (!chapter || !sel?.rangeCount || sel.isCollapsed || !chapter.doc.contains(sel.anchorNode) || !chapter.doc.contains(sel.focusNode)) return onSelect(null);
    const r = sel.getRangeAt(0);
    let from = chapter.text.offsetOf(r.startContainer, r.startOffset);
    let to = chapter.text.offsetOf(r.endContainer, r.endOffset);
    const { text } = chapter.text;
    while (from < to && /\s/.test(text[from]!)) from++;
    while (to > from && /\s/.test(text[to - 1]!)) to--;
    if (from === to) return onSelect(null);
    const box = r.getBoundingClientRect();
    onSelect({
      quote: text.slice(from, to).replace(/\s+/g, " "), place: place(chapter.index, String(from)), x: box.left + box.width / 2, top: box.top, bottom: box.bottom,
      locator: { v: 1, kind: "epub", editionId: book.edition.id, href: epub!.spine[chapter.index]!.href, ...makeTextAnchor(text, from, to) },
    });
  });
  useEffect(() => {
    let timer = 0;
    const later = () => {
      clearTimeout(timer);
      timer = window.setTimeout(() => readSelection(), 180);
    };
    document.addEventListener("selectionchange", later);
    return () => {
      clearTimeout(timer);
      document.removeEventListener("selectionchange", later);
    };
  }, []);

  const follow = (el: HTMLElement) => {
    if (el.dataset.internal) goToTarget(el.dataset.internal);
    else if (el.dataset.external) window.open(el.dataset.external, "_blank", "noopener,noreferrer");
  };
  const click = useCallback(
    (e: React.MouseEvent) => {
      const link = (e.target as Element).closest<HTMLElement>("[data-internal],[data-external]");
      if (link) {
        e.preventDefault();
        return follow(link);
      }
      if (!chapter || settings.hideNotes || !getSelection()?.isCollapsed) return;
      const hit = annotations.find((a) => {
        if (a.locator.kind !== "epub" || a.locator.href !== epub!.spine[chapter.index]!.href) return false;
        const r = resolveTextAnchor(chapter.text.text, a.locator);
        const rects = r.status === "exact" ? chapter.text.range(r.start, r.end)?.getClientRects() : undefined;
        return [...(rects ?? [])].some((b) => e.clientX >= b.left && e.clientX <= b.right && e.clientY >= b.top && e.clientY <= b.bottom);
      });
      if (!hit) return;
      e.preventDefault();
      onOpenAnnotation(hit.id);
    },
    [chapter, annotations, settings.hideNotes, epub],
  );

  return (
    <div className="epub-page" data-margin={settings.margin} onClick={click} onKeyDown={(e) => e.key === "Enter" && follow(e.target as HTMLElement)}>
      <div className="leaves" dir={book.direction}>
        <p className="running" aria-hidden="true"><bdi>{book.title}</bdi><bdi>{head}</bdi></p>
        <div className="epub-viewport" ref={viewport} dir={book.direction}>
          <div className="epub-columns" ref={columns} dir={book.direction} data-testid="epub" />
        </div>
      </div>
    </div>
  );
}
