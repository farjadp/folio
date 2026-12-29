import {
  asRotation, fromDisplay, plainArabic, rectFromDisplay, rectToDisplay, searchText, toDisplay, type InkStroke, type Locator, type NormRect, type PdfLocator,
} from "@folio/core";
import { getStroke } from "perfect-freehand";
import { useEffect, useEffectEvent, useImperativeHandle, useMemo, useRef, useState } from "react";
import { BookError } from "./epub";
import { changeInk } from "./db";
import { newId, now } from "./books";
import { openPdf, pageText, pdfToc, TextLayer, type PDFDocumentProxy, type PDFPageProxy } from "./pdf";
import { fa, IconButton, save } from "./ui";
import type { Hit, ViewProps } from "./view";

type Tool = "none" | "pen" | "marker" | "eraser" | "select";
type Point = InkStroke["points"][number];
type Change = { add: InkStroke[]; drop: InkStroke[] };
/** Ink lives on the page, so its colors do not follow the app theme. */
const INK_COLORS = ["#254778", "#192D42", "#B39B68", "#A65E48"];
const INK_NAMES = ["آبی", "سرمه‌ای", "برنجی", "آجری"];
const WIDTHS = { pen: 0.0035, marker: 0.024 };

function strokePath(points: Point[], size: number, tool: InkStroke["tool"]): string {
  const outline = getStroke(points, { size, thinning: tool === "pen" ? 0.55 : 0, smoothing: 0.5, streamline: 0.35, simulatePressure: points.every((p) => p[2] === 0.5) && tool === "pen" });
  if (!outline.length) return "";
  const p = outline.map(([x, y]) => `${x!.toFixed(2)} ${y!.toFixed(2)}`);
  return `M${p.join("L")}Z`;
}

/** Smallest box around the strokes, in page coordinates. */
function boundsOf(strokes: InkStroke[]) {
  const [xs, ys] = [0, 1].map((k) => strokes.flatMap((s) => s.points.map((p) => p[k]!))) as [number[], number[]];
  const pad = Math.max(...strokes.map((s) => s.width)) / 2 + 0.008;
  const edge = (l: number[], pick: (a: number, b: number) => number) => l.reduce((a, b) => pick(a, b));
  return { left: edge(xs, Math.min) - pad, right: edge(xs, Math.max) + pad, top: edge(ys, Math.min) - pad, bottom: edge(ys, Math.max) + pad };
}
/** Even-odd rule. */
function insideLasso([x, y]: Point, loop: Point[]): boolean {
  let inside = false;
  loop.forEach(([ax, ay], i) => {
    const [bx, by] = loop[(i || loop.length) - 1]!;
    if (ay > y !== by > y && x < ((bx - ax) * (y - ay)) / (by - ay) + ax) inside = !inside;
  });
  return inside;
}

/** Joins the boxes of words on the same line. */
function mergeLines(rects: NormRect[]): NormRect[] {
  const out: NormRect[] = [];
  for (const [x, y, w, h] of rects) {
    if (w < 0.001 || h < 0.001) continue;
    const line = out.find((o) => Math.abs(o[1] + o[3] / 2 - (y + h / 2)) < Math.min(o[3], h) / 2 && x <= o[0] + o[2] + 0.03 && x + w >= o[0] - 0.03);
    if (!line) {
      out.push([x, y, w, h]);
      continue;
    }
    const right = Math.max(line[0] + line[2], x + w);
    const bottom = Math.max(line[1] + line[3], y + h);
    line[0] = Math.min(line[0], x);
    line[1] = Math.min(line[1], y);
    line[2] = right - line[0];
    line[3] = bottom - line[1];
  }
  return out;
}

