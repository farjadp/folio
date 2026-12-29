import { readingOrder } from "@folio/core";
// The legacy build carries its own copies of new JavaScript features. The default build stops without a word in Safari that is a few months old.
import * as pdfjs from "pdfjs-dist/legacy/build/pdf.mjs";
import type { PDFDocumentProxy, PDFPageProxy } from "pdfjs-dist";
import type { TextItem } from "pdfjs-dist/types/src/display/api";
// Written by scripts/copy-pdf-assets.mjs: the legacy worker with one fix for Persian and Arabic ligatures.
import workerUrl from "./pdf.worker.gen.mjs?url";
import { BookError, type TocItem } from "./epub";

pdfjs.GlobalWorkerOptions.workerSrc = workerUrl;
export const TextLayer = pdfjs.TextLayer;
export type { PDFDocumentProxy, PDFPageProxy };

export async function openPdf(data: Uint8Array): Promise<PDFDocumentProxy> {
  const root = new URL("./pdfjs/", document.baseURI).href;
  try {
    const task = pdfjs.getDocument({
      data, cMapUrl: root + "cmaps/", standardFontDataUrl: root + "standard_fonts/", wasmUrl: root + "wasm/", iccUrl: root + "iccs/",
      enableXfa: false,
    });
    // If the engine cannot run here, its promise may never settle. Say so instead of waiting forever.
    let timer = 0;
    const stuck = new Promise<never>((_, no) => (timer = window.setTimeout(() => no(new Error("PDF engine did not answer")), 60_000)));
    return await Promise.race([task.promise, stuck]).finally(() => clearTimeout(timer));
  } catch (e) {
    const { name } = e as Error;
    // Only blame the file when the engine really read it and found it broken.
    throw new BookError(name === "PasswordException" ? "password" : name === "InvalidPDFException" || name === "FormatError" ? "corrupt" : "engine");
  }
}

/** Page text in reading order. starts[i] and order refer to text items, which match TextLayer.textDivs one to one. */
export async function pageText(page: PDFPageProxy) {
  const items = ((await page.getTextContent()).items as TextItem[]).filter((it) => it.str !== undefined);
  const upright = items.every((it) => Math.abs(it.transform[1]) < 0.01);
  const order = upright
    ? readingOrder(items.map((it) => ({ str: it.str, x: it.transform[4], y: it.transform[5], height: it.height, eol: it.hasEOL })))
    : items.map((_, i) => i);
  let text = "";
  const starts: number[] = [];
  const lineEnds = new Set<number>();
  order.forEach((i, at) => {
    starts[i] = text.length;
    text += items[i]!.str;
    const next = order[at + 1];
    // A reordered line may carry its end mark in the middle; a jump in height is the real end.
    const drop = next !== undefined && items[next]!.str && items[i]!.str && Math.abs(items[next]!.transform[5] - items[i]!.transform[5]) > Math.max(items[i]!.height, 1) / 2;
    if ((items[i]!.hasEOL && !items[i]!.str) || drop) {
      text += "\n";
      lineEnds.add(i);
    }
  });
  return { text, starts, order, lineEnds };
}

export async function pdfToc(doc: PDFDocumentProxy): Promise<TocItem[]> {
  const out: TocItem[] = [];
  type Node = Awaited<ReturnType<PDFDocumentProxy["getOutline"]>>[number];
  const walk = async (nodes: Node[], depth: number) => {
    for (const n of nodes) {
      try {
        const dest = typeof n.dest === "string" ? await doc.getDestination(n.dest) : n.dest;
        const ref = dest?.[0];
        const index = typeof ref === "number" ? ref : ref ? await doc.getPageIndex(ref) : undefined;
        if (index !== undefined) out.push({ label: n.title, target: String(index), depth });
      } catch {
        /* A dead outline entry is skipped. */
      }
      if (n.items?.length) await walk(n.items, depth + 1);
    }
  };
  await walk((await doc.getOutline().catch(() => null)) ?? [], 0);
  return out;
}

export async function renderCover(page: PDFPageProxy): Promise<string> {
  const base = page.getViewport({ scale: 1 });
  const viewport = page.getViewport({ scale: 360 / base.width });
  const canvas = document.createElement("canvas");
  canvas.width = Math.round(viewport.width);
  canvas.height = Math.round(viewport.height);
  await page.render({ canvas, viewport }).promise;
  return canvas.toDataURL("image/jpeg", 0.8);
}
