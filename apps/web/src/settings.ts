import { useSyncExternalStore } from "react";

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
  /** The notes margin opens with the book on a wide screen. */
  marginOpen: boolean;
  shelf: "grid" | "list";
  sort: "recent" | "title" | "author" | "added";
}
const DEFAULTS: Settings = { theme: "light", fontSize: 20, lineHeight: 0, font: "book", margin: "normal", pages: "auto", hideNotes: false, marginOpen: true, shelf: "grid", sort: "recent" };
const KEY = "folio-settings";

let current: Settings = (() => {
  try {
    return { ...DEFAULTS, ...JSON.parse(localStorage.getItem(KEY) ?? "{}") };
  } catch {
    return DEFAULTS;
  }
})();
const listeners = new Set<() => void>();

export function updateSettings(patch: Partial<Settings>) {
  current = { ...current, ...patch };
  document.documentElement.dataset.theme = current.theme;
  try {
    localStorage.setItem(KEY, JSON.stringify(current));
  } catch {
    /* Preferences still apply to this session. */
  }
  listeners.forEach((l) => l());
}
document.documentElement.dataset.theme = current.theme;

export const currentSettings = () => current;
export const useSettings = () => useSyncExternalStore((l) => (listeners.add(l), () => listeners.delete(l)), () => current);