export function PdfView(props: ViewProps & { ink: InkStroke[]; onInk(next: (prev: InkStroke[]) => InkStroke[]): void; writing: boolean; onWriting(on: boolean): void }) {
  const { ref, book, file, start, annotations, settings, ink, onInk, writing, onWriting, onReady, onError, onPosition, onSelect, onOpenAnnotation } = props;
  const editionId = book.edition.id;
  const [doc, setDoc] = useState<PDFDocumentProxy>();
  const [index, setIndex] = useState(start?.kind === "pdf" ? start.pageIndex : 0);
  const [pdfPage, setPdfPage] = useState<PDFPageProxy>();
  const [zoom, setZoom] = useState(1);
  const [turn, setTurn] = useState(0);
  const [area, setArea] = useState({ w: 0, h: 0 });
  const [flash, setFlash] = useState<NormRect[]>();
  const [pending, setPending] = useState<{ pageIndex: number; start: number; end: number }>();
  const [held, setHeld] = useState<Exclude<Tool, "none">>("pen");
  // Not set by an effect: the pen would come after its bar, and a stroke in between would be lost.
  const tool: Tool = writing ? held : "none";
  const [color, setColor] = useState(INK_COLORS[0]!);
  const [history, setHistory] = useState<{ done: Change[]; undone: Change[] }>({ done: [], undone: [] });
  const scroller = useRef<HTMLDivElement>(null);
  const sheet = useRef<HTMLDivElement>(null);
  const canvasHost = useRef<HTMLDivElement>(null);
  const textHost = useRef<HTMLDivElement>(null);
  const pageWords = useRef<{ text: string; starts: number[]; nodes: Map<Node, number> }>(undefined);
  const live = useRef<SVGPathElement>(null);
  const drawing = useRef<{ id: number; tool: Exclude<Tool, "none">; points: Point[]; erased: Set<string>; from?: Point; shift?: [number, number] }>(undefined);
  const [chosen, setChosen] = useState<ReadonlySet<string>>(new Set());
  const [shift, setShift] = useState<[number, number]>([0, 0]);
  const [erasing, setErasing] = useState<ReadonlySet<string>>(new Set());

  useEffect(() => {
    let closed = false;
    let opened: PDFDocumentProxy | undefined;
    openPdf(file.slice()).then(
      async (d) => {
        opened = d;
        if (closed) return void d.loadingTask.destroy();
        setDoc(d);
        const toc = await pdfToc(d).catch(() => []);
        if (!closed) onReady(toc);
      },
      (e) => !closed && onError(e instanceof BookError ? e.reason : "corrupt"),
    );
    return () => {
      closed = true;
      void opened?.loadingTask.destroy();
    };
  }, [file]);

  useEffect(() => {
    const el = scroller.current!;
    const o = new ResizeObserver(() => setArea({ w: el.clientWidth, h: el.clientHeight }));
    o.observe(el);
    return () => o.disconnect();
  }, []);

  useEffect(() => {
    let stale = false;
    doc?.getPage(index + 1).then((p) => !stale && setPdfPage(p), () => !stale && onError("corrupt"));
    return () => void (stale = true);
  }, [doc, index]);

  const rotation = asRotation((pdfPage?.rotate ?? 0) + turn);
  const viewport = useMemo(() => {
    if (!pdfPage || !area.w) return undefined;
    const base = pdfPage.getViewport({ scale: 1, rotation });
    const fit = Math.min((area.w - 24) / base.width, (area.h - 24) / base.height);
    return pdfPage.getViewport({ scale: Math.max(0.1, fit * zoom), rotation });
  }, [pdfPage, area, zoom, rotation]);

  useEffect(() => {
    if (!pdfPage || !viewport) return;
    const canvas = document.createElement("canvas");
    // Browsers refuse very large canvases; keep under 16 megapixels.
    const ratio = Math.min(devicePixelRatio || 1, Math.sqrt(16e6 / (viewport.width * viewport.height)));
    canvas.width = Math.floor(viewport.width * ratio);
    canvas.height = Math.floor(viewport.height * ratio);
    canvas.setAttribute("aria-hidden", "true");
    const task = pdfPage.render({ canvas, viewport, transform: ratio === 1 ? undefined : [ratio, 0, 0, ratio, 0, 0] });
    task.promise.then(() => canvasHost.current?.replaceChildren(canvas), () => undefined);

    const host = textHost.current!;
    host.replaceChildren();
    host.style.setProperty("--total-scale-factor", String(viewport.scale));
    const layer = new TextLayer({ textContentSource: pdfPage.streamTextContent(), container: host, viewport });
    let stale = false;
    layer.render().then(
      async () => {
        const { text, starts, order, lineEnds } = await pageText(pdfPage);
        if (stale) return;
        // Selection follows DOM order, so the words must sit in the DOM the way they are read.
        const nodes = new Map<Node, number>();
        host.replaceChildren(
          ...order.flatMap((i) => {
            const div = layer.textDivs[i];
            if (div?.firstChild) nodes.set(div.firstChild, i);
            return [...(div ? [div] : []), ...(lineEnds.has(i) ? [document.createElement("br")] : [])];
          }),
        );
        pageWords.current = { text, starts, nodes };
        if (pending?.pageIndex !== index) return;
        const rects: DOMRect[] = [];
        layer.textDivs.forEach((div, i) => {
          const from = Math.max(pending.start - starts[i]!, 0);
          const node = div.firstChild;
          const to = Math.min(pending.end - starts[i]!, node?.nodeValue?.length ?? 0);
          if (!node || from >= to) return;
          const r = document.createRange();
          r.setStart(node, from);
          r.setEnd(node, to);
          rects.push(...r.getClientRects());
        });
        setFlash(normalize(rects));
        setPending(undefined);
      },
      () => undefined,
    );
    return () => {
      stale = true;
      task.cancel();
      layer.cancel();
    };
  }, [pdfPage, viewport, pending]);

  const label = `صفحهٔ ${fa(index + 1)}`;
  const report = useEffectEvent(() => {
    if (!doc) return;
    onPosition({ progress: doc.numPages > 1 ? index / (doc.numPages - 1) : 1, label: `${label} از ${fa(doc.numPages)}`, locator: { v: 1, kind: "pdf", editionId, pageIndex: index } });
  });
  useEffect(() => report(), [doc, index]);

  const go = (i: number) => {
    if (!doc) return;
    const to = Math.max(0, Math.min(doc.numPages - 1, i));
    setFlash(undefined);
    if (to !== index) {
      setIndex(to);
      setChosen(new Set());
      onSelect(null);
      scroller.current?.scrollTo(0, 0);
    }
  };

  function normalize(rects: Iterable<DOMRect>): NormRect[] {
    const box = sheet.current!.getBoundingClientRect();
    return mergeLines([...rects].map((r) => rectFromDisplay([(r.left - box.left) / box.width, (r.top - box.top) / box.height, r.width / box.width, r.height / box.height], rotation)));
  }

  useImperativeHandle(ref, () => ({
    next: () => go(index + 1),
    prev: () => go(index - 1),
    goTo(l: Locator, withFlash) {
      if (l.kind !== "pdf") return;
      go(l.pageIndex);
      if (withFlash) setFlash(l.rects);
      const range = (l as PdfLocator & { range?: [number, number] }).range;
      if (withFlash && range) setPending({ pageIndex: l.pageIndex, start: range[0], end: range[1] });
    },
    goToTarget: (t) => go(Number(t)),
    goToProgress: (p) => doc && go(Math.round(p * (doc.numPages - 1))),
    clearSelection: () => getSelection()?.removeAllRanges(),
    async search(query, signal) {
      if (!doc) return [];
      const hits: Hit[] = [];
      let anyText = false;
      for (let i = 0; i < doc.numPages && hits.length < 200 && !signal.aborted; i++) {
        const { text } = await pageText(await doc.getPage(i + 1));
        anyText ||= text.trim().length > 0;
        for (const h of searchText(text, query, 200 - hits.length)) {
          // The range is for this session only: it is where to flash, not a saved locator.
          const locator: PdfLocator & { range: [number, number] } = { v: 1, kind: "pdf", editionId, pageIndex: i, quote: h.match, range: [h.start, h.end] };
          hits.push({ ...h, locator, place: `صفحهٔ ${fa(i + 1)}` });
        }
      }
      return anyText || signal.aborted ? hits : undefined;
    },
  }));

  const readSelection = useEffectEvent(() => {
    const sel = getSelection();
    const host = textHost.current;
    if (!sel?.rangeCount || sel.isCollapsed || !host?.contains(sel.anchorNode) || !host.contains(sel.focusNode)) return onSelect(null);
    const r = sel.getRangeAt(0);
    const words = pageWords.current;
    if (!words) return onSelect(null);
    // Element boxes cover whole lines; text node boxes cover only what is selected.
    const rects: DOMRect[] = [];
    let from = Infinity;
    let to = 0;
    const walker = document.createTreeWalker(host, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) {
      const n = walker.currentNode as Text;
      if (!r.intersectsNode(n)) continue;
      const part = document.createRange();
      const [a, b] = [n === r.startContainer ? r.startOffset : 0, n === r.endContainer ? r.endOffset : n.length];
      const base = words.starts[words.nodes.get(n) ?? -1];
      if (a >= b || base === undefined) continue;
      from = Math.min(from, base + a);
      to = Math.max(to, base + b);
      part.setStart(n, a);
      part.setEnd(n, b);
      rects.push(...part.getClientRects());
    }
    const quote = from < to ? plainArabic(words.text.slice(from, to)).replace(/\s+/g, " ").trim() : "";
    const norm = normalize(rects);
    if (!quote || !norm.length) return onSelect(null);
    const box = r.getBoundingClientRect();
    onSelect({ quote, place: label, x: box.left + box.width / 2, top: box.top, bottom: box.bottom, locator: { v: 1, kind: "pdf", editionId, pageIndex: index, rects: norm, quote } });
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

  // ---- Ink ----
  const strokes = useMemo(() => ink.filter((s) => s.pageIndex === index).sort((a, b) => a.order - b.order), [ink, index]);
  const w = viewport?.width ?? 1;
  const h = viewport?.height ?? 1;
  const pageWidth = rotation % 180 ? h : w;
  const toScreen = (p: Point): Point => {
    const [x, y] = toDisplay([p[0], p[1]], rotation);
    return [x * w, y * h, p[2]];
  };
  const paths = useMemo(() => strokes.map((s) => ({ s, d: strokePath(s.points.map(toScreen), s.width * pageWidth, s.tool) })), [strokes, w, h, rotation]);

  const commit = (c: Change) => {
    const dropped = new Set(c.drop.map((s) => s.id));
    // Same id on both sides is a move. The time lets a restore tell the newer place from the older one.
    const add = c.add.map((s) => (dropped.has(s.id) ? { ...s, updatedAt: now() } : s));
    onInk((prev) => [...prev.filter((s) => !dropped.has(s.id)), ...add]);
    void save(() => changeInk(add, [...dropped]), "تغییر خط‌های قلم ذخیره نشد. فضای دستگاه را بررسی کن.");
  };
  const record = (c: Change) => {
    commit(c);
    setHistory((x) => ({ done: [...x.done, c], undone: [] }));
  };
  const undo = () => {
    const c = history.done.at(-1);
    if (!c) return;
    commit({ add: c.drop, drop: c.add });
    setHistory((x) => ({ done: x.done.slice(0, -1), undone: [...x.undone, c] }));
  };
  const redo = () => {
    const c = history.undone.at(-1);
    if (!c) return;
    commit(c);
    setHistory((x) => ({ done: [...x.done, c], undone: x.undone.slice(0, -1) }));
  };
  const undoKeys = useEffectEvent((e: KeyboardEvent) => {
    if (!(e.ctrlKey || e.metaKey) || e.key.toLowerCase() !== "z" || (e.target as Element).closest("input, textarea")) return;
    e.preventDefault();
    if (e.shiftKey) redo();
    else undo();
  });
  useEffect(() => {
    const f = (e: KeyboardEvent) => undoKeys(e);
    addEventListener("keydown", f);
    return () => removeEventListener("keydown", f);
  }, []);

  const pointAt = (e: { clientX: number; clientY: number; pressure: number }): Point => {
    const box = sheet.current!.getBoundingClientRect();
    const [x, y] = fromDisplay([(e.clientX - box.left) / box.width, (e.clientY - box.top) / box.height], rotation);
    return [x, y, e.pressure || 0.5];
  };
  const strokesAt = (p: Point) => {
    const reach = 10 / pageWidth;
    const ratio = rotation % 180 ? w / h : h / w;
    const [px, py] = [p[0], p[1] * ratio];
    return strokes.filter((s) => {
      const r = reach + s.width / 2;
      return s.points.some((b, i) => {
        const a = s.points[Math.max(0, i - 1)]!;
        const [ax, ay, bx, by] = [a[0], a[1] * ratio, b[0], b[1] * ratio];
        const len = (bx - ax) ** 2 + (by - ay) ** 2;
        const t = len ? Math.max(0, Math.min(1, ((px - ax) * (bx - ax) + (py - ay) * (by - ay)) / len)) : 0;
        return Math.hypot(ax + t * (bx - ax) - px, ay + t * (by - ay) - py) < r;
      });
    });
  };
  const eraseAt = (p: Point) => {
    for (const s of strokesAt(p)) drawing.current!.erased.add(s.id);
    setErasing(new Set(drawing.current!.erased));
  };

  const picked = strokes.filter((s) => chosen.has(s.id));
  const frame = picked.length ? boundsOf(picked) : undefined;
  /** Keeps the whole selection on the page. */
  const keepOnPage = (d: number, low: number, high: number) => Math.max(Math.min(0, -low), Math.min(Math.max(0, 1 - high), d));
  const finishSelect = (d: NonNullable<typeof drawing.current>, cancelled: boolean) => {
    setShift([0, 0]);
    if (d.from) {
      const [dx, dy] = d.shift ?? [0, 0];
      if (cancelled || (!dx && !dy)) return;
      return record({ drop: picked, add: picked.map((s) => ({ ...s, points: s.points.map(([x, y, f]): Point => [x + dx, y + dy, f]) })) });
    }
    if (cancelled || !d.points.length) return;
    const xs = d.points.map((p) => p[0]);
    const ys = d.points.map((p) => p[1]);
    const tap = Math.max(...xs) - Math.min(...xs) < 0.01 && Math.max(...ys) - Math.min(...ys) < 0.01;
    const found = tap ? strokesAt(d.points[0]!).slice(-1) : strokes.filter((s) => s.points.filter((p) => insideLasso(p, d.points)).length * 2 >= s.points.length);
    setChosen(new Set(found.map((s) => s.id)));
  };

  const down = (e: React.PointerEvent) => {
    // A pen always writes. A finger never does. A mouse writes only with a tool chosen.
    if (e.button !== 0 || e.pointerType === "touch" || drawing.current || !viewport || settings.hideNotes) return;
    const active = tool === "none" ? (e.pointerType === "pen" ? "pen" : undefined) : tool;
    if (!active) return;
    e.preventDefault();
    sheet.current!.setPointerCapture(e.pointerId);
    drawing.current = { id: e.pointerId, tool: active, points: [], erased: new Set() };
    if (active === "select") {
      const p = pointAt(e);
      if (frame && p[0] >= frame.left && p[0] <= frame.right && p[1] >= frame.top && p[1] <= frame.bottom) drawing.current.from = p;
      else setChosen(new Set());
    }
    move(e);
  };
  const move = (e: React.PointerEvent) => {
    const d = drawing.current;
    if (!d || d.id !== e.pointerId) return;
    const events = e.nativeEvent.getCoalescedEvents?.() ?? [];
    const points = (events.length ? events : [e.nativeEvent]).map(pointAt);
    if (d.tool === "eraser") return points.forEach(eraseAt);
    if (d.from) {
      const p = points.at(-1)!;
      d.shift = [keepOnPage(p[0] - d.from[0], frame!.left, frame!.right), keepOnPage(p[1] - d.from[1], frame!.top, frame!.bottom)];
      return setShift(d.shift);
    }
    d.points.push(...points);
    if (d.tool === "select") live.current!.setAttribute("d", `M${d.points.map((p) => toScreen(p).slice(0, 2).join(" ")).join("L")}Z`);
    else live.current!.setAttribute("d", strokePath(d.points.map(toScreen), WIDTHS[d.tool] * pageWidth, d.tool));
    live.current!.setAttribute("class", d.tool);
  };
  const up = (e: React.PointerEvent) => {
    const d = drawing.current;
    if (!d || d.id !== e.pointerId) return;
    drawing.current = undefined;
    live.current!.setAttribute("d", "");
    setErasing(new Set());
    if (d.tool === "select") finishSelect(d, e.type === "pointercancel");
    else if (d.tool === "eraser") {
      if (d.erased.size) record({ add: [], drop: strokes.filter((s) => d.erased.has(s.id)) });
    } else if (d.points.length)
      record({
        drop: [],
        add: [{ id: newId(), editionId, pageIndex: index, tool: d.tool, color, width: WIDTHS[d.tool], points: d.points, order: (strokes.at(-1)?.order ?? 0) + 1, createdAt: now() }],
      });
  };
  // Safari scrolls with the Pencil unless the touch itself is refused.
  useEffect(() => {
    const el = sheet.current;
    const stop = (e: TouchEvent) => {
      if ((e.changedTouches[0] as Touch & { touchType?: string })?.touchType === "stylus") e.preventDefault();
    };
    el?.addEventListener("touchstart", stop, { passive: false });
    return () => el?.removeEventListener("touchstart", stop);
  }, [viewport !== undefined]);

  const marks = annotations.filter((a) => a.locator.kind === "pdf" && a.locator.pageIndex === index);
  const boxes = (rects: NormRect[] | undefined) =>
    (rects ?? []).map((r) => {
      const [x, y, bw, bh] = rectToDisplay(r, rotation);
      return { left: `${x * 100}%`, top: `${y * 100}%`, width: `${bw * 100}%`, height: `${bh * 100}%` };
    });
  const click = (e: React.MouseEvent) => {
    if (tool !== "none" || settings.hideNotes || !getSelection()?.isCollapsed) return;
    const box = sheet.current!.getBoundingClientRect();
    const [x, y] = fromDisplay([(e.clientX - box.left) / box.width, (e.clientY - box.top) / box.height], rotation);
    const hit = marks.find((a) => a.locator.kind === "pdf" && a.locator.rects?.some((r) => x >= r[0] && x <= r[0] + r[2] && y >= r[1] && y <= r[1] + r[3]));
    if (!hit) return;
    e.preventDefault();
    onOpenAnnotation(hit.id);
  };

  const pick = (t: Exclude<Tool, "none">) => {
    setHeld(t);
    setChosen(new Set());
    getSelection()?.removeAllRanges();
  };
  // The pen button of the reader opens the ink bar with the pen in hand; closing the bar puts it down.
  useEffect(() => {
    if (writing) getSelection()?.removeAllRanges();
    else {
      setHeld("pen");
      setChosen(new Set());
    }
  }, [writing]);
  const at = (x: number, y: number) => toScreen([x, y, 0]);
  const [zero, moved] = [at(0, 0), at(...shift)];
  const slide = `translate(${moved[0] - zero[0]} ${moved[1] - zero[1]})`;
  const frameBox = (f: NonNullable<typeof frame>) => {
    const [a, b] = [at(f.left, f.top), at(f.right, f.bottom)];
    return { x: Math.min(a[0], b[0]), y: Math.min(a[1], b[1]), width: Math.abs(a[0] - b[0]), height: Math.abs(a[1] - b[1]), rx: 4 };
  };
  return (
    <div className="pdf">
      <div className="pdf-scroll" ref={scroller} dir="ltr">
        {viewport && (
          <div
            ref={sheet} className="sheet" data-tool={tool} data-tint={settings.tintPages || undefined} data-page={index} data-testid="pdf-page" style={{ width: w, height: h }}
            onPointerDownCapture={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up} onClick={click}
          >
            <div className="pdf-canvas" ref={canvasHost} />
            <div className="marks" aria-hidden="true">
              {!settings.hideNotes && marks.map((a) => a.locator.kind === "pdf" && boxes(a.locator.rects).map((s, i) => <div key={a.id + i} className={`mark ${a.type} ${a.color}`} style={s} />))}
              {boxes(flash).map((s, i) => <div key={i} className="mark flash" style={s} />)}
            </div>
            <svg className="ink" viewBox={`0 0 ${w} ${h}`} aria-hidden="true" data-testid="ink">
              {!settings.hideNotes && paths.map(({ s, d }) => <path key={s.id} d={d} fill={s.color} className={erasing.has(s.id) ? `${s.tool} erasing` : s.tool} transform={chosen.has(s.id) ? slide : undefined} />)}
              {!settings.hideNotes && frame && <rect className="frame" data-testid="ink-frame" {...frameBox(frame)} transform={slide} />}
              <path ref={live} fill={color} />
            </svg>
            <div className="textLayer" ref={textHost} />
          </div>
        )}
      </div>
      <div className="pdf-tools" role="toolbar" aria-label="ابزار صفحه">
        {writing && (
          <>
            <IconButton icon="pen" label="قلم" active={tool === "pen"} onClick={() => pick("pen")} />
            <IconButton icon="marker" label="ماژیک" active={tool === "marker"} onClick={() => pick("marker")} />
            <IconButton icon="eraser" label="پاک‌کن" active={tool === "eraser"} onClick={() => pick("eraser")} />
            <IconButton icon="lasso" label="انتخاب و جابه‌جایی خط‌ها" active={tool === "select"} onClick={() => pick("select")} />
            <span className="sep" />
            {INK_COLORS.map((c, i) => (
              <button key={c} type="button" className="swatch" aria-label={`رنگ ${INK_NAMES[i]}`} aria-pressed={c === color} style={{ backgroundColor: c }} onClick={() => setColor(c)} />
            ))}
            <span className="sep" />
          </>
        )}
        {(writing || history.done.length + history.undone.length > 0) && (
          <>
            <IconButton icon="undo" label="واگرد" disabled={!history.done.length} onClick={undo} />
            <IconButton icon="redo" label="انجام دوباره" disabled={!history.undone.length} onClick={redo} />
            <span className="sep" />
          </>
        )}
        <IconButton icon="minus" label="کوچک‌تر" disabled={zoom <= 1} onClick={() => setZoom((z) => Math.max(1, z / 1.25))} />
        <IconButton icon="plus" label="بزرگ‌تر" disabled={zoom >= 5} onClick={() => setZoom((z) => Math.min(5, z * 1.25))} />
        <IconButton icon="rotate" label="چرخاندن صفحه" onClick={() => setTurn((t) => (t + 90) % 360)} />
        {writing && <button type="button" className="done" onClick={() => onWriting(false)}>تمام</button>}
      </div>
    </div>
  );
}
