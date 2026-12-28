# Architecture decision records and open questions

| ID | Status | Decision / question | Evidence needed |
|---|---|---|---|
| ADR01 | Product direction | Native iPad-first, private offline reader | user-approved direction |
| ADR02 | Proposed | SwiftUI + native adapters, PDFKit/EPUB candidates | S01, SDK and licenses |
| ADR03 | Open | EPUB freehand reflow strategy | S03, user acceptance of fallback |
| ADR04 | Product direction | immutable originals, independent notes | persistence and recovery tests |
| ADR05 | Open | SQLite wrapper vs alternative | migration/transaction spike |
| ADR06 | Built on iPad | page curl implementation: see ADR34 | S04 result in ADR34; not measured on a real iPad or with a large scanned book |
| ADR07 | Product direction | music, ambience, page effects independent; Deep Focus | device audio/OS feasibility |
| ADR08 | Open | minimum iPadOS and benchmark hardware | actual device inventory |
| ADR09 | Open | CloudKit vs local-only extension | conflict/security prototype |
| ADR10 | Open | LingOS transport and vocabulary identity | actual LingOS API docs |
| ADR11 | Proposed | FSRS implementation and review ownership | maintained library validation |
| ADR12 | Open | dictionary/OCR/TTS providers, FA support | license and accuracy tests |
| ADR13 | Open | music/sound assets | licensing and asset manifest |
| ADR14 | Open | Notion/Obsidian destination and auth | connector contract and permission tests |
| ADR15 | Product direction | no ads/social/store/mandatory AI | scope boundary |

For every final ADR record context, alternatives, chosen option, consequences, evidence, date and superseded decision. Do not claim candidate stack is approved. No market or revenue decisions requested. Design reference assets and exact device/SDK details still missing from repository package.

## Records from the first build, 2026-12-28

| ID | Status | Decision / question | Evidence |
|---|---|---|---|
| ADR16 | Built, open to change | Web reader first, only because this environment has no Xcode. It tests the shared contract; it does not replace the iPad app | `apps/web/e2e/run.mjs` |
| ADR17 | Built | Locator v1. PDF: page index plus rectangles normalized to the unrotated crop box, top-left origin. EPUB: href, UTF-16 offsets in the body text, quote with context | `packages/core/fixtures/contract-v1.json` |
| ADR18 | Built | An anchor that cannot be placed with certainty is reported as `needsReview`, never moved silently | core tests |
| ADR19 | Built | EPUB is rebuilt from an allowlist into the page, book CSS is limited with `@scope`, a strict CSP blocks remote loads | hostile EPUB test |
| ADR20 | Built | PDF text is put in reading order before search and selection. Many Persian PDFs store lines last letter first | reading order tests |
| ADR21 | Finding for ADR10 | LingOS has no API to receive words and keeps learner data on the device. Its core can import CSV with `front, back, example, fa`. Export a file; do not promise live sync | LingOS source at 3d96adc |

