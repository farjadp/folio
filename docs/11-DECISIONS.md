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
| ADR37 | Accepted by the owner, 2026-12-28 | Each person runs a small sync server of their own, free, in their own Cloudflare account: a Worker, D1 for records, R2 for files. One server has one owner and no email, password or sign-up; devices join with one connection code. It is optional. This replaces the first proposal, one shared service on Supabase, which needed accounts, email, a monthly bill and somebody answerable for other people's data. CloudKit cannot reliably serve the website and the extension | `services/sync` and its tests in Cloudflare's local runtime; free limits and measurements in [13](13-ACCOUNT-SYNC.md), section 5. Tried once on Cloudflare without R2 (section 9). Open: book files there, whether R2 asks for a card, and the web reader's CSP (section 11) |
| ADR38 | Accepted by the owner, 2026-12-28 | Records, book files and device names are sealed on the device; the server cannot read them. The connection code opens the library on a new device. If the code and every device are lost, nobody can open what is on the server. ADR36's statement about encryption must be reviewed before an app with sync ships | `seal.test.ts`, vectors also checked with CryptoKit; `connect-v1.json` made with Python, not yet run in Swift |
| ADR39 | Built, not used by any app | Sync contract version 1: one record per row with a version vector; clients merge, the server refuses changes based on an old version. A missing row is never a delete. Notes keep conflict copies; an unseen edit beats a delete. Margins, sheets and the text boxes, pictures and stickers on them are records too, and strokes join by id. Of two texts in one box, both stay. Notebooks too: pages are joined field by field, two texts of one page both stay, and a book, sheet or notebook deleted on one device and edited unseen on another returns whole (owner, 2026-12-28). A browser extension may add a book and nothing else | `sync.test.ts` and `fixtures/sync-v1.json`, `packages/sync` tests; results in [13](13-ACCOUNT-SYNC.md), section 9. Open: Swift |
| ADR43 | Built on the iPad | **Margin and inserted sheets.** One margin belongs to each printed opening (pages 2 and 3 share one), several sheets to one page. Their ink is a record of its own, `SheetStroke`, not an `InkStroke` with one more field: old code would have drawn that on the book page. The margin lies at the end side of the book, right for an English book and left for a Persian one, whatever the language of the app: there the next page lies, and a reader's note follows the line it answers. One button moves it to the other side, for a left hand. Width, side and open or closed are settings of the device, not data. Without 260 points for the margin and 600 for the book, for example in portrait, it opens over the book as a panel | `margins.test.ts`, `MarginsTests`, `MarginLibraryTests`, `MarginTests` (UI). A library and a backup made by version 0.1.0 open with nothing lost, and 0.1.0 opens a new backup without the margins. Open: real iPad and Pencil. The web reader and 0.1.0 do not keep margins when they write a backup again |
| ADR44 | Built on the iPad | **Two ways to write.** The calm paper is the default. One switch, "Advanced tools", adds text boxes, pictures and stickers to the margin and to inserted sheets, and is remembered. Switching hides nothing: in simple mode the items are there and lie still. An item is a record of its own, `SheetItem`, under the ink of its sheet. It is moved, sized and turned with handles, by finger or Pencil; ink and items share one Undo. A picture is kept as a copy of at most 2048 points a side, without place, camera or date, named after its checksum. The app asks for no access to the photo library. In a backup the pictures are `pictures/<sha256>` and are not in the manifest, so older code does not look for them. **Handwriting.** The reader's own typed words use Hilda, a purchased font the owner chose; one switch in the reader's appearance menu turns it off. Quotes keep their font. The licence does not allow passing the file on, so it is git-ignored in `apple/App/Hand/`, and the app also builds and works without it. Records say "hand", "book" or "plain", never the name of a font. The flag of Iran is always the lion and sun | `items-v1.json`, `margins.test.ts`, `MarginsTests`, `ItemLibraryTests` (database 3 to 4, metadata, 96-megapixel picture, a disk that is really full, damaged picture), `ItemTests` (UI, with and without the font). 0.1.0 and the first margin version open a new backup without the items. Open: real iPad and Pencil; **before a public release the font licence must cover an app** |
| ADR50 | Built on the iPad | **Notebooks that belong to no book.** They stand in the library on a shelf of their own, "Notebooks" («دفترها»), beside "Books". The list of what was written beside books keeps its name, "Notes" («یادداشت‌ها»). **Records of their own.** A notebook could have been a book without a file, or a sheet without a book. Older code would have shown the first as a broken book and refused the second as damage, so there are three new records, and ink and items keep the shape they have beside a book. **One writing engine.** `PaperView`, `InkBook`, `ItemLayer`, `InkBar` and `WritingTools` serve both; a notebook only gives them another line height and a page shape. A page has the shape of A4 and grows when it is full: a page that ends in the middle of a sentence would need rules for moving ink. **The page turns** with the sheet of the PDF reader, under the finger or by a button, and fades with Reduce Motion; after the last page the button adds one. A new notebook takes its direction from its name: Persian names open from the right. **Nothing goes by one tap.** Delete asks, offers Undo, and keeps the notebook for 30 days. A page is put away, not deleted; erasing it is a second step in the list of pages. **Search** covers names, titles, typed text and text boxes, not ink, and leaves out pages that were put away. **PDF** is made only on request and goes to the share sheet of the system: white paper in every theme, typed words stay text. Later: a link from a page to a place in a book (it needs a picker for the place, a mark on the paper and a rule for a book that is gone), vocabulary cards, notebooks in the web reader | `notebooks.test.ts`, `notebooks-v1.json`, `NotebooksTests`, `NotebookLibraryTests` (databases 2, 3 and 4 to 5, backup of version 4, torn write-ahead log, failed transaction, damaged backup), `NotebookTests` (UI). 0.1.0 and the version with sheets open a new backup without the notebooks and leave a newer database alone. Open: real iPad and Pencil; notebooks with hundreds of pages; **a PDF contains the letters of Hilda that it uses, so check whether the licence of the font allows that before a public release** |
| ADR54 | Built on the web, tested against the local server | **The web reader connects to the owner's own server, and its security policy stays closed.** The address is given when the reader is built (`FOLIO_SYNC_SERVER`), and only that origin is added to `connect-src`. Allowing `https:` would let everyone type an address, but would also give a hostile book a way out. The price: the reader on the public site has no sync. **Opening a book is not reading on:** while connected, a place is saved only when the reader moves. **The code stays on the page until its last five characters are typed,** instead of being shown one single time; a connected device can always show it again. **Files come when a book is opened.** **What the web cannot show** (margins, sheets, placed items, notebooks) is kept, passed on and counted, never changed. The page speaks Persian and English; the rest of the reader is still Persian only | `apps/web/e2e/sync.mjs` 15 of 15, `apps/web/test` 26; [13](13-ACCOUNT-SYNC.md), sections 8 to 10. Open: Cloudflare with R2, Safari, Firefox, pairing with the iPad app |

