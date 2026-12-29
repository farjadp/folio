# Master feature register

Source: Notion Folio v1.0 (private Notion page). Consolidated engineering inventory; every row is planned. P0 essential, P1 full product, P2 advanced, P3 experimental. The source retains finer-grained wording. IDs identify modules, not individual features.

| ID / module | P0 | P1 | P2 | P3 |
|---|---|---|---|---|
| R01 Reading | PDF/EPUB, scans, single/spread, portrait/landscape, RTL/LTR, fixed/reflow layout, offline, resume, zoom | TXT/MD, continuous scroll, crop, footnotes, tables/math/links, bilingual | HTML/DOCX/MOBI/AZW3 non-DRM, multiple books, compare | DjVu/CBZ/CBR |
| R02 Physical | interactive curl, spine, thickness, shadows, dog-ear, sound volume/off, disable effects, Reduce Motion | progress-based thickness, cover open/close, ribbon, realism/speed/paper options, rapid flip, cover sound | hardcover/paperback | — |
| R03 Navigation | TOC, chapter/page jump, slider, FA/EN search, unlimited bookmarks, back history, progress | thumbnails, bookmark names/colors, history, time remaining, keyboard, tap zones | — | voice navigation |
| R04 Ink | Pencil, PDF/EPUB, pressure/tilt, palm rejection, immediate ink, pen/pencil/highlighter, erasers, lasso, size/color, undo/redo, move, arrows, diagrams, vectors, hide | fountain pen, opacity, favorites, resize/rotate/copy, finger ink, shapes, Pencil Pro, layers/lock, EN handwriting recognition | calligraphy, shape correction, handwriting search, FA recognition | — |
| R05 Margins | expand/collapse, resize, left/right, readable book, blank sheets, source anchors | ruled/dotted/grid sheets, multiple sheets, arrows, excerpts, paste, sticky notes, hide sheets, chapter margin | images, folding, free analysis | — |
| R06 Text notes | select, highlight, underline, typed note, copy with source, list/edit/delete | strike, tags, color meaning, quote/question/disagreement | voice, dictation, links | — |
| R07 Appearance | white/ivory/sepia/dark, brightness/warmth, night/low light, background, preview | vintage/sage/custom, texture/thickness/curvature/spine, contrast/ink, scheduled themes, backgrounds, independent light, presets/per book | custom background image | — |
| R08 Type | font, size, line/paragraph spacing, margins, Persian, preserve EPUB style | letter/word spacing, alignment, custom fonts, separate scripts, weight, profiles | dyslexia font | — |
| R09 Atmosphere | study music, rain/fireplace/brown noise, mixing, independent/master gain, play/pause, loop, mini-player, silence | classical/piano/baroque/ambient/neoclassical/lo-fi, forest/ocean/birds/thunder/library/white/pink noise, multiple ambience, shuffle, playlists, import, offline/background, fade, timer, save mix, session stop, duck pronunciation | Japanese/cinematic ambient | streaming/AI music |
| R10 Effects | page sound, sync, independent volume/mute | thin/thick/vintage paper, cover effects, variation | dog-ear/pencil sound | eraser sound |
| R11 Focus | normal/focus/deep, hide navigation/header/tools/clock/progress, suppress internal notifications/AI/vocab/review, optional ink/audio, unlimited, one-action entry, safe exit and temporary controls | page number, 25/50/90/custom timers, breaks, end sound, profile, OS focus guidance | Pomodoro/eye breaks | — |
| R12 Library | covers, grid/list, collections/topics/tags, reading status, favorites, sort/search/progress, metadata edit | shelves, authors, abandoned/wishlist/pin/archive, dedup, cover/metadata, rating/review, start/end/reread | ISBN, editions/translations | physical catalog/barcode |
| R13 Import | Files/iCloud Drive/share/drag-drop, large files, immutable originals, original and annotated PDF export | bulk/Mac import, EN OCR, scan rotate/crop, language detection, authorized PDF password | Dropbox/Drive/OneDrive, permitted URL, camera, FA OCR | — |
| R14 Notebook | per book, all notes/highlights/ink/sheets, chapter/page, typing/ink, search/source jump | date, free notebook, images/tags, export/merge | audio/history | — |
| R15 Capture | author/title/chapter/page/stable locator | concept/quote/question/counterargument/evidence/insight/idea/vocabulary, timestamp, attribution, unresolved questions | importance/agreement, links, custom types | — |
| R16 Memory | preserve source | manual/derived cards, FSRS, Q&A/cloze, typed reply, four ratings, book/topic/mixed review, queue, source/edit/suspend/CSV/LingOS | image/audio cards, occlusion, ink/voice response, goals, comprehension, Feynman/free recall, Anki | — |
| R17 Archive | — | concepts/quotes/questions/arguments/insights, topics, full-library text search | manual/semantic cross-book links, similarities/conflicts, semantic search, rediscovery, argument comparison, citations | graph/mind map/research dossiers |
| R18 Language | word selection | EN-EN/EN-FA dictionary, word/sentence translation, US/UK pronunciation, IPA/POS/context/collocations/examples/synonyms/antonyms, sentence/source, offline, LingOS | paragraph translation, CEFR, parallel text, simplification, grammar | — |
| R19 LingOS | — | one-tap word/sentence/definition/pronunciation/POS/collocation/source, dedup, deck, offline queue | bulk, learning status/mastery, in-book markers, two-way sync | — |
| R20 Exports | — | Markdown/JSON/CSV, source link | HTML, Notion DB, notes/concepts/quotes/metadata, Obsidian vault/frontmatter/backlinks/tags/ink, templates/batch/API | bidirectional/webhooks |
| R21 AI | fully disable | — | explanation/examples/chapter summary/questions/cards/tests, argument/assumption/fallacy/counterargument/Socratic analysis, comparisons/context/related notes, chapter/book chat, page citations, Ollama/local/cloud opt-in, model/cost/prompt/history | whole-book summary/library chat |
| R22 Audio reading | — | — | FA/EN TTS, voice/speed, follow/highlight text, chapter stop/background, position sync | audiobook/text alignment |
| R23 Journal | — | daily/session reflection, questions/ideas, ink, calendar, source | changing views, rediscovery, audio | — |
| R24 Analytics | — | time/pages/calendar, daily to yearly stats, completed books/notes/highlights/concepts/words/cards, ETA, disable | recall/speed/topic/time/heatmap/year report/goals | — |
| R25 Platforms | native iPad, Pencil, orientation | Mac, split view, Stage Manager, windows, keyboard/trackpad | iPhone/Web/widgets/Shortcuts/Handoff/clipboard | Android/Windows |
| R26 Storage | offline-first, local books/notes/settings, autosave/crash recovery, separate ink, manual backup | automated backup, iCloud, position/notes/ink/presets/cards sync, conflicts/trash/storage/cache/Mac backup/migration | history | self-hosted |
| R27 Privacy | no forced account/ads/tracking/automatic uploads, ownership/permissions | encryption, Face ID, full export/delete, AI and external transfer control, secure keys, consent diagnostics | private library/note locks | — |
| R28 Accessibility | Reduce Motion | VoiceOver, Dynamic Type, contrast, touch sizes, one hand, gesture sensitivity/alternatives, keyboard, low vision, no color-only controls | — | — |
| R29 Performance | fast PDF/EPUB, preload/lazy/cache, low-lag Pencil, smooth turns, memory/battery, large PDFs, search, audio coexistence, durability, automated/recovery/FA-EN tests | background indexing, incremental library, scan/conflict tests | — | — |
| R30 Labs | — | — | parallel translations, original/translation spreads, multi-book notebook, reading paths | timelines, characters/maps, philosopher comparison, historical context, next book, knowledge gaps, courses/exams, simulated author dialogue, Vision Pro/E-Ink/plugins/automation |

