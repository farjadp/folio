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
  /** Set when `cover` was drawn by Folio on the iPad: "ivory", "night", "color" or "horizon". Optional; old code can ignore it. */
  coverStyle?: string;
  /** Web address the file came from, when the browser extension sent it. See cleanSource(). Old code can ignore it. */
  source?: string;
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

/**
 * Paper beside the book: the margin of an opening, or a blank sheet put in at a page. First written by the iPad app, database version 3.
 * It travels in a backup as the optional tables `sheets` and `sheetInk`. Older code ignores both, so it never draws this ink on a page.
 * How wide the margin is, on which side and whether it is open belong to the device, not to the book, and are not stored here.
 */
export interface MarginSheet {
  /** A margin has the id from marginId(), so two devices make the same one. A sheet has a random id. */
  id: string;
  editionId: string;
  /** The page it belongs to. For a margin the first page of the printed opening, see marginPage(), however many pages are shown. */
  anchor: Locator;
  kind: "margin" | "sheet";
  /** Order of the sheets at one page, then createdAt, then id. 0 for a margin. */
  ordinal: number;
  /** "plain", "ruled" or "dotted". Show an unknown style as plain and keep its name. */
  paperStyle: string;
  /** What the reader typed. */
  text: string;
  /** Put away by the reader. Nothing is deleted. */
  folded: boolean;
  createdAt: string;
  updatedAt: string;
}

/**
 * A stroke on a MarginSheet. A shape of its own and not an InkStroke with one more field: older code would draw that on the book.
 */
export interface SheetStroke {
  id: string;
  editionId: string;
  sheetId: string;
  tool: "pen" | "marker";
  color: string;
  /** See InkStroke.opacity. */
  opacity?: number;
  /** Fraction of the paper width. */
  width: number;
  /** x and y are both fractions of the paper width, origin top-left. Paper grows downwards, so y can pass 1. pressure 0..1. */
  points: [x: number, y: number, pressure: number][];
  /** Draw order on the sheet. */
  order: number;
  createdAt: string;
  /** Set when the stroke was moved after it was drawn. */
  updatedAt?: string;
}

/**
 * Something placed on a MarginSheet: a text box, a picture or a sticker. First written by the iPad app, database version 4.
 * It travels in a backup as the optional table `sheetItems`; older code ignores it. Items lie under the ink of the sheet.
 */
export interface SheetItem {
  id: string;
  editionId: string;
  sheetId: string;
  /** "text", "image" or "sticker". Keep an item of an unknown kind and do not show it. */
  kind: string;
  /** Centre of the item, fractions of the paper width, origin top-left. y can pass 1. */
  x: number;
  y: number;
  /** Size before the turn, fractions of the paper width. */
  w: number;
  h: number;
  /** Degrees, clockwise. */
  rotation: number;
  /** Lowest first, then createdAt, then id. */
  order: number;
  /** Words of a text box, or the emoji of a sticker. The flag of Iran is always drawn as the lion and sun, never as the emoji of the system. */
  text?: string;
  /** "hand", "book" or "plain": a neutral name, because a device may not have the same font files. Show an unknown one as plain and keep its name. */
  font?: string;
  /** Font size, fraction of the paper width. */
  size?: number;
  color?: string;
  /** "start" and "end" follow the direction of the text. */
  align?: "start" | "center" | "end";
  /** Only for a picture. */
  asset?: SheetAsset;
  createdAt: string;
  updatedAt: string;
}

/** A picture on a sheet. The file is kept once per checksum, already made smaller and without metadata. In a backup it is `pictures/<sha256>`. */
export interface SheetAsset {
  sha256: string;
  type: "image/jpeg" | "image/png";
  /** Pixels. */
  width: number;
  height: number;
  sizeBytes: number;
}

/**
 * A notebook of the reader's own, which belongs to no book. First written by the iPad app, database version 5.
 * It travels in a backup as the optional tables `notebooks`, `notebookPages`, `notebookPlaces`, `notebookInk` and `notebookItems`.
 * Older code ignores all five. A notebook is never an Edition and never a MarginSheet: older code would call a sheet without its book damaged.
 */
export interface Notebook {
  id: string;
  title: string;
  /** Neutral name of a colour: "navy", "sage", "clay", "brass", "plum" or "slate". Show an unknown one as navy and keep its name. */
  cover: string;
  /** Style of new pages. See MarginSheet.paperStyle. */
  paperStyle: string;
  /** On which side the notebook opens. The reader can change it. The text on a page finds its own direction. */
  direction: Direction;
  /** The reader's own order, lowest first, then createdAt, then id. May be a fraction, see orderBetween(). */
  order: number;
  archived: boolean;
  /** Set when the reader deleted it. It can be brought back for NOTEBOOK_KEPT_DAYS; then it goes, with its pages. */
  deletedAt?: string;
  createdAt: string;
  updatedAt: string;
}

/** One page of a Notebook. The paper is that of a MarginSheet: the same units, and it grows downwards. */
export interface NotebookPage {
  id: string;
  notebookId: string;
  /** Lowest first, then createdAt, then id. May be a fraction, so putting a page between two others changes one record. */
  order: number;
  title?: string;
  paperStyle: string;
  text: string;
  /** Put away by the reader. Nothing is deleted. */
  folded: boolean;
  createdAt: string;
  updatedAt: string;
}

/** The last page and the last use. Apart from the notebook, so opening one never looks newer than a change of its name. */
export interface NotebookPlace {
  notebookId: string;
  pageId: string;
  updatedAt: string;
}

/** SheetStroke and SheetItem on a page of a notebook: `editionId` is the id of the notebook and `sheetId` the id of the page. */
export type NotebookStroke = SheetStroke;
export type NotebookItem = SheetItem;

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
  /** 0..1. Without it a pen is solid and a marker is 0.35. Older code ignores it and draws the stroke that way. */
  opacity?: number;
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
