# Architecture decision records and open questions

| ID | Status | Decision / question | Evidence needed |
|---|---|---|---|
| ADR01 | Product direction | Native iPad-first, private offline reader | user-approved direction |
| ADR02 | Proposed | SwiftUI + native adapters, PDFKit/EPUB candidates | S01, SDK and licenses |
| ADR03 | Open | EPUB freehand reflow strategy | S03, user acceptance of fallback |
| ADR04 | Product direction | immutable originals, independent notes | persistence and recovery tests |
| ADR05 | Open | SQLite wrapper vs alternative | migration/transaction spike |
| ADR06 | Open | page curl implementation | S04, animation and memory evidence |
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
