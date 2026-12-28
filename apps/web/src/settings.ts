import { useSyncExternalStore } from "react";

export interface Settings {
  theme: "white" | "light" | "sepia" | "dark";
  /** px */
  fontSize: number;
  /** 0 keeps the book's own value. */
  lineHeight: number;
  font: "book" | "vazirmatn" | "serif";
  /** Space around EPUB text. */
  margin: "narrow" | "normal" | "wide";
  hideNotes: boolean;
}
const DEFAULTS: Settings = { theme: "light", fontSize: 20, lineHeight: 0, font: "book", margin: "normal", hideNotes: false };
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

export const useSettings = () => useSyncExternalStore((l) => (listeners.add(l), () => listeners.delete(l)), () => current);
