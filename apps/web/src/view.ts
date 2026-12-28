import type { Annotation, Book, Locator } from "@folio/core";
import type { Ref } from "react";
import type { TocItem } from "./epub";
import type { Settings } from "./settings";

export interface Selected {
  locator: Locator;
  quote: string;
  place: string;
  /** Screen position for the toolbar. */
  x: number;
  top: number;
  bottom: number;
}
export interface Hit {
  locator: Locator;
  place: string;
  before: string;
  match: string;
  after: string;
}
export interface Position {
  locator: Locator;
  progress: number;
  label: string;
}
export interface ViewHandle {
  next(): void;
  prev(): void;
  goTo(l: Locator, flash?: boolean): void;
  goToTarget(tocTarget: string): void;
  goToProgress(p: number): void;
  clearSelection(): void;
  /** undefined means this book has no text to search. */
  search(query: string, signal: AbortSignal): Promise<Hit[] | undefined>;
}
export interface ViewProps {
  ref: Ref<ViewHandle>;
  book: Book;
  file: Uint8Array;
  start: Locator | undefined;
  annotations: Annotation[];
  settings: Settings;
  onReady(toc: TocItem[]): void;
  onError(reason: string): void;
  onPosition(p: Position): void;
  onSelect(s: Selected | null): void;
  onOpenAnnotation(id: string): void;
  onUnresolved(ids: string[]): void;
}
