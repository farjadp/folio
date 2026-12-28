/** Handwriting fonts for the reader's own words. The files are bought and stay out of the repository, so a build may have none: see hand/README.md. */
const files = import.meta.glob<string>("./hand/*.ttf", { eager: true, query: "?url", import: "default" });

export type NoteFont = "hilda" | "gohar" | "maneli" | "plain";
const NAMES: [NoteFont, string][] = [["hilda", "هیلدا"], ["gohar", "گوهر"], ["maneli", "مانلی"]];
const url = (font: NoteFont) => files[`./hand/${font}.ttf`];

/** The fonts of this build. Empty when it has no files. */
export const HANDS = NAMES.filter(([font]) => url(font));
for (const [font] of HANDS) document.fonts.add(new FontFace(`Folio ${font}`, `url("${url(font)}")`, { display: "swap" })); // The browser loads one when it is first used.