## Built on the iPad, PDF only, simulator only, 2026-12-28
Parts of these modules exist; none is complete. R01, R02 (interactive curl, spine, thickness, shadows, sound, effects off, Reduce Motion; no dog-ear), R03 (contents, slider, search, bookmarks), R04 (pen, marker, eraser, undo), R06, R07 (four themes), R08 (interface font and size), R09 (rain, noise), R10 (page sound in step with the turn; one volume shared with the background), R11 (focus), R12 (status, favorites, sort, details), R14 (with free notebooks of the reader's own; no tags, no audio), R20 (Markdown, JSON; PDF of a notebook), R21 (explain, translate, summarize, ask), R24, R26 (manual backup), R27 (keys in Keychain, consent). Evidence: ADR27 to ADR33, ADR43, ADR44 and ADR50 in 11.

R25, first part: the same modules on iPhone, with R28 in part (names, touch sizes, large text, Reduce Motion). Evidence: ADR42 in 11.

R12 and R21, in part: covers drawn with the reader's own key, in four fixed looks. Evidence: ADR55 in 11.

R05 in part: a margin for each printed opening and inserted sheets, for PDF, on iPad and on an upright iPhone, with advanced items. Evidence: ADR43 and ADR44 in 11.

## EPUB on iPad and iPhone, simulator only, 2026-12-28
Built for EPUB too: R01 (EPUB 2 and 3, one page or two, both directions, resume, contents, footnotes, tables, MathML, links), R02 as for PDF, R03 (contents, slider, search, bookmarks), R06 in part (highlight, underline, typed notes, notebook with jumps back), R08 (font, size, line spacing, margins, the book's own style kept), reading statistics and backup. R04 and R05 in part: handwriting, typing and items on a sheet beside the text (ADR48, `EpubSheetTests`). Not built for EPUB: ink on the text itself (ADR46) and AI. Tests: `EpubTests`, `EpubReadingTests`, and `epub-text.test.ts` in `packages/core` with the shared fixture `epub-text-v1.json`.

## Several devices, simulator only, 2026-12-28
R26 in part: books, notes, ink, margins, sheets, placed items, pictures and reading places are the same on iPad and iPhone, through the reader's own server. Optional. So are notebooks and drawn covers. The web reader takes part too, and keeps margins, sheets and notebooks without showing them. Collections, statistics and settings do not sync. Evidence: ADR54, ADR56 and "Build 4 together" in 11.

## Traceability
R01–R06: 04 and 05; R07–R11: 05 and 06; R12–R14: 03–05; R15–R24: 03 and 07; R25–R29: 02, 08, 09; R30: deferred. Backlog in 10 covers initial gates and selected later work; remaining features require individual acceptance criteria before scheduling. This register is not a commitment to implement all P1–P3 features.