| ADR22 | Built, open to change | iPad: SwiftUI, PDFKit and the system SQLite, no third-party package. Records are stored as contract JSON, so a backup can move between web and iPad later | `apple/FolioKit` |
| ADR23 | Provisional | Minimum iPadOS 17, for the current SwiftUI state tools. ADR08 stays open until the owner names the iPad and Pencil | project settings |
| ADR24 | Built | A web address inside a book opens only after the reader agrees; other address types are ignored | `apple/App/PdfReader.swift` |
| ADR25 | Built, S01 still open | PDFKit's own page text is used for Persian search and selection on the iPad, without the web reader's reordering step (ADR20). What some PDFs lose is listed below | S01 result below |
| ADR26 | Built | Search on web and iPad: where the query has a zero-width non-joiner, the text may have a space or nothing. Both sides of a paired mark count as the same mark. Stored text and offsets do not change | four new cases in `contract-v1.json`, `testSearchSurvivesWhatCoreTextPdfsLose` |
| ADR27 | Built | iPad database version 2: bookmarks, annotations, ink and sessions, each stored as contract JSON. `ReadingSession.pagesTurned` is a new optional field | `LibraryTests` |
| ADR28 | Built | The iPad writes and reads the same `.folio` backup as the web. Restoring adds to the library and never removes. Not encrypted. Keys are never in it. Statistics travel too; the web ignores them | `LibraryTests`; an iPad-made file was read by the web code once by hand |
| ADR29 | Built, open to change | AI is optional and on the iPad only: Anthropic, OpenAI and Google, with the reader's own key and no server of ours. Off by default. Keys are in the Keychain of that device. Before text is sent the app shows how much goes where and asks. An answer is never saved as a note. Only its page references become links | `AITests`, `testAKeyIsCheckedKeptAndUsedOnlyAfterConsent`. **No real provider or key was used** |
| ADR30 | Built | Themes: white, ivory, sepia, night. Coloring PDF pages is a separate choice and only a view; at night photos look reversed. Font and size apply to the interface, because a PDF has fixed letters | `testThemesFontsAndStatistics` |
| ADR31 | Built | Reading time counts while the book is in front and the reader has turned, scrolled or touched something in the last five minutes. Kept on the device, can be turned off and erased | `StatisticsTests` |
| ADR32 | Built | Page sound, rain and soft noise are generated by the app, so ADR13 needs no license for them. Music stays open | `apple/App/Sound.swift`; not judged by ear on a real iPad |
| ADR33 | Built | Highlights are painted with the PDF page. PDFKit paints annotations on a clear layer, where the color hid the words | `testSelectedWordsBecomeANoteThatSurvives` checks the pixels |
| ADR34 | Built | The page turn is one sheet rolled over a cylinder, drawn with Metal over PDFView and only while turning. The shader is compiled on the device from source, so the separate Metal toolchain of Xcode is not needed. Place, statistics and sound are committed in one function, once. With Reduce Motion pages fade | S04 on the iPad Pro 11 simulator (iPadOS 27.2), 4-page book: 44 frames, median 16.7 ms, longest 16.8 ms. `TurnTests`: early release, flick, rapid turns, first page, pen, Reduce Motion. `PageCurlTests`: geometry. Open: real iPad, large and scanned books, memory |
| ADR35 | Built | The sound of a page is calculated for each turn from its length and direction, so it lands with the paper and never repeats. No recording, nothing to license | `testTheSoundFollowsTheTurn`. Judged by spectrum, not yet by ear |
| ADR36 | In progress | The iPad app reaches testers through TestFlight, internal testing only. The bundle carries a privacy manifest (UserDefaults, no tracking, nothing collected by us) and says it has no encryption of its own (SHA-256 and HTTPS only). The team is given on the command line, not in the project | Release archive for a real iPad signed; no test hooks or keys in it. Release build opened a book and turned a page on the simulator. The bundle identifier is `com.ashavid.folio`, because Apple says `app.folio.reader` is not available; it cannot change after the first upload. Store package signed for distribution and all tests passed with it. Version 0.1.0 (1) uploaded on 2026-12-28; the store name is "Folio: PDF Book Reader", because "Folio" and "Folio Reader" are taken. Not yet run on a real iPad. Before a public release, review the privacy answers for the optional AI requests |
| ADR46 | Built from spike S03 | EPUB on the iPad is set by `WKWebView` with CSS columns, with book scripts off, no network and our own allowlist. TextKit and Readium were compared and not chosen. The paper page turn of ADR34 is kept, on pictures of the page. Freehand ink on EPUB is not built | [S03 result](#s03-result-epub-on-the-ipad-2026-12-28), `apple/Spikes/epub` |
| ADR47 | Built | The EPUB reader on the iPad keeps a place as an offset in the text of a chapter, never as a page number. Page numbers count inside the chapter, the bar shows the percent of the whole book. The visible page is live text; a second, hidden page draws pictures of the current, next and previous opening for the turning paper. A note whose words are not found is never moved by itself: it stays in the list with a mark until the reader selects its new place. A web address in a book opens only after a question that shows it in full. The type settings are kept on the iPad, not in the backup | `apple/App/EpubReader.swift`, `EpubPages.swift`, `EpubReaderView.swift` |

### Known failure in the web tests on a Mac, 2026-12-28

19 of 20 pass with Chrome 159 on macOS. "Search inside EPUB and PDF" fails at the quote of a Persian PDF: the test PDF is printed on the same Mac, and pdf.js reads some of its letter pairs in the wrong order. It is not fixed. Whether published books have the same fault is part of S01.

### S01 result, PDF part, 2026-12-28

Xcode 27.3, iPad Pro 13-inch (M5) simulator with iPadOS 27.2, and macOS 27.2. No real iPad.

**In the test suite** (`testPdfKitReadsPersianInReadingOrder`, passes on both systems with `persian.pdf`):

- `PDFPage.string` returns Persian lines in reading order and keeps the zero-width non-joiner (ZWNJ).
- Search finds four Persian phrases on all three pages, and the hit's offsets select the same word in PDFKit.
- The text can hold ligature characters: "اطلاعات" comes back with U+FEFC. Search normalization handles it. Text that is copied, quoted or exported must be normalized first.

**One-off probe on macOS, not in the test suite** (one page of mixed Persian and English drawn by Core Text, once in Vazirmatn and once in Geeza Pro):

- Mixed lines keep their order, and search and selection of mixed phrases work. With Vazirmatn, the letters come back as presentation forms.
- ZWNJ comes back as a space, and « » and ( ) come back mirrored. Search handles both since ADR26, tested on iPadOS too. Copied, quoted or exported text now has plain letters again (`plainArabic`), but the lost ZWNJ and mirrored marks remain.

**Not tested, so S01 stays open:** EPUB on the iPad, real published Persian PDFs, PDFs that store lines last letter first (ADR20), dragging a selection by finger, and a real iPad.

### S03 result, EPUB on the iPad, 2026-12-28

Measured in the iPad Pro 11-inch simulator, iPadOS 27.2, on a Mac that was busy with other builds (load average over 400). Times are therefore upper values and no replacement for a real iPad. Repeat with `apple/Spikes/epub/make_books.py BOOKS` and `apple/Spikes/epub/run.sh SIMULATOR BOOKS OUT`. All test books are generated; none is copyrighted.

| | `WKWebView` + CSS columns | TextKit, one container a page | Readium 3.11.1, on paper |
|---|---|---|---|
| Chapter on screen: usual, 32,000 units English / Persian | 9 ms / 30 ms | 20 ms / 49 ms | same engine as the first column |
| One chapter of 1.2 million units English, 1.0 million Persian | 0.16 s, 462 pages / 0.8 s, 453 pages | 11.1 s, 383 pages | not measured |
| First page with a cold web process | 0.4 to 4.9 s, almost all of it starting the process | no process to start | not measured |
| Move to another page | median 1 to 4 ms, worst 11 ms | not needed | not measured |
| Picture of a page for the paper turn | median 30 to 35 ms, worst 56 ms; works with the view off the screen | median 5 to 8 ms | not measured |
| Memory | app 19 to 25 MB, page process 69 to 127 MB | app +1 to 2 MB, +145 MB for the long chapter | not measured |
| Same settings, same pages | yes, all books | yes, all books | not measured |
| Saved place after size, font, line, margin, night and rotation | found on its page every time, see below | found every time after size | not measured |
| Search | 950,000 units in 19 ms, Persian 584,000 in 240 ms, plus 50 ms to read the text | same text needed | own service |
| Selection given back as the same offsets | yes, Persian too | not built | yes |
| Tables, MathML, notes, the book's own CSS | shown | not shown; each would be our own layout code | shown |
| Offsets of the shared contract | the same sanitizer steps as the web, so the same numbers | line breaks of the source must be folded, so every offset needs a map | own locator format |
| License and cost | system framework | system framework | BSD-3-Clause. Four more packages (Zip, Fuzi, ZIPFoundation, SwiftSoup), against ADR22 |

Chosen: `WKWebView`. It is the only one of the two prototypes that shows tables, MathML and the book's CSS, it is about 70 times faster on the very long English chapter, and it keeps the offsets of the web reader. Readium also puts pages in a web view, so it would cost five packages and a second locator format without a new ability that this product needs now.

What failed or needs care:
- Places first got lost on zero-width joiners, which report a false box at a line end (1 of 27 in the Persian long chapter). They are skipped now; 27 of 27.
- In a table that crosses a page, 2 of 34 offsets were on the right page but before that page's "first letter", because cells stand side by side. Notes there open on the right page.
- Starting the web process costs more than setting the text. The reader shows blank paper and a spinner until then. Starting it earlier is not built.
- The pages are pictures only while turning. A turn needs the next page's picture ready, so a second web view prepares it.
- A very long Persian chapter takes 0.8 s to open and up to 2.7 s after a change of font.
- Not tested: a real iPad, iPadOS 17 to 26, memory pressure on an older iPad.

**Ink on EPUB.** Both modes of [04](04-READER-INK.md) were checked by asking how often words keep the shape a stroke was drawn around, after size 20 to 24 and after margin 48 to 96:

| Stroke around | English, size / margin | Persian, size / margin |
|---|---|---|
| 1 word | 29/30, 30/30 | 30/30, 30/30 |
| 4 words | 17/30, 19/30 | 21/30, 23/30 |
| 12 words | 4/30, 1/30 | 5/30, 7/30 |
| 60 words, a paragraph | 0/30, 0/30 | 0/30, 0/30 |

- Ink tied to words can only move safely with a mark on one word. A circle around a sentence, an arrow or a margin note breaks with nearly every change.
- A saved picture of the page as it was costs 70 to 440 KB a page and is always right, but then it is a picture and no longer the page being read.
- So free ink that follows the text cannot be promised. The iPad shows no pen on EPUB. The owner chooses between: (a) no ink, highlights and typed notes only; (b) ink on a page that is frozen at its size and font, kept as a picture when settings change; (c) ink only on blank sheets beside the text.
- **Decided by the owner, 2026-12-28:** (a) and (c) together, not as a setting. The page stays without a pen. A button in the bar opens a blank sheet beside the text; the pen tools show only while a sheet is open. A sheet belongs to a place in the text (`EpubLocator`), not to a page number, so it stays with its sentence when the type changes, and a small mark on the page opens it again. On a narrow screen it takes the lower half. Sheets show in the notebook and travel in the backup. Not built: it reuses the sheet of ADR43 after that work is merged.

**The reader, tested 2026-12-28** (iPad Pro 11-inch simulator, iPadOS 27.2, same busy Mac; generated books only):

- 18 of 18 UI tests pass: the 10 that existed for PDF and settings, and 8 new ones in `EpubReadingTests`. 64 of 64 Swift tests and 34 of 34 core tests pass. A Release build for a device compiles without signing.
- The paper turn on page pictures: median 16.7 ms a frame in both runs, longest 16.9 ms in one and 32.8 ms (one late frame) in the other. A turn makes one sound; a page that falls back makes none.
- A highlight from the web reader stands on the same words. A note with lost words stays, is marked and can be placed again.
- Not tested: a real iPad, iPadOS 17 to 26, published books, VoiceOver inside the pages, and the picker with a real EPUB (tests use the import hook).
- Known limits: a table much wider than the page is made smaller and then cut at the paper's edge. The first page waits for the web process, up to several seconds on the busy Mac. Text of EPUB books cannot be sent to the optional AI.

### Conflicts between sources, owner decision needed

1. Palette: **decided 2026-12-28.** The owner pointed to the Stitch design, whose values match the Notion page and `05-UI-UX.md` (`#192D42`, `#B39B68`, `#F8F4EB`, `#A65E48`, `#35332F`). The app uses these. The logo keeps the Brand Kit colors (`#081D49`, `#EFAC32`), so two navies sit side by side. The PRD color table is out of date.
2. EPUB ink is P0 in Notion, but the PRD says it is not a V1 promise. **Decided 2026-12-28:** no ink on the text, a blank sheet beside it; see the S03 result.
3. Release scope: the PRD's V1 is much smaller than all Notion P0 items.
4. PRD goal 5 saves for review in V1, while review itself comes later. The app only stores a flag.
5. Duplicate detection, VoiceOver and export are P1 in Notion but V1 acceptance in the PRD.
6. The browser extension has no purpose in any document.
7. Tagline: "Read. Think. Write. Remember." or "Read. Reflect. Remember."

### Notes from the Stitch export (16 screens, received 2026-12-28)

The export is not in this repository. Its screens use a navy rail, a two-page spread, a writable margin, Crimson Pro, Raleway and Caveat. The export has no Persian interface, no phone screens and no empty or error states. Terracotta text on ivory measures 4.4:1, below the 4.5:1 needed for small text, so warnings use a darker tone.

How the web app follows it, and where it differs on purpose:

- The interface is Persian, so the layout is mirrored: rail on the right, notes margin on the left.
- EPUB opens as two pages when each page is at least 14 em wide; otherwise as one. PDF shows one page.
- Review, global search, dictionary, journal, tags, collections and blank sheets are not built, so they have no button.
- The margin shows typed notes. Handwriting in the margin waits for spike S03.
- Persian book text uses Vazirmatn by default; Amiri is a choice. Titles without a cover image use Crimson Pro and Amiri.
- The logo stays the Brand Kit logo, not the "F" of the export.
