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
| ADR42 | Built | One app for iPad and iPhone. The layout follows the size classes, never the device: `wide` is the iPad as it was, `tall` a narrow window, `low` one with little height. On a small screen one page is open. **Zoom and page turn share one finger:** at rest it turns the page; on an enlarged page it moves the page, and turns it when no more words lie in that direction. The enlargement goes along to the next page. Two taps make the lines fill the width, a tap on the outer fifth turns, a tap in the middle hides the bars. On its side a phone shows the page as wide as the screen. **Drawing with a finger is a choice:** on a device without Pencil the pen asks once; then one finger draws, two move and enlarge, the arrows turn. No stored shape changed | What was wrong before: [iphone-audit](iphone-audit.md). `PhoneTests`, and the iPad suites that apply; results below |
| ADR45 | Built, two owner choices open | Page sound comes back after the system stops the audio engine, and is louder. The file picker accepts every file and Folio explains what it refuses. A file sent from another app is always a copy (`LSSupportsOpeningDocumentsInPlace` is false), opens after it is saved, and the copy is deleted | See "ADR45" below |

### Result on iPhone, 2026-12-28

Xcode 27.3, simulators only. The suite has 21 UI tests; those written for the other layout are skipped.

| Device | Result |
|---|---|
| iPhone 17, iOS 27.2 | 18 passed, 3 skipped |
| iPad Pro 13-inch (M5), iPadOS 27.2 | 14 passed, 7 skipped |
| iPhone SE (3rd generation), iOS 26.5 | Full run: 15 passed, 3 failed, 3 skipped. The three were corrected (two in the tests, one in how a message is read by VoiceOver) and then passed; the full suite was not run again there |
| iPhone 18 Pro Max, iOS 27.2 | Only the English tour on its side, on an earlier build, looked at by eye |

`swift test --package-path apple/FolioKit`: 9 passed. A Release build for a real device compiles without signing; it contains no test hooks.

**Not tested:** a real iPhone (feel of the turn, sound, heat, memory), a foldable iPhone, spoken VoiceOver, a hardware keyboard on the phone, large and scanned books on the phone, a real AI key.

**Known limits on a phone:** on its side, the bars for selection and pen lie over the lower part of the page, which can be scrolled. There, a page link in an AI answer closes the panel, and the answer is gone. Apple's audit runs without the contrast and text size checks.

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

How the web app follows it, and where it differs on purpose:

- The interface is Persian, so the layout is mirrored: rail on the right, notes margin on the left.
- EPUB opens as two pages when each page is at least 14 em wide; otherwise as one. PDF shows one page.
- Review, global search, dictionary, journal, tags, collections and blank sheets are not built, so they have no button.
- The margin shows typed notes. Handwriting in the margin waits for spike S03.
- Persian book text uses Vazirmatn by default; Amiri is a choice. Titles without a cover image use Crimson Pro and Amiri.
- The logo stays the Brand Kit logo, not the "F" of the export.

### ADR45, sound and adding books, 2026-12-28

Xcode 27.3, iPad Pro 11-inch (M5) simulators with iPadOS 27.2. No real iPad.

**Sound: what was wrong.** Tests now read the level at the output of the mixer, not the number of requests.

| Moment | Before | Now |
|---|---|---|
| First and later turns (loudest 0.1 s) | -28 to -30 dBFS | -21 to -26 dBFS |
| Turn after an interruption, a route change or a restart of the audio service | silent until the app was started again | same as the first turn |
| Rain after the same three | silent until the next turn | comes back by itself |
| Samples over full scale | 0 | 0, also for two quick pages at full volume |

- The players of an `AVAudioEngine` that was cut off stayed silent when it ran again. Folio now makes a new engine. The three events are imitated in the tests: the engine is stopped and the system's notification is posted.
- The page has the same peak as before, but its few loud crackles are rounded off, and the volume slider follows hearing. The ambience did not change.
- Silent Mode mutes Folio, because the audio category is `ambient`. An app cannot read Silent Mode, so the settings have "Play a page" and say where to look. Whether the owner's iPad was silent for this reason is not known.

**Adding: what was wrong.** Seen in a Release build with the system's own picker.

- A PDF without the `.pdf` ending and every EPUB were gray in the picker, with no reason given. Now they can be chosen, and the bytes decide.
- The picker allowed several files, so a tap only marked a file and "Open" had to follow. A screenshot from the owner's iPad shows this: nothing marked, "Open" gray, EPUB gray. That the owner missed "Open" or chose an EPUB is likely, not confirmed. Now "Add PDF" takes one file and one tap adds it, because one book at a time is the usual case. Several files at once are behind a long press on the same button. Dropping also takes several.
- An EPUB can be chosen and the reader is told that Folio for iPad cannot open it yet. `BookFiles.swift` holds the accepted types and every reason in one place, so a new format changes that file, `CFBundleDocumentTypes` and the library.
- Of three refused files only one was reported. Now one message names every file and its reason. An error of the picker, a dropped file that never came, and a library that could not be opened also have a message.
- A file that waits for a download no longer holds up saving notes, and Cancel works while it waits.
- Ordinary, scanned, Persian-named and 240 MB files, `.PDF`, several at once, and a PDF locked only against changes were accepted. A PDF with a password was refused with its reason.

**From Telegram.** Checked with a small sender app that opens the same system share sheet; Telegram itself was not used.

- With opening in place, Folio got the other app's own file. Now iPadOS makes a copy in `tmp/com.ashavid.folio-Inbox` (older documentation says `Documents/Inbox`; both are cleaned). Folio is in the share sheet either way.
- The book opens with "Saved in your library". If another book or a form is open, a message offers "Read it" instead. The same file twice says so. The copy is deleted after every result.
- Limit: when several files are shared at once, iPadOS gave Folio only one. A file without the `.pdf` ending does not offer Folio in the share sheet; use Files and "Add PDF".
- Before this change every shared book opened one more window. Now the open window is used.
- Paste is offered when a PDF was copied. Drag and drop goes through the same code as paste.

**Not tested:** a real iPad and its speaker, Silent Mode, a real phone call or headphones, Telegram, iCloud Drive or another cloud provider with a file that is not downloaded, and a drag from another app.

**Owner choices**

1. Page sound in Silent Mode. Recommended: keep it muted, as for other quiet effects. The other way is the `playback` category.
2. A share extension. It would take several files at once and files without an ending, and save them without leaving Telegram. It needs a new app identifier and an app group in the owner's Apple account, and one more target to maintain. Recommended: wait until one book at a time is a real nuisance.
