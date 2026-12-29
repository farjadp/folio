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
| ADR39 | Built; used by the web reader (ADR54), the iPad and iPhone app (ADR56) and the extension (ADR52) | Sync contract version 1: one record per row with a version vector; clients merge, the server refuses changes based on an old version. A missing row is never a delete. Notes keep conflict copies; an unseen edit beats a delete. Margins, sheets and the text boxes, pictures and stickers on them are records too, and strokes join by id. Of two texts in one box, both stay. Notebooks too: pages are joined field by field, two texts of one page both stay, and a book, sheet or notebook deleted on one device and edited unseen on another returns whole (owner, 2026-12-28). A browser extension may add a book and nothing else | `sync.test.ts` and `fixtures/sync-v1.json`, `packages/sync` tests; results in [13](13-ACCOUNT-SYNC.md), section 9. Open: Swift |
| ADR40 | Built, open to change | The website is `apps/site`: Vite, React, TypeScript and Tailwind, written to plain HTML at build time. Next.js is the owner's default, but the site has no server work, the reader already uses Vite and React, and a strict policy without inline scripts is simpler this way. Pages for visitors carry no React, only a small script for the book, the theme and the language. The built reader is copied to `/read/`, so site and reader share one address and no sign-in. Sync screens, for a server that each person runs, talk to one `SyncService`; no real one exists, so the build shows "coming" and has no form | `apps/site/test`, `apps/site/e2e/run.mjs`: the text without JavaScript, no outside request, no fake service in the build |
| ADR41 | Built | The iPad app sets the look. Web reader and site take its colors, faces, corners, order and words. Raleway and Caveat are gone from the web, because the iPad does not use them. What only the web has stays. Exception, by the owner: own words in notes are in a handwriting font, Hilda by default, and Persian print on the site is in Farhang instead of Amiri | Table in `14-SITE-AND-LOOK.md`; web browser tests |
| ADR42 | Built | One app for iPad and iPhone. The layout follows the size classes, never the device: `wide` is the iPad as it was, `tall` a narrow window, `low` one with little height. On a small screen one page is open. **Zoom and page turn share one finger:** at rest it turns the page; on an enlarged page it moves the page, and turns it when no more words lie in that direction. The enlargement goes along to the next page. Two taps make the lines fill the width, a tap on the outer fifth turns, a tap in the middle hides the bars. On its side a phone shows the page as wide as the screen. **Drawing with a finger is a choice:** on a device without Pencil the pen asks once; then one finger draws, two move and enlarge, the arrows turn. No stored shape changed | What was wrong before: [iphone-audit](iphone-audit.md). `PhoneTests`, and the iPad suites that apply; results below |
| ADR43 | Built | **Margin and inserted sheets.** One margin belongs to each printed opening (pages 2 and 3 share one), several sheets to one page. Their ink is a record of its own, `SheetStroke`, not an `InkStroke` with one more field: old code would have drawn that on the book page. The margin lies at the end side of the book, right for an English book and left for a Persian one, whatever the language of the app: there the next page lies, and a reader's note follows the line it answers. One button moves it to the other side, for a left hand. Width, side and open or closed are settings of the device, not data. Without 260 points for the margin and 600 for the book, for example in portrait, it opens over the book as a panel | `margins.test.ts`, `MarginsTests`, `MarginLibraryTests`, `MarginTests` (UI). A library and a backup made by version 0.1.0 open with nothing lost, and 0.1.0 opens a new backup without the margins. Open: real iPad and Pencil. The web reader and 0.1.0 do not keep margins when they write a backup again |
| ADR44 | Built | **Two ways to write.** The calm paper is the default. One switch, "Advanced tools", adds text boxes, pictures and stickers to the margin and to inserted sheets, and is remembered. Switching hides nothing: in simple mode the items are there and lie still. An item is a record of its own, `SheetItem`, under the ink of its sheet. It is moved, sized and turned with handles, by finger or Pencil; ink and items share one Undo. A picture is kept as a copy of at most 2048 points a side, without place, camera or date, named after its checksum. The app asks for no access to the photo library. In a backup the pictures are `pictures/<sha256>` and are not in the manifest, so older code does not look for them. **Handwriting.** The reader's own typed words use Hilda, a purchased font the owner chose; one switch in the reader's appearance menu turns it off. Quotes keep their font. The licence does not allow passing the file on, so it is git-ignored in `apple/App/Hand/`, and the app also builds and works without it. Records say "hand", "book" or "plain", never the name of a font. The flag of Iran is always the lion and sun | `items-v1.json`, `margins.test.ts`, `MarginsTests`, `ItemLibraryTests` (database 3 to 4, metadata, 96-megapixel picture, a disk that is really full, damaged picture), `ItemTests` (UI, with and without the font). 0.1.0 and the first margin version open a new backup without the items. Open: real iPad and Pencil; **before a public release the font licence must cover an app** |
| ADR45 | Built, two owner choices open | Page sound comes back after the system stops the audio engine, and is louder. The file picker accepts every file and Folio explains what it refuses. A file sent from another app is always a copy (`LSSupportsOpeningDocumentsInPlace` is false), opens after it is saved, and the copy is deleted | See "ADR45" below |
| ADR46 | Built from spike S03 | EPUB on the iPad is set by `WKWebView` with CSS columns, with book scripts off, no network and our own allowlist. TextKit and Readium were compared and not chosen. The paper page turn of ADR34 is kept, on pictures of the page. Freehand ink on the text is not built; a sheet beside it is (ADR48) | [S03 result](#s03-result-epub-on-the-ipad-2026-12-28), `apple/Spikes/epub` |
| ADR47 | Built | The EPUB reader on the iPad keeps a place as an offset in the text of a chapter, never as a page number. Page numbers count inside the chapter, the bar shows the percent of the whole book. The visible page is live text; a second, hidden page draws pictures of the current, next and previous opening for the turning paper. A note whose words are not found is never moved by itself: it stays in the list with a mark until the reader selects its new place. A web address in a book opens only after a question that shows it in full. The type settings are kept on the iPad, not in the backup | `apple/App/EpubReader.swift`, `EpubPages.swift`, `EpubReaderView.swift` |
| ADR48 | Built, simulator only | An EPUB page has no pen. One button in the bar opens a blank sheet beside the text; the pen tools show only while a sheet is open. A sheet is the `MarginSheet` of ADR43 with an `EpubLocator` as its anchor, so it stays with its words when the type changes and needs no new stored shape. A small mark lies in the outer page margin beside its line. On an upright or narrow screen the sheet takes the lower half | See "ADR48" below, `apple/App/EpubSheet.swift` |
| ADR49 | Built | iPhone testers get the same app as iPad testers: one App Store Connect record, one universal build, internal testing only. The first build with iPhone is 0.1.0 (2). It does not contain margins, the new sound and import, EPUB or notebooks | Checked on 2026-12-28 with Xcode 27.3, on simulators with 27.2 only: `swift test` 9 passed; UI tests on iPhone 17 18 passed, 3 skipped, and on iPad Pro 13-inch (M5) 14 passed, 7 skipped, none failed; iPhone screenshots of library, reader, settings and pen looked at in Persian and English. The signed Release archive lists device families 1 and 2, version 0.1.0, build 2, no encryption of its own, no background modes and no test hooks. Uploaded on 2026-12-28 after the owner's approval. App Store Connect processed it, lists the device family as iPhone and iPad, asked no export question, and gives it to the existing internal group with its one tester; a Persian "What to Test" is saved. Not yet installed on a real iPhone |
| ADR50 | Built on the iPad | **Notebooks that belong to no book.** They stand in the library on a shelf of their own, "Notebooks" («دفترها»), beside "Books". The list of what was written beside books keeps its name, "Notes" («یادداشت‌ها»). **Records of their own.** A notebook could have been a book without a file, or a sheet without a book. Older code would have shown the first as a broken book and refused the second as damage, so there are three new records, and ink and items keep the shape they have beside a book. **One writing engine.** `PaperView`, `InkBook`, `ItemLayer`, `InkBar` and `WritingTools` serve both; a notebook only gives them another line height and a page shape. A page has the shape of A4 and grows when it is full: a page that ends in the middle of a sentence would need rules for moving ink. **The page turns** with the sheet of the PDF reader, under the finger or by a button, and fades with Reduce Motion; after the last page the button adds one. A new notebook takes its direction from its name: Persian names open from the right. **Nothing goes by one tap.** Delete asks, offers Undo, and keeps the notebook for 30 days. A page is put away, not deleted; erasing it is a second step in the list of pages. **Search** covers names, titles, typed text and text boxes, not ink, and leaves out pages that were put away. **PDF** is made only on request and goes to the share sheet of the system: white paper in every theme, typed words stay text. Later: a link from a page to a place in a book (it needs a picker for the place, a mark on the paper and a rule for a book that is gone), vocabulary cards, notebooks in the web reader | `notebooks.test.ts`, `notebooks-v1.json`, `NotebooksTests`, `NotebookLibraryTests` (databases 2, 3 and 4 to 5, backup of version 4, torn write-ahead log, failed transaction, damaged backup), `NotebookTests` (UI). 0.1.0 and the version with sheets open a new backup without the notebooks and leave a newer database alone. Open: real iPad and Pencil; notebooks with hundreds of pages; **a PDF contains the letters of Hilda that it uses, so check whether the licence of the font allows that before a public release** |
| ADR52 | Built; the web reader and the iPad and iPhone app make its add code | A Chrome extension (Manifest V3) sends the PDF or EPUB of the current tab to the owner's server with the add-only code of ADR39, through the same `Sender`. It has no standing access to any site: `activeTab` for the tab, and optional access, asked for by a click and given back after one file, for a link on another site and a file on the disk. A file that a page made itself (`blob:`) must be saved first: Chrome 159 hides such a tab. Without a server the reader saves the file by hand; the hand-over to the web reader in the first plan is not used, because it needs access to one more site. "Already sent" means sent from this browser: the extension cannot see the library, so it cannot know more | `apps/extension`: 23 unit and 20 end-to-end tests in Chrome 159 and Chromium 151 with the real server code on one Mac; [13](13-ACCOUNT-SYNC.md), section 6. Open: Chrome's own permission question and right-click menu were not pressed by a test; Cloudflare with R2; Firefox and Safari; a store |
| ADR53 | Built, web and iPad | A PDF whose first five pages hold fewer than 100 letters, like a scan, takes its direction from the title and the file name as well: one of them in Persian is enough. With more text the text alone decides. The guess is made once, when a book is added; books already in the library are not changed. A Persian book with only Latin names, or whose text layer holds wrong Latin letters, still opens left to right. The reader corrects it under Details, "Pages turn", on the web «جهت ورق زدن» | `guessPdfDirection` in both cores with the same cases, `testAScanTakesItsDirectionFromItsNames`, web e2e. The limit of 100 is a choice, not measured on real books |
| ADR54 | Built on the web, tested against the local server | **The web reader connects to the owner's own server, and its security policy stays closed.** The address is given when the reader is built (`FOLIO_SYNC_SERVER`), and only that origin is added to `connect-src`. Allowing `https:` would let everyone type an address, but would also give a hostile book a way out. The price: the reader on the public site has no sync. **Opening a book is not reading on:** while connected, a place is saved only when the reader moves. **The code stays on the page until its last five characters are typed,** instead of being shown one single time; a connected device can always show it again. **Files come when a book is opened.** **What the web cannot show** (margins, sheets, placed items, notebooks) is kept, passed on and counted, never changed. The page speaks Persian and English; the rest of the reader is still Persian only | `apps/web/e2e/sync.mjs` 17 of 17, `apps/web/test` 26; [13](13-ACCOUNT-SYNC.md), sections 8 to 10. Open: Cloudflare with R2, Safari, Firefox, pairing with the iPad app |
| ADR55 | Built, no real provider used yet | **Drawn covers.** With the reader's own OpenAI or Google key, Folio asks for a minimal pen sketch for a book. The owner approved four looks: ivory, night, color spot, landscape. The model gives only black lines on white. Folio turns them into ink on clear ground and adds paper, color, frame, title, author and language itself, so every cover belongs to the same shelf and Persian letters are always right. Changing the look needs no new drawing, except between an object and a landscape. Off until AI is on and a key is there; every drawing is started by the reader, nothing is tried again by itself, and the first one asks and names the cost. Only title, author, the reader's own words and a sample drawing of ours are sent, never text or pages of the book. Nothing is drawn by itself when a book is added; "Draw covers" goes through all books without one. The first cover is read again from the book's own file, so it is not stored twice. New optional field `coverStyle` inside the stored book; no table, column or database version changes. Keys, titles and prompts are never logged | `App/CoverStudio.swift`, `FolioAI/Cover.swift`, `FolioLibrary/InkArt.swift`; `AITests`, `InkArtTests`, `CoverTests` on iPad and iPhone with a staged answer. **Open:** how close a real model comes to the approved hand, its price, and how Google says no. Limit: a title changed later in "Details" does not change the letters on a drawn cover; draw it again |
| ADR56 | Built on iPad and iPhone, local server only | **The reader's own server.** The contract of ADR39 in Swift, with CryptoKit only. Optional, one page in Settings; no account, no background mode. Files come when a book is opened. An unknown record type waits beside the library and is never lost. **Not yet run on a real device or against Cloudflare.** The number is 56 because 53 to 55 were taken meanwhile | See "ADR56" below |

For every final ADR record context, alternatives, chosen option, consequences, evidence, date and superseded decision. Do not claim candidate stack is approved. No market or revenue decisions requested. Design reference assets and exact device/SDK details still missing from repository package.

## Records from the first build, 2026-12-28

| ID | Status | Decision / question | Evidence |
|---|---|---|---|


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

### Build 0.1.0 (4) for TestFlight, 2026-12-29

The merged app (3f1d995); app code differs only in the build number (232d262). The owner's purchased handwriting font is in this build and not in git.

- The full suites were run on 3f1d995, see "Build 4 together". Here only a short part was repeated: iPhone 17, iOS 27.2, 6 passed; iPad Pro 13-inch (M5), iPadOS 27.2, 5 passed, 1 failed; one server test was skipped on each, because the local server was not running. The failure is `EpubSheetTests.testASheetStaysWithItsWords`, "no mark was found". The picture of the test shows the mark at its line. The test looks for it by tapping down the page and leaves out 42 to 56 percent of the height, where the arrow lies; on this larger screen the mark is at 45 percent. A fault of the test; it is not changed yet.
- Update over build 3, iOS 27.2 simulators, iPad Pro 13-inch and iPhone 17: build 3 wrote a library with two PDFs, an EPUB, a note, three strokes and on the iPad a stroke in the margin. The Release build 4 was installed over it. The database went from version 4 to 6; every row and every book file is the same. On the iPad the book, note, page ink and margin were also looked at in the app.
- Archive: build 4, device families 1 and 2, iOS 17 and later, the font inside, no test hooks, no background modes, no key.
- Privacy manifest: UserDefaults is the only listed API that the app uses. The camera text, English and Persian, says what the QR scanner does. There is no local network text: Folio connects over https to the server the reader names, and does not look for devices. Plain http is accepted only for this same device. Someone who names a server in their own home network gets the system's question without our words.
- **Encryption.** The app now seals sync data with AES-GCM and derives keys with HKDF, only through CryptoKit, with no library of others. Apple says that encryption built into the operating system is typically exempt from the upload of export documents ([Apple](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations)), so `ITSAppUsesNonExemptEncryption` stays `false`. App Store Connect asked no export question. This is our reading of Apple's page, not legal advice. **Open before any public release:** the same page says that exempt encryption may call for a year-end self-classification report to the U.S. government. The owner must clear that.
- Uploaded on 2026-12-29 and processed. It is in the internal group Folio Team with its one tester, with a "What to Test" in Persian and English. No external testers, nothing submitted.
- Not in this build: later work for iOS 26. Some checks fail on iOS 26.2; iOS 27 is the tested version.
- Not tested: a real iPhone or iPad, a real camera, audible sound, a server on Cloudflare, a real provider for drawn covers.

### Build 0.1.0 (3) for TestFlight, 2026-12-28

The merged app (39a98e9); app code differs only in the build number. The owner's purchased handwriting font is in this build and not in git.

- `swift test --package-path apple/FolioKit`: 91 passed (53, 29 and 9 in its three test bundles). UI tests with the font, a chosen part of the suite: iPhone 17, iOS 27.2, 7 of 7 passed; iPad Pro 13-inch (M5), iPadOS 27.2, 9 of 10 passed. The full suite was not run again.
- The failure is `testPersianBox`, 3 of 4 runs. In the two failed runs looked at, the test taps the margin button half a second after it turns the iPad, while the screen is still turning, and that tap has no effect. With a pause of two seconds, 9 of 9 taps opened the margin. Taken as a fault in the timing of the test; the test is not changed yet.
- Looked at by eye: library, margin, advanced tools, EPUB, on both devices; Hilda in Persian (پ چ ژ گ, half-space, digits) and English.
- Archive: build 3, device families 1 and 2, the font inside, no test hooks, no background modes, no encryption of its own.
- Uploaded and processed on 2026-12-28; in the internal group with its one tester, with a Persian "What to Test". No external testers, nothing submitted.
- Not in this build: ADR53, the direction of scanned PDFs (5577696). "What to Test" names that defect.
- Not tested: a real iPhone or iPad, audible sound, an update over build 2 with a real library.

### Swapped letters in Persian PDFs on the web, found and fixed 2026-12-28

"Search inside EPUB and PDF" failed at the quote of a Persian PDF. The test was right. The PDF was right too: it says that the lam-alef glyph stands for ل then ا. pdf.js 6.5.438 turns right-to-left text around letter by letter, so the two letters inside that one glyph changed places: "اطلاعات" was read as "اطالعات". Search, selection and quotes were wrong in every PDF that stores the glyph this way, not only on a Mac.

- pdf.js has fixed it (issue 16880, pull request 22521), but no release has the fix yet. `apps/web/scripts/pdf-worker.mjs` makes the same changes to the worker when the app is built. The build stops if they no longer fit. Delete the script when a release has the fix.
- The test now also reads a small hand-written PDF with such a glyph, so it does not depend on the fonts of the machine.
- 20 of 20 pass with Chromium 153, the build Playwright 1.63.0 asks for (1243), and with Chromium 151 (1234). Without the fix the test fails on both.
- Quotes saved from such a PDF before the fix keep the swapped letters. Their place on the page is right.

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
- **Decided by the owner, 2026-12-28:** (a) and (c) together, not as a setting. The page stays without a pen. A button in the bar opens a blank sheet beside the text; the pen tools show only while a sheet is open. A sheet belongs to a place in the text (`EpubLocator`), not to a page number, so it stays with its sentence when the type changes, and a small mark on the page opens it again. On a narrow screen it takes the lower half. Sheets show in the notebook and travel in the backup. Built as ADR48, see below.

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
6. The browser extension has no purpose in the product documents. ADR52 gives it one: adding a book. The card D04 on the Build Board still waits for the owner.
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

### ADR48, a sheet beside EPUB text, 2026-12-28

- **Where a sheet lies.** With selected words, at those words; otherwise at the first words of the open page. Several sheets can lie at one place and have one mark. When the words are not found, the sheet stays at the last known place in the chapter.
- **Opening and closing.** The bar button opens the sheet of the open page, or makes one when there is none. The mark, the notes beside the book and the notebook open it too. When the reader turns on, the sheet stays open and offers "Go to page".
- **Room.** Beside the text in wide landscape, with the width the margin has; otherwise in the lower half. While typing in the lower form the sheet covers the text, because the keyboard takes the rest. A phone on its side is too low for a sheet and says so.
- **One engine.** Paper, ink, text boxes and pictures are those of ADR43 and ADR44. Head, paper choice and foot are shared by both in `SheetPieces.swift`.
- **Storage.** No new shape, no new database version, no new key in the backup. A sheet with an EPUB anchor was already covered by `testASheetWithAnEpubPlaceSurvivesABackup`.
- **Known limits.** The width beside the text has no handle; it follows the margin of a PDF. The web reader does not show these sheets.

Evidence, simulators with iOS and iPadOS 27.2, generated books only:

- UI tests: iPad Pro 11-inch (M5) 52 passed and 13 skipped, iPhone 17 38 passed and 27 skipped, none failed. The skipped ones belong to the other device. `EpubSheetTests` has five: a sheet keeps its words after larger type and is opened by its mark, several sheets and removal, upright, night, phone.
- FolioKit 96 passed, `packages/core` 58 passed. Release build for a device, unsigned: succeeds.
- Looked at in English and Persian, upright and landscape, light and night.
- Not tested: a real iPad or iPhone, a real Apple Pencil, published books.

### ADR42 to ADR47 together, 2026-12-28
Built on four branches and merged. Where two of them wanted different things:

- **The margin on a small screen** opens over the book, never beside it, with a pen of its own in its head. A phone on its side is too low for it: the button is away there, and a jump from the notebook says to turn the phone upright. The open margin waits and comes back with everything in it.
- **EPUB on a small screen** has the bars, sheets and taps of ADR42.
- **A short tap with the pen is a dot**, on the page and on the margin, also while a finger waits 120 ms for a second one.
- **Drawing with a finger** asks once on a phone, whether the pen was taken in the reader or in the margin.
- Texts say "device" and "book" where they said "iPad" and "PDF".

Found by testing the parts together, and fixed:

- A page that was let go early sometimes turned anyway, in both readers. After a busy moment UIKit brings all missed touches in one event with a late time, so a rested finger looked like a flick. The single samples are read now, and a test stalls the app in the middle of a drag.
- Closing focus on a phone put an EPUB on another page: pages were counted while the page still lay in its old size.

Evidence, Xcode 27.3, simulators with iOS and iPadOS 27.2:

- UI tests: iPad Pro 11-inch (M5) 48 passed, iPhone 17 37 passed, none failed. 12 and 23 were skipped because they belong to the other device. `SoundTests` ran muted: the probe measures before a last mixer that lets nothing through.
- FolioKit 91 passed, `packages/core` 49 passed. Release build for a device, unsigned: succeeds without the handwriting font.
- Update: the app of 69bc1bd with two books, a bookmark, a highlight, ink, a position and a session was replaced by the merged app. The database went from 2 to 4 with all of it and the book files unchanged. Done before the two fixes above, which do not touch storage. A test also takes a 0.1.0 library with an EPUB, a margin and a picture through a backup.
- Web end-to-end: 19 of 20. "Search inside EPUB and PDF, honest message for a scan" also fails on 69bc1bd. Fixed later the same day, see "Swapped letters in Persian PDFs on the web" above.
- Not tested: a real iPad or iPhone, a real Apple Pencil, the Hilda font in this build.
- Fixed after this merge: scanned Persian PDFs opened left to right (ADR53), and the web read lam-alef in Persian PDFs in the wrong order. With both merged: FolioKit 94, `packages/core` 58 and web end-to-end 21 of 21 (Chromium build 1234, not the pinned 1243), import and phone UI tests on iPhone 17 15, Release build. Not tried again on the real scanned books.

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
- The picker allowed several files, so a tap only marked a file and "Open" had to follow. A screenshot from the owner's iPad shows this: nothing marked, "Open" gray, EPUB gray. That the owner missed "Open" or chose an EPUB is likely, not confirmed. Now "Add book" takes one file and one tap adds it, because one book at a time is the usual case. Several files at once are behind a long press on the same button. Dropping also takes several.
- An EPUB can be chosen. At first the reader was told that Folio could not open it; since ADR46 it opens. `BookFiles.swift` holds the accepted types and every reason in one place, so a new format changes that file, `CFBundleDocumentTypes` and the library.
- Of three refused files only one was reported. Now one message names every file and its reason. An error of the picker, a dropped file that never came, and a library that could not be opened also have a message.
- A file that waits for a download no longer holds up saving notes, and Cancel works while it waits.
- Ordinary, scanned, Persian-named and 240 MB files, `.PDF`, several at once, and a PDF locked only against changes were accepted. A PDF with a password was refused with its reason.

**From Telegram.** Checked with a small sender app that opens the same system share sheet; Telegram itself was not used.

- With opening in place, Folio got the other app's own file. Now iPadOS makes a copy in `tmp/com.ashavid.folio-Inbox` (older documentation says `Documents/Inbox`; both are cleaned). Folio is in the share sheet either way.
- The book opens with "Saved in your library". If another book or a form is open, a message offers "Read it" instead. The same file twice says so. The copy is deleted after every result.
- Limit: when several files are shared at once, iPadOS gave Folio only one. A file without the `.pdf` ending does not offer Folio in the share sheet; use Files and "Add book".
- Before this change every shared book opened one more window. Now the open window is used.
- Paste is offered when a PDF was copied. Drag and drop goes through the same code as paste.

**Not tested:** a real iPad and its speaker, Silent Mode, a real phone call or headphones, Telegram, iCloud Drive or another cloud provider with a file that is not downloaded, and a drag from another app.

**Owner choices**

1. Page sound in Silent Mode. Recommended: keep it muted, as for other quiet effects. The other way is the `playback` category.
2. A share extension. It would take several files at once and files without an ending, and save them without leaving Telegram. It needs a new app identifier and an app group in the owner's Apple account, and one more target to maintain. Recommended: wait until one book at a time is a real nuisance.

### Build 4 together, 2026-12-28

Nine branches merged on top of build 3: covers (ADR55), a sheet beside EPUB (ADR48), scan direction (ADR53), notebooks (ADR50), the website (ADR40, ADR41), the sync server and the web reader's connection (ADR37 to ADR39, ADR54), the extension (ADR52), and the connection on iPad and iPhone (ADR56). Where they met:

- **Notebooks sync from the iPad's own tables.** Deletes are recorded, fields that this version does not know stay, and a page, its place, ink and items go with their notebook. While a server is connected, a notebook whose 30 days are over goes only after a complete sync. An open notebook follows what arrives, and closes with a message when it was removed elsewhere.
- **Database versions are one chain:** 4 is build 3, 5 adds notebooks, 6 adds the connection.
- **Seal version 2** (packed) everywhere. The extension still sends its small arrivals as version 1, on purpose.
- **Lost ink on the web, found and fixed.** A mouse or trackpad stroke that started right after the ink bar appeared was not drawn or saved: the pen was picked up a moment after its bar. On a busy computer 10 of 12 runs lost the first stroke. A stylus was not affected. Now 20 of 20 for each of INK-01, INK-02 (new, presses in the same instant) and PRD 1. The iPad and iPhone use other code.

Evidence, all on one Mac, Xcode 27.3, simulators with iOS and iPadOS 27.2:

- FolioKit 181 passed, none skipped, with the real local server and with 25 libraries that the earlier apps wrote themselves (19 by build 3, 6 by the app with notebooks). Each went to version 6 with every row unchanged, then connected, and a second device got the same library with the same files. Installing this app over build 3 on a simulator opened its library.
- UI tests with the local server: iPad 74 passed, 14 skipped; iPhone 60 passed, 28 skipped; none failed. All skipped tests are for the other device, except the test with two apps at once on one server, which was run by itself and passed on both.
- `packages/core` 200, `packages/sync` 100, extension 23, site 9 and web 26 unit tests; sync in a real browser database 4. In Chromium: web 23, website 19, web with server 17, extension 20 (build 1234, not the pinned 1243). Release build for a device, unsigned.
- Two iPhone tests had failed earlier, `CoverTests` and `EpubReadingTests.testOnASmallScreen`, while the Mac was overloaded (load 300 to 600 on 16 cores). The EPUB test then passed 3 of 3 unchanged, and saving a cover took about a second. A further failure in `CoverTests` was in the test: a phone scrolls back to the finished cover, so the button must be looked for again. One check in the extension's tests had no time limit of its own and got 10 s.
- Not tested: a real iPad or iPhone, a real Apple Pencil or camera, Cloudflare with R2, the owner's own library, the purchased fonts in this build.

### ADR56, the reader's own server on iPad and iPhone, 2026-12-28

**Choices**

- **Deletes** are recorded in the transaction that deletes, by the library itself, so no screen can forget it. Nothing is recorded before a server is connected.
- **An open page or form comes first.** What arrives waits until the pen is lifted and the form is closed. Then the page is drawn again. A changed reading place does not move a page that is open.
- **Two versions of one note** are both kept. The second is marked "Another version".
- **Delete against edit:** the edit wins, so nobody's words disappear.
- **Files.** The library shows every book at once; a file is fetched when its book is opened. A backup first fetches what is missing, and says so if it cannot.
- **Code.** It is shown once after set-up and asks for its last five characters. Later it is behind a button, hidden when the app is not in front, and copied for two minutes on this device only.
- **Camera.** Asked for only when "Scan the QR code" is pressed. Typing always works.
- **Extension.** A sent file goes through the same import as any other. A refused one is reported with its reason and removed from the server.
- **Leaving.** "Disconnect" and "Delete everything on my server" both leave the library here. The second asks twice.
- **Another library on the server** is replaced only after two questions.
- **Packed before sealed** (owner, 2026-12-28), before the first real library is connected: seal version 2, `docs/13`, section 3. It halves the database. Apple's own Compression framework, no package.

**What changes for the App Store.** App Store Connect was not touched. The owner decides both before a build with sync goes out.

- *App Privacy.* Apple counts data as collected when it leaves the device and the developer or a partner can reach it for longer than the request needs ([App privacy details](https://developer.apple.com/app-store/app-privacy-details/)). The library goes, sealed, to a server that the reader runs; the maker of Folio has no access. So "Data Not Collected" can probably stay. Apple does not describe this case, so this is our reading, not Apple's answer. What must change is the text: the privacy policy, the description and the review notes may no longer say that nothing leaves the device except AI requests. Say: "If you connect your own server, your library is sent there, sealed on your device. We cannot reach it."
- *Encryption.* The answer in ADR36, "no encryption of its own, SHA-256 and HTTPS only", is no longer true: the app seals data with AES-GCM and derives keys with HKDF. Both come from CryptoKit, part of the system; nothing of our own and no library. `ITSAppUsesNonExemptEncryption` is still `false`, as Apple asks for exempt encryption ([key](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption)). **Whether sealing with CryptoKit is exempt was not confirmed.** Go through the questions in App Store Connect with these facts before the next upload; the guide also speaks of a yearly report ([export rules](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations)).
- *Review notes.* The reviewer needs no server: every function works without one. Say what the camera is for.

**Connecting real devices** (owner; nothing of this was done)

1. Install a build of this branch on both devices. Make a `.folio` backup on each first.
2. iPad with the library: Settings, "Your own server", "Set up a new server". Send the setup value to the Mac.
3. On the Mac, in `services/sync`: `npx wrangler secret put OWNER`, and paste the value. The server that is deployed already is empty and closed until then.
4. iPad: enter the address of the server, "Done, connect". Write the code down and type its last five characters.
5. Wait for "Everything is in sync". Without R2 the page says that files stay here. To send books too: turn on R2 in Cloudflare, add the bucket (`services/sync/README.md`), deploy again, "Sync now".
6. iPad: "Show the connection code". iPhone: "Scan the QR code".
7. Without R2, add the same file on the iPhone: the notes are then in it.

**Evidence**

All on one Mac on 2026-12-28, with Xcode 27.3 and simulators with iOS 27.2: iPad Pro 11-inch (M5) and iPhone 17. The server is the real Worker, run on the same Mac with local D1 and R2.

| What | Command | Result |
|---|---|---|
| Swift: the three shared fixtures, engine, migration, interrupted steps, client | `node packages/sync/test/with-host.mjs swift test --package-path apple/FolioKit` | 151 passed. 25 of them use the server, with the TypeScript client as the other device, both ways |
| Contract in TypeScript | `npm test -w @folio/core` | 200 passed |
| Client and server in TypeScript | `npm test -w @folio/sync -- --testTimeout=60000` | 99 passed. With the usual limit of 5 s, 4 failed once on the busy Mac: one took too long and spoiled the three after it |
| Two apps at once on one server: edits offline on both, one note changed on both, delete against edit, margin, picture, ink | `packages/sync/test/pair.sh` | Passed on iPad and iPhone, on the final code (10d0acb) |
| All other UI tests on iPhone, 13 of them for the server | `with-host.mjs xcodebuild test` | 49 passed, 23 skipped, all for the other layout, 1 failed; run three more times, it passed each time |
| The same on iPad | same | 61 passed, 12 skipped |
| The web app of ADR54 (04e8c7e) with these packages, in Chromium | `npm run e2e:sync -w @folio/web`, `npm test -w @folio/web` | 17 and 26 passed |
| The browser extension (7ab3d1a) with these packages | `npm run e2e -w @folio/extension`, `npm test -w @folio/extension` | 20 and 23 passed |

- The failure on the iPhone was `ImportTests.testOneTapIsEnoughUnlessSeveralAreWanted`: the system's file picker did not show "Cancel" within 15 s. Another session was running four simulators at the time and the Mac was overloaded (load over 700); some tests took ten times as long.
- `EpubReadingTests.testNotesBookmarksAndSearch` on the iPad passed in this last run, but failed 5 of 5 times here before, and 2 of 2 on `claude/ipad-app` without this work: after "Next page" the button "Statistics" does not open its page. Nothing was changed for it, so treat it as open. Not caused by sync. Explained later: the test read for under five seconds, which statistics do not count on purpose. The test was corrected.
- Found by these tests and fixed: with two pages open, opening a PDF at the second page of a pair saved a place one page earlier, which sync would have sent over newer progress. The count of what waits was wrong while the server could not be reached. Sheets on the server page closed each other on the iPad. Answers appeared where the reader did not look.
- Found by folio-sync and present here too, fixed: a device that returned to a server used before kept its old name and counted from 1 again, so a new edit looked old and was lost without a word. It now gets a new name for each other server. What the reader deleted just before changing servers no longer goes along. The UI tests above ran after this fix and after packing.

**Not tested:** a real iPad or iPhone, a real camera, the app against Cloudflare or its R2, a large library or a large book, a slow mobile network, VoiceOver on the new pages, iOS 17 to 26, the new CI steps on GitHub, and the Notion board routine of `AGENTS.md`.