| ADR40 | Built, open to change | The website is `apps/site`: Vite, React, TypeScript and Tailwind, written to plain HTML at build time. Next.js is the owner's default, but the site has no server work, the reader already uses Vite and React, and a strict policy without inline scripts is simpler this way. Pages for visitors carry no React, only a small script for the book, the theme and the language. The built reader is copied to `/read/`, so site and reader share one address and no sign-in. Sync screens, for a server that each person runs, talk to one `SyncService`; no real one exists, so the build shows "coming" and has no form | `apps/site/test`, `apps/site/e2e/run.mjs`: the text without JavaScript, no outside request, no fake service in the build |
| ADR41 | Built | The iPad app sets the look. Web reader and site take its colors, faces, corners, order and words. Raleway and Caveat are gone from the web, because the iPad does not use them. What only the web has stays. Exception, by the owner: own words in notes are in a handwriting font, Hilda by default, and Persian print on the site is in Farhang instead of Amiri | Table in `14-SITE-AND-LOOK.md`; web browser tests |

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

### Conflicts between sources, owner decision needed

1. Palette: **decided 2026-12-28.** The owner pointed to the Stitch design, whose values match the Notion page and `05-UI-UX.md` (`#192D42`, `#B39B68`, `#F8F4EB`, `#A65E48`, `#35332F`). The app uses these. The logo keeps the Brand Kit colors (`#081D49`, `#EFAC32`), so two navies sit side by side. The PRD color table is out of date.
2. EPUB ink is P0 in Notion, but the PRD says it is not a V1 promise. It waits for S03.
3. Release scope: the PRD's V1 is much smaller than all Notion P0 items.
4. PRD goal 5 saves for review in V1, while review itself comes later. The app only stores a flag.
5. Duplicate detection, VoiceOver and export are P1 in Notion but V1 acceptance in the PRD.
6. The browser extension has no purpose in any document.
7. Tagline: "Read. Think. Write. Remember." or "Read. Reflect. Remember."

### Notes from the Stitch export (16 screens, received 2026-12-28)

The export is not in this repository. Its screens use a navy rail, a two-page spread, a writable margin, Crimson Pro, Raleway and Caveat. The export has no Persian interface, no phone screens and no empty or error states. Terracotta text on ivory measures 4.4:1, below the 4.5:1 needed for small text, so warnings use a darker tone.

How the web app follows it, and where it differs on purpose (since ADR41 the iPad app comes first and the export second, so Raleway and Caveat are no longer used):

- The interface is Persian, so the layout is mirrored: rail on the right, notes margin on the left.
- EPUB opens as two pages when each page is at least 14 em wide; otherwise as one. PDF shows one page.
- Review, global search, dictionary, journal, tags, collections and blank sheets are not built, so they have no button.
- The margin shows typed notes. Handwriting in the margin waits for spike S03.
- Persian book text uses Vazirmatn by default; Amiri is a choice. Titles without a cover image use Crimson Pro and Amiri.
- The logo stays the Brand Kit logo, not the "F" of the export.
