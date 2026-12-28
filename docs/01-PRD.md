# Product requirements

## Purpose
A tactile personal reading environment for philosophy, history, anthropology, strategy, AI and language reading. Initial user is the owner. Commercial model is intentionally undecided.

## Core journey
Import a local PDF or EPUB; resume reading; turn pages naturally; write with Pencil; expand a margin or insert paper; save and revisit annotations; configure paper, sound and focus without leaving the book. Later, capture concepts, review them and send vocabulary to LingOS or notes to Notion/Obsidian.

## Scope and priorities
P0 = essential identity/infrastructure, P1 = full product, P2 = advanced, P3 = experimental. P0 is not automatically a single release; use roadmap gates. See complete register in 12. All work is planned.

| Requirement | User outcome | Verification |
|---|---|---|
| R01–03 | Read, resume, navigate PDF/EPUB in FA/EN | offline import, search, page and chapter jumps, RTL direction |
| R04–06 | Ink and text annotations, expandable margins | saved strokes and notes reopen at correct source |
| R07–11 | Personal paper, typography, music, sound, focus | independent controls, mute, live preview and focus exit |
| R12–14 | Manage library, import and notebook | original unchanged; source links resolve |
| R15–20 | Capture knowledge, review, language, export | provenance and duplicate-safe transfers |
| R21–24 | Optional AI/TTS/journal/analytics | opt-in, no interruptions, cited sources |
| R25–29 | Platform, data, privacy, accessibility, reliability | device tests, backups, offline and recovery |
| R30 | Experimental features | separate decision before building |

## Constraints
No social feed, store, ads, competition, mandatory AI, DRM bypass, full project manager, independent language curriculum or heavy research dashboard. LingOS owns language learning; Folio owns source capture and reading. Notes must preserve author versus reader interpretation. Support Persian/English text, mixed bidi, RTL page progression, landscape/portrait. PDF is fixed layout; font changes apply to reflowable text, not arbitrary PDFs.

## Quality targets (proposed)
Warm open of a stored book <2s on defined target device/fixture; 60 FPS goal for page turn; no perceptible Pencil lag (measure during spike); zero loss of acknowledged saved notes in recovery tests; core features work offline; one-action focus entry; no network transfer without user action or configured sync. See 09 for measurement conditions.
