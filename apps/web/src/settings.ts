import type { AnnotationColor } from "@folio/core";
import { useSyncExternalStore } from "react";
import { HANDS, type NoteFont } from "./hand";

export interface Settings {
  theme: "white" | "light" | "sepia" | "dark";
  /** px */
  fontSize: number;
  /** 0 keeps the book's own value. */
  lineHeight: number;
  font: "book" | "vazirmatn" | "amiri" | "serif";
  /** Space around EPUB text. */
  margin: "narrow" | "normal" | "wide";
  /** Two pages side by side when both fit. */
  pages: "auto" | "single";
  hideNotes: boolean;
  /** Menus and notes, not the book. */
  uiFont: "vazirmatn" | "classic" | "system";
  uiSize: "small" | "normal" | "large" | "larger";
  /** The reader's own words in notes. */
  noteFont: NoteFont;
  /** Also gives PDF pages the paper color. Only on the screen; the file stays as it is. */
  tintPages: boolean;
  markColor: AnnotationColor;
  /** The notes margin opens with the book on a wide screen. */
  marginOpen: boolean;
  shelf: "grid" | "list";
  sort: "recent" | "title" | "author" | "added";
  /** Language of the page about the reader's own server. The rest of the web reader is in Persian. */
  serverLang: "fa" | "en";
  /** The connection code was made here and the reader has not shown yet that it is kept. The code itself is not in here. */
  codeUnsaved: boolean;
}
const DEFAULTS: Settings = { theme: "light", fontSize: 20, lineHeight: 0, font: "book", margin: "normal", pages: "auto", hideNotes: false, uiFont: "vazirmatn", uiSize: "normal", noteFont: "hilda", tintPages: false, markColor: "sun", marginOpen: true, shelf: "grid", sort: "recent", serverLang: "fa", codeUnsaved: false };
const KEY = "folio-settings";

let current: Settings = (() => {
  try {
    return { ...DEFAULTS, ...JSON.parse(localStorage.getItem(KEY) ?? "{}") };
  } catch {
    return DEFAULTS;
  }
})();
function apply() {
  const root = document.documentElement.dataset;
  root.theme = current.theme;
  root.uiFont = current.uiFont;
  root.uiSize = current.uiSize;
  root.noteFont = HANDS.some(([font]) => font === current.noteFont) ? current.noteFont : "plain";
}
const listeners = new Set<() => void>();

export function updateSettings(patch: Partial<Settings>) {
  current = { ...current, ...patch };
  apply();
  try {
    localStorage.setItem(KEY, JSON.stringify(current));
  } catch {
    /* Preferences still apply to this session. */
  }
  listeners.forEach((l) => l());
}
apply();

export const currentSettings = () => current;
export const useSettings = () => useSyncExternalStore((l) => (listeners.add(l), () => listeners.delete(l)), () => current);
