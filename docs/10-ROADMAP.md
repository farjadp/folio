# Implementation backlog and roadmap

No dates or estimates committed. All tasks planned. IDs map to feature register R01–R30 and tests in 09.

| Task | Deliverable | Depends | Acceptance / tests |
|---|---|---|---|
| S01 | PDF/EPUB RTL adapter comparison | none | T01/T02 evidence, ADR |
| S02 | PDF Pencil/coordinate spike | S01 | T04 device evidence |
| S03 | EPUB reflow ink spike | S01,S02 | T05, approve fallback |
| S04 | Interactive curl/audio prototype | S01 | T03/T17 benchmark |
| F01 | App shell, tokens, local DB/migrations | S01 | UI01, T14 migration |
| F02 | Immutable import and catalog | F01 | T01/T10 |
| F03 | Reader/navigation/position | F02,S01 | T02 |
| F04 | Physical book rendering and bookmarks | F03,S04 | T03/T17 |
| F05 | Durable PDF ink and text annotation | F03,S02 | T04/T14 |
| F06 | EPUB ink + recovery | F05,S03 | T05 |
| F07 | Margin sheets/links and notebook | F05,F06 | T06/T10 |
| F08 | Appearance & typography | F03 | T07 |
| F09 | Sound mixer/presets/mini-player | F04 | T08 |
| F10 | Deep Focus | F05,F09 | T09 |
| F11 | Export PDF and backup/restore | F07 | T06/T14 |
| F12 | P0 accessibility/performance regression | F04–F11 | T16/T17 |
| K01 | Structured capture/archive | F07 | T11 |
| K02 | Memory/FSRS | K01 | T11 |
| K03 | Dictionary and vocabulary | F03 | T12 |
| K04 | LingOS outbox/adapter | K03, API decision | T12 |
| K05 | Markdown/JSON/CSV export | K01 | T12 |
| E01 | macOS and optional sync | F11, ADR | T15 |
| E02 | Notion/Obsidian adapters | K05, permissions | T12 |
| E03 | OCR, AI, TTS, journal/analytics | stable reader; opt-in | T13 |

## Milestones
1 Foundation: S01, F01–F03. 2 Physical Book: S04, F04. 3 Ink: S02/S03, F05–F07. 4 Atmosphere: F08–F10. Local release candidate: F11/F12 and agreed P0 scope. 5 Knowledge: K01/K05. 6 Memory/Language: K02–K04. 7 Ecosystem: E01/E02. 8 Intelligence: E03 and advanced features. Remaining P1–P3 items stay in register until selected. P0 dependencies may be developed in parallel after spikes, but do not skip persistence or QA.

## Definition of done
Requirement IDs linked, acceptance tests executed, code review, accessible states, no regression in persistence, documentation and ADR updated, actual evidence attached. Status values Planned/Spike/Ready/In Progress/Blocked/Verified; none verified yet. No task marked complete solely from design output.
