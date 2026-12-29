// pdf.js 6.5.438 swaps the letters of a ligature in right-to-left text: a lam-alef glyph is read as alef-lam,
// so "سلام" becomes "سالم" in search, selection and quotes. Fixed upstream after that release, in
// https://github.com/mozilla/pdf.js/pull/22521. These are the same changes. Delete this file once a release has them.
import { readFileSync, writeFileSync } from "node:fs";
import { minify } from "vite";

const CHANGES = [
  // Reordering gets the glyphs, not one joined string.
  [
    `function bidi(str, startLevel = -1, vertical = false) {
  let isLTR = true;
`,
    `function bidi(text, startLevel = -1, vertical = false) {
  let isLTR = true;
  const glyphs = Array.isArray(text) ? text : null;
  const str = glyphs ? glyphs.join("") : text;
`,
  ],
  // A glyph whose letters all run the same way moves as one piece.
  [
    `  for (level = highestLevel; level >= lowestOddLevel; --level) {
`,
    `  if (glyphs) {
    let pos = 0;
    for (const glyph of glyphs) {
      const end = pos + glyph.length;
      if (glyph.length > 1 && levels.slice(pos, end).every(l => l === levels[pos])) {
        chars[pos] = glyph;
        chars.fill("", pos + 1, end);
      }
      pos = end;
    }
  }
  for (level = highestLevel; level >= lowestOddLevel; --level) {
`,
  ],
  [
    `  for (i = 0, ii = chars.length; i < ii; ++i) {
    const ch = chars[i];
    if (ch === "<" || ch === ">") {
      chars[i] = "";
    }
  }
  return createBidiText(chars.join(""), isLTR);
`,
    `  return createBidiText(chars.join("").replaceAll(/[<>]/g, ""), isLTR);
`,
  ],
  // Presentation forms are opened glyph by glyph, before the glyphs move.
  [
    `      let text = textChunk.str.join("");
      if (!disableNormalization) {
        text = normalizeUnicode(text);
      }
      const bidiResult = bidi(text, -1, textChunk.vertical);
`,
    `      const bidiResult = bidi(textChunk.str, -1, textChunk.vertical);
`,
  ],
  [
    `          textChunk.str.push(glyphUnicode);
`,
    `          textChunk.str.push(disableNormalization ? glyphUnicode : normalizeUnicode(glyphUnicode));
`,
  ],
];

export async function writeWorker(from, to) {
  const source = readFileSync(from, "utf8");
  let code = source;
  for (const [old, next] of CHANGES) {
    if (code.split(old).length !== 2) throw new Error(`pdf.js has changed, so the ligature fix does not fit any more. See scripts/pdf-worker.mjs. Not found once:\n${old}`);
    code = code.replace(old, () => next);
  }
  const small = await minify("pdf.worker.mjs", code, { module: true });
  if (small.errors?.length) throw new Error(`pdf.js worker: ${small.errors[0].message}`);
  const licence = source.slice(0, source.indexOf("*/") + 2);
  writeFileSync(to, `${licence}\n/* Changed for Folio: see apps/web/scripts/pdf-worker.mjs. */\n${small.code}`);
}
