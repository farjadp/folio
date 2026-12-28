import {
  asRotation, fromDisplay, plainArabic, rectFromDisplay, rectToDisplay, searchText, toDisplay, type InkStroke, type Locator, type NormRect, type PdfLocator,
} from "@folio/core";
import { getStroke } from "perfect-freehand";
import { useEffect, useEffectEvent, useImperativeHandle, useMemo, useRef, useState } from "react";
import { BookError } from "./epub";
import { put, remove } from "./db";
import { newId, now } from "./library";
import { openPdf, pageText, pdfToc, TextLayer, type PDFDocumentProxy, type PDFPageProxy } from "./pdf";
import { fa, IconButton, save } from "./ui";
import type { Hit, ViewProps } from "./view";

type Tool = "none" | "pen" | "marker" | "eraser";
type Change = { add: InkStroke[]; drop: InkStroke[] };
/** Ink lives on the page, so its colors do not follow the app theme. */
const INK_COLORS = ["#081D49", "#A3341F", "#2F6B4F", "#EFAC32"];
const INK_NAMES = ["سرمه‌ای", "قرمز", "سبز", "طلایی"];
const WIDTHS = { pen: 0.0035, marker: 0.024 };

function strokePath(points: [number, number, number][], size: number, tool: InkStroke["tool"]): string {
  const outline = getStroke(points, { size, thinning: tool === "pen" ? 0.55 : 0, smoothing: 0.5, streamline: 0.35, simulatePressure: points.every((p) => p[2] === 0.5) && tool === "pen" });
  if (!outline.length) return "";
  const p = outline.map(([x, y]) => `${x!.toFixed(2)} ${y!.toFixed(2)}`);
  return `M${p.join("L")}Z`;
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

export function PdfView(props: ViewProps & { ink: InkStroke[]; onInk(next: (prev: InkStroke[]) => InkStroke[]): void }) {
  const { ref, book, file, start, annotations, settings, ink, onInk, onReady, onError, onPosition, onSelect, onOpenAnnotation } = props;
  const editionId = book.edition.id;
  const [doc, setDoc] = useState<PDFDocumentProxy>();
  const [index, setIndex] = useState(start?.kind === "pdf" ? start.pageIndex : 0);
  const [pdfPage, setPdfPage] = useState<PDFPageProxy>();
  const [zoom, setZoom] = useState(1);
  const [turn, setTurn] = useState(0);
  const [area, setArea] = useState({ w: 0, h: 0 });
  const [flash, setFlash] = useState<NormRect[]>();
  const [pending, setPending] = useState<{ pageIndex: number; start: number; end: number }>();
  const [tool, setTool] = useState<Tool>("none");
  const [color, setColor] = useState(INK_COLORS[0]!);
  const [history, setHistory] = useState<{ done: Change[]; undone: Change[] }>({ done: [], undone: [] });
  const scroller = useRef<HTMLDivElement>(null);
  const sheet = useRef<HTMLDivElement>(null);
  const canvasHost = useRef<HTMLDivElement>(null);
  const textHost = useRef<HTMLDivElement>(null);
  const pageWords = useRef<{ text: string; starts: number[]; nodes: Map<Node, number> }>(undefined);
  const live = useRef<SVGPathElement>(null);
  const drawing = useRef<{ id: number; tool: Exclude<Tool, "none">; points: [number, number, number][]; erased: Set<string> }>(undefined);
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
  const toScreen = (p: [number, number, number]): [number, number, number] => {
    const [x, y] = toDisplay([p[0], p[1]], rotation);
    return [x * w, y * h, p[2]];
  };
  const paths = useMemo(() => strokes.map((s) => ({ s, d: strokePath(s.points.map(toScreen), s.width * pageWidth, s.tool) })), [strokes, w, h, rotation]);

  const commit = (c: Change) => {
    const dropped = new Set(c.drop.map((s) => s.id));
    onInk((prev) => [...prev.filter((s) => !dropped.has(s.id)), ...c.add]);
    void save(() => Promise.all([...c.add.map((s) => put("ink", s)), ...c.drop.map((s) => remove("ink", s.id))]));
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

  const pointAt = (e: { clientX: number; clientY: number; pressure: number }): [number, number, number] => {
    const box = sheet.current!.getBoundingClientRect();
    const [x, y] = fromDisplay([(e.clientX - box.left) / box.width, (e.clientY - box.top) / box.height], rotation);
    return [x, y, e.pressure || 0.5];
  };
  const eraseAt = (p: [number, number, number]) => {
    const reach = 10 / pageWidth;
    const ratio = rotation % 180 ? w / h : h / w;
    const [px, py] = [p[0], p[1] * ratio];
    for (const s of strokes) {
      const r = reach + s.width / 2;
      const hit = s.points.some((b, i) => {
        const a = s.points[Math.max(0, i - 1)]!;
        const [ax, ay, bx, by] = [a[0], a[1] * ratio, b[0], b[1] * ratio];
        const len = (bx - ax) ** 2 + (by - ay) ** 2;
        const t = len ? Math.max(0, Math.min(1, ((px - ax) * (bx - ax) + (py - ay) * (by - ay)) / len)) : 0;
        return Math.hypot(ax + t * (bx - ax) - px, ay + t * (by - ay) - py) < r;
      });
      if (hit) drawing.current!.erased.add(s.id);
    }
    setErasing(new Set(drawing.current!.erased));
  };

  const down = (e: React.PointerEvent) => {
    // A pen always writes. A finger never does. A mouse writes only with a tool chosen.
    if (e.button !== 0 || e.pointerType === "touch" || drawing.current || !viewport || settings.hideNotes) return;
    const active = tool === "none" ? (e.pointerType === "pen" ? "pen" : undefined) : tool;
    if (!active) return;
    e.preventDefault();
    sheet.current!.setPointerCapture(e.pointerId);
    drawing.current = { id: e.pointerId, tool: active, points: [], erased: new Set() };
    move(e);
  };
  const move = (e: React.PointerEvent) => {
    const d = drawing.current;
    if (!d || d.id !== e.pointerId) return;
    const events = e.nativeEvent.getCoalescedEvents?.() ?? [];
    const points = (events.length ? events : [e.nativeEvent]).map(pointAt);
    if (d.tool === "eraser") return points.forEach(eraseAt);
    d.points.push(...points);
    live.current!.setAttribute("d", strokePath(d.points.map(toScreen), WIDTHS[d.tool] * pageWidth, d.tool));
    live.current!.setAttribute("class", d.tool);
  };
  const up = (e: React.PointerEvent) => {
    const d = drawing.current;
    if (!d || d.id !== e.pointerId) return;
    drawing.current = undefined;
    live.current!.setAttribute("d", "");
    setErasing(new Set());
    if (d.tool === "eraser") {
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
    if (hit) onOpenAnnotation(hit.id);
  };

  const pick = (t: Tool) => {
    setTool(tool === t ? "none" : t);
    getSelection()?.removeAllRanges();
  };
  return (
    <div className="pdf">
      <div className="pdf-tools" role="toolbar" aria-label="ابزار صفحه">
        <IconButton icon="hand" label="انتخاب متن" active={tool === "none"} onClick={() => setTool("none")} />
        <IconButton icon="pen" label="قلم" active={tool === "pen"} onClick={() => pick("pen")} />
        <IconButton icon="marker" label="ماژیک" active={tool === "marker"} onClick={() => pick("marker")} />
        <IconButton icon="eraser" label="پاک‌کن" active={tool === "eraser"} onClick={() => pick("eraser")} />
        {(tool === "pen" || tool === "marker") &&
          INK_COLORS.map((c, i) => (
            <button key={c} type="button" className="swatch" aria-label={`رنگ ${INK_NAMES[i]}`} aria-pressed={c === color} style={{ background: c }} onClick={() => setColor(c)} />
          ))}
        <span className="sep" />
        <IconButton icon="undo" label="برگرداندن" disabled={!history.done.length} onClick={undo} />
        <IconButton icon="redo" label="انجام دوباره" disabled={!history.undone.length} onClick={redo} />
        <span className="sep" />
        <IconButton icon="minus" label="کوچک‌تر" disabled={zoom <= 1} onClick={() => setZoom((z) => Math.max(1, z / 1.25))} />
        <IconButton icon="plus" label="بزرگ‌تر" disabled={zoom >= 5} onClick={() => setZoom((z) => Math.min(5, z * 1.25))} />
        <IconButton icon="rotate" label="چرخاندن صفحه" onClick={() => setTurn((t) => (t + 90) % 360)} />
      </div>
      <div className="pdf-scroll" ref={scroller} dir="ltr">
        {viewport && (
          <div
            ref={sheet} className="sheet" data-tool={tool} data-page={index} data-testid="pdf-page" style={{ width: w, height: h }}
            onPointerDownCapture={down} onPointerMove={move} onPointerUp={up} onPointerCancel={up} onClick={click}
          >
            <div className="pdf-canvas" ref={canvasHost} />
            <div className="marks" aria-hidden="true">
              {!settings.hideNotes && marks.map((a) => a.locator.kind === "pdf" && boxes(a.locator.rects).map((s, i) => <div key={a.id + i} className={`mark ${a.type} ${a.color}`} style={s} />))}
              {boxes(flash).map((s, i) => <div key={i} className="mark flash" style={s} />)}
            </div>
            <svg className="ink" viewBox={`0 0 ${w} ${h}`} aria-hidden="true" data-testid="ink">
              {!settings.hideNotes && paths.map(({ s, d }) => <path key={s.id} d={d} fill={s.color} className={erasing.has(s.id) ? `${s.tool} erasing` : s.tool} />)}
              <path ref={live} fill={color} />
            </svg>
            <div className="textLayer" ref={textHost} />
          </div>
        )}
      </div>
    </div>
  );
}
