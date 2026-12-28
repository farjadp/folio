/** Shared data contract. Every Folio client (Swift, web, extension) reads and writes these shapes. */

/** x, y in 0..1 of the unrotated crop box, origin top-left. */
export type NormPoint = [x: number, y: number];
/** x, y, width, height in the same space. */
export type NormRect = [x: number, y: number, w: number, h: number];

export interface PdfLocator {
  v: 1;
  kind: "pdf";
  editionId: string;
  /** Zero-based. The page label shown to the reader is not a locator. */
  pageIndex: number;
  rects?: NormRect[];
  quote?: string;
}

export interface EpubLocator {
  v: 1;
  kind: "epub";
  editionId: string;
  /** Path of the content document inside the EPUB. */
  href: string;
  /** UTF-16 offsets into the document text (all text nodes of <body>, joined, no script or style). */
  start: number;
  end: number;
  quote: string;
  prefix: string;
  suffix: string;
  /** 0..1 inside this document. Last resort when the text cannot be found. */
  progression: number;
}
export type Locator = PdfLocator | EpubLocator;

export type Direction = "rtl" | "ltr";
export type BookStatus = "reading" | "finished" | "later";

export interface Edition {
  id: string;
  format: "pdf" | "epub";
  fileName: string;
  sha256: string;
  sizeBytes: number;
  importedAt: string;
}

export interface Book {
  id: string;
  title: string;
  author: string;
  language?: string;
  direction: Direction;
  status: BookStatus;
  favorite: boolean;
  /** Small data URL. */
  cover?: string;
  edition: Edition;
  createdAt: string;
  updatedAt: string;
}

export interface ReadingPosition {
  editionId: string;
  locator: Locator;
  /** 0..1 of the whole book. */
  progress: number;
  label: string;
  updatedAt: string;
}

export interface Bookmark {
  id: string;
  editionId: string;
  locator: Locator;
  label: string;
  createdAt: string;
  /** See Annotation.conflictOf. */
  conflictOf?: string;
}

/**
 * One stretch of reading, kept only on the device that measured it. The reader can turn this off.
 * Only the iPad app writes it. It travels in a backup as the optional table `sessions`, which older code ignores.
 */
export interface ReadingSession {
  id: string;
  editionId: string;
  startAt: string;
  endAt?: string;
  /** Time with the book open and the reader present, in seconds. */
  activeSeconds: number;
  /** Pages turned to one opening after another. A jump through the slider or contents does not count. */
  pagesTurned?: number;
}

/** Extra paper beside a page. Contract only: no client shows it yet (card F09). */
export interface MarginSheet {
  id: string;
  editionId: string;
  anchor: Locator;
  ordinal: number;
  side: "leading" | "trailing";
  /** Fraction of the page width. */
  width: number;
  paperStyle: string;
}

/** A word saved for LingOS. Contract only: no client creates it yet (card K05). */
export interface VocabularyCapture {
  id: string;
  editionId: string;
  locator: Locator;
  word: string;
  lemma?: string;
  language: string;
  sentence: string;
  transferState: "local" | "exported";
  createdAt: string;
}

export type AnnotationColor = "sun" | "sage" | "clay" | "sky";

export interface Annotation {
  id: string;
  editionId: string;
  type: "highlight" | "underline" | "note";
  locator: Locator;
  /** The author's words. Never mixed with personalText. */
  quote: string;
  /** The reader's words. */
  personalText: string;
  color: AnnotationColor;
  /** Chapter or page name for display. */
  place: string;
  /** Kept for the review feature; no card is created. */
  forReview: boolean;
  revision: number;
  createdAt: string;
  updatedAt: string;
  /** Set by sync on a copy kept from two edits made at the same time: the id of the note it differs from. Older code ignores it. */
  conflictOf?: string;
}

export interface InkStroke {
  id: string;
  editionId: string;
  pageIndex: number;
  tool: "pen" | "marker";
  color: string;
  /** Fraction of the unrotated page width. */
  width: number;
  /** x, y normalized like NormPoint; pressure 0..1. */
  points: [x: number, y: number, pressure: number][];
  /** Draw order inside the page. */
  order: number;
  createdAt: string;
  /** Set when the stroke was moved after it was drawn. */
  updatedAt?: string;
}
