import type { EpubLocator, NormPoint, NormRect } from "./types";

export type Rotation = 0 | 90 | 180 | 270;

export function asRotation(deg: number): Rotation {
  return ((((Math.round(deg / 90) * 90) % 360) + 360) % 360) as Rotation;
}

/** Page space to what is on screen after a clockwise rotation. Both are 0..1, top-left origin. */
export function toDisplay([x, y]: NormPoint, r: Rotation): NormPoint {
  if (r === 90) return [1 - y, x];
  if (r === 180) return [1 - x, 1 - y];
  if (r === 270) return [y, 1 - x];
  return [x, y];
}

export function fromDisplay([x, y]: NormPoint, r: Rotation): NormPoint {
  if (r === 90) return [y, 1 - x];
  if (r === 180) return [1 - x, 1 - y];
  if (r === 270) return [1 - y, x];
  return [x, y];
}

function mapRect([x, y, w, h]: NormRect, f: (p: NormPoint) => NormPoint): NormRect {
  const a = f([x, y]);
  const b = f([x + w, y + h]);
  return [Math.min(a[0], b[0]), Math.min(a[1], b[1]), Math.abs(a[0] - b[0]), Math.abs(a[1] - b[1])];
}
export const rectToDisplay = (r: NormRect, rot: Rotation) => mapRect(r, (p) => toDisplay(p, rot));
export const rectFromDisplay = (r: NormRect, rot: Rotation) => mapRect(r, (p) => fromDisplay(p, rot));

const CONTEXT = 32;

export function makeTextAnchor(text: string, start: number, end: number) {
  return {
    start,
    end,
    quote: text.slice(start, end),
    prefix: text.slice(Math.max(0, start - CONTEXT), start),
    suffix: text.slice(end, end + CONTEXT),
    progression: text.length ? start / text.length : 0,
  };
}

export interface ResolvedText {
  start: number;
  end: number;
  /** needsReview: this is only the nearest place. Tell the reader; never move the note silently. */
  status: "exact" | "needsReview";
}

export function resolveTextAnchor(
  text: string,
  a: Pick<EpubLocator, "start" | "end" | "quote" | "prefix" | "suffix" | "progression">,
): ResolvedText {
  const near = (at: number): ResolvedText => ({
    start: Math.min(at, text.length),
    end: Math.min(at + a.quote.length, text.length),
    status: "needsReview",
  });
  if (!a.quote) {
    return a.start <= text.length ? { start: a.start, end: a.end, status: "exact" } : near(text.length);
  }
  const contextAt = (i: number) =>
    text.slice(0, i).endsWith(a.prefix) && text.startsWith(a.suffix, i + a.quote.length);
  if (text.startsWith(a.quote, a.start) && contextAt(a.start))
    return { start: a.start, end: a.start + a.quote.length, status: "exact" };

  const hits: number[] = [];
  for (let i = text.indexOf(a.quote); i !== -1; i = text.indexOf(a.quote, i + 1)) hits.push(i);
  const inContext = hits.filter(contextAt);
  const only = inContext.length === 1 ? inContext[0] : hits.length === 1 ? hits[0] : undefined;
  if (only !== undefined) return { start: only, end: only + a.quote.length, status: "exact" };
  const guess = Math.round(a.progression * text.length);
  const best = hits.sort((p, q) => Math.abs(p - guess) - Math.abs(q - guess))[0];
  return near(best ?? guess);
}
