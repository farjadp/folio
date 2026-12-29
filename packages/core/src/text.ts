/** Search normalization for Persian and English. The original text is never changed or stored in this form. */

const MAP: Record<string, string> = {
  "ي": "ی", "ى": "ی", "ئ": "ی", "ك": "ک", "ة": "ه", "ۀ": "ه", "أ": "ا", "إ": "ا", "آ": "ا", "ٱ": "ا", "ؤ": "و",
  // Some PDFs give paired marks back mirrored, so both sides count as the same mark.
  ")": "(", "]": "[", "}": "{", "»": "«", "›": "‹",
};
// Combining marks, tatweel, zero-width characters, bidi controls, soft hyphen.
const DROP = /[\p{M}\u0640\u200B-\u200F\u202A-\u202E\u2066-\u2069\u00AD\uFEFF]/u;

export interface Normalized {
  text: string;
  /** map[i] is the UTF-16 offset in the source of character i. Has one extra entry for the end. */
  map: number[];
}

export function normalizeForSearch(source: string): Normalized {
  let text = "";
  const map: number[] = [];
  let at = 0;
  for (const ch of source) {
    // NFKC turns Arabic presentation forms from PDFs into plain letters; NFD splits accents so they can be dropped.
    for (const raw of ch.normalize("NFKC")) {
      const mapped = MAP[raw] ?? raw;
      for (const part of mapped.normalize("NFD")) {
        if (DROP.test(part)) continue;
        let c = part.toLowerCase();
        const code = c.charCodeAt(0);
        if (code >= 0x06f0 && code <= 0x06f9) c = String(code - 0x06f0);
        else if (code >= 0x0660 && code <= 0x0669) c = String(code - 0x0660);
        else if (/\s/u.test(c)) {
          if (text.endsWith(" ")) continue;
          c = " ";
        }
        for (let k = 0; k < c.length; k++) map.push(at);
        text += c;
      }
    }
    at += ch.length;
  }
  map.push(source.length);
  return { text, map };
}

export interface TextHit {
  start: number;
  end: number;
  before: string;
  match: string;
  after: string;
}

/**
 * The query as a pattern over normalized text. Some PDFs give a zero-width non-joiner back as a space,
 * so where the query has one, the text may have a space or nothing.
 */
function queryPattern(query: string): RegExp | null {
  const { text, map } = normalizeForSearch(query);
  const from = text.length - text.trimStart().length;
  const to = text.trimEnd().length;
  let pattern = "";
  for (let i = from; i < to; i++) {
    const joint = i > from && text[i] !== " " && text[i - 1] !== " " && query.slice(map[i - 1], map[i]).includes("\u200C");
    pattern += (joint ? " ?" : "") + text[i]!.replace(/[\\^$.*+?()[\]{}|]/, "\\$&");
  }
  return pattern ? new RegExp(pattern, "g") : null;
}

export function searchText(source: string, query: string, limit = 200, prepared = normalizeForSearch(source)): TextHit[] {
  const pattern = queryPattern(query);
  if (!pattern) return [];
  const hits: TextHit[] = [];
  for (const found of prepared.text.matchAll(pattern)) {
    if (hits.length >= limit) break;
    const start = prepared.map[found.index]!;
    const end = Math.max(prepared.map[found.index + found[0].length]!, start + 1);
    hits.push({
      start,
      end,
      before: source.slice(Math.max(0, start - 40), start),
      match: source.slice(start, end),
      after: source.slice(end, end + 40),
    });
  }
  return hits;
}

const RTL = /[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]/gu;
const LETTER = /\p{L}/gu;

/** Majority of letters, so one English title inside a Persian book does not flip it. */
export function guessDirection(sample: string): "rtl" | "ltr" {
  const letters = sample.match(LETTER)?.length ?? 0;
  const rtl = sample.match(RTL)?.length ?? 0;
  return letters > 0 && rtl / letters > 0.4 ? "rtl" : "ltr";
}

/**
 * A scan has no words, or only a few that a scanner or a website left on its pages. Below 100 letters
 * the title and the file name are asked too, and one of them in Persian is enough.
 */
export function guessPdfDirection(sample: string, title: string, fileName: string): "rtl" | "ltr" {
  if ((sample.match(LETTER)?.length ?? 0) >= 100) return guessDirection(sample);
  return [sample, title, bookTitle("", fileName)].some((s) => guessDirection(s) === "rtl") ? "rtl" : "ltr";
}

export interface PlacedText {
  str: string;
  x: number;
  /** Baseline. */
  y: number;
  height: number;
  /** Item closes a line. */
  eol: boolean;
}

const HAS_RTL = /[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFC]/u;
const HAS_LTR = /[\p{L}\p{Nd}]/u;

/**
 * Many PDFs store right-to-left lines as they look, last letter first. Returns item indexes in reading order,
 * so search, selection and quotes get real words. Lines without right-to-left text are left untouched.
 */
export function readingOrder(items: PlacedText[]): number[] {
  const out: number[] = [];
  let line: number[] = [];
  const kind = (i: number) => (HAS_RTL.test(items[i]!.str) ? "r" : HAS_LTR.test(items[i]!.str) ? "l" : "n");
  /** Reverses each stretch of one direction, including neutral items that sit inside it. */
  const flip = (list: number[], want: "r" | "l") => {
    for (let a = 0; a < list.length; a++) {
      if (kind(list[a]!) !== want) continue;
      let end = a;
      for (let b = a + 1; b < list.length && (kind(list[b]!) === want || kind(list[b]!) === "n"); b++) if (kind(list[b]!) === want) end = b;
      list.splice(a, end - a + 1, ...list.slice(a, end + 1).reverse());
      a = end;
    }
  };
  const letters = (want: "r" | "l") => items.reduce((n, it, i) => n + (kind(i) === want ? it.str.length : 0), 0);
  // Decided for the page, so a Persian line with a long English title still reads right to left.
  const rtlPage = letters("r") >= letters("l");
  const close = () => {
    if (line.some((i) => kind(i) === "r")) {
      // Empty end-of-line markers have no useful position; they stay last.
      const marks = line.filter((i) => !items[i]!.str);
      line = line.filter((i) => items[i]!.str).sort((a, b) => items[a]!.x - items[b]!.x || a - b);
      if (rtlPage) {
        line.reverse();
        flip(line, "l");
      } else flip(line, "r");
      line.push(...marks);
    }
    out.push(...line);
    line = [];
  };
  items.forEach((it, i) => {
    const prev = line.length ? items[line.at(-1)!]! : undefined;
    if (prev && it.str && Math.abs(prev.y - it.y) > Math.max(prev.height, it.height, 1) / 2) close();
    line.push(i);
    if (it.eol) close();
  });
  close();
  return out;
}

/** Presentation forms (the shaped glyphs PDFs keep) back to plain letters. Other characters are untouched. */
export const plainArabic = (s: string) => s.replace(/[\uFB50-\uFDFF\uFE70-\uFEFC]+/g, (m) => m.normalize("NFKC"));

/** What to call a new book. Printing a web page to PDF leaves its address, or "about:blank", as the title; the file name says more. */
export function bookTitle(title: string | undefined, fileName: string): string {
  const own = title?.trim() ?? "";
  const useless = /^(about:|https?:|file:|data:)/i.test(own) || /^untitled$/i.test(own);
  return own && !useless ? own : fileName.replace(/\.(pdf|epub)$/i, "");
}
