# UI, UX and motion specification

Reference: approved The Thinking Book image from design conversation. The visual asset is not embedded in this package; obtain it or Stitch export before pixel-level work. Do not substitute generic mockup.

| Token | Value |
|---|---|
| Ivory | #F8F4EB |
| Oxford Navy | #192D42 |
| Brass | #B39B68 |
| Clay | #A65E48 |
| Ink | #35332F |
| Sage | #8B947C |

Normal expanded landscape composition approximately 6% navy navigation, 62% open book, 32% margin; responsive, not hard pixels. Ivory outline icons, restrained gold selection, fine parchment, realistic binding and page layers, serif editorial type, restrained interface type. Portrait uses one page, collapsible navigation. Deep Focus hides navigation and controls, not handwriting. Respect minimum touch targets and contrast, VoiceOver and Reduce Motion. Use licensed fonts; test Persian shaping and bidi.

## Screen inventory and behaviors

| ID | Screen/state | Primary action / state |
|---|---|---|
| UI01 | Library | resume/import/filter/grid/list |
| UI02 | Details | open book, contents, notebook |
| UI03 | Immersive spread | turn/zoom/tap controls |
| UI04 | Portrait | single page, rotate |
| UI05 | Pencil studio | draw, erase, lasso, undo |
| UI06 | Expanded margin | resize/collapse/link notes. iPad: built without links |
| UI07 | Inserted sheet | add/edit/remove with confirmation. iPad: built |
| UI08 | Selection | highlight/note/define/capture |
| UI09 | Dictionary | definition/context/send to LingOS |
| UI10 | Notes (a list for each book) | filter, edit, open source |
| UI10b | Notebooks of the reader's own | shelf, covers, pages, previews, search, PDF. iPad: built (ADR50) |
| UI11 | Knowledge capture | quote vs interpretation, save |
| UI12 | Archive | cross-book search and filters |
| UI13 | Review | reveal, rating, source |
| UI14 | Search | results grouped by type, jump |
| UI15 | Journal | optional reflection |
| UI16 | Preferences | live type/layout controls |
| UI17 | Import | picker, duplicate/error/progress |
| UI18 | Integrations | connect/export/status/error |
| UI19 | Atmosphere | presets, live preview |
| UI20 | Sound studio | independent mixer |
| UI21 | Deep Focus | configure, enter, reveal controls, exit |
| UI22 | Paper & lighting | appearance sliders and swatches |
| UI23 | Mini-player | hidden/collapsed/expanded |

All relevant screens need empty/loading/active/disabled/offline/error states. Selection and mini-player cannot cover active text or ink. Advanced features remain progressively disclosed. No forced journaling or AI suggestions during focus.

## Small screens
Built on 2026-12-28 for the screens that exist (ADR42). The rail becomes a bar at the bottom and is away while a book is open. The reader has a bar above with the way back, bookmark, paper and focus, and one below with the arrows, the place in the book, contents, search, notes, pen and Ask. On its side everything is in the upper bar. Panels are sheets with a Close button. Every button is at least 44 points. The approved design has no phone screens, so the owner has not approved these yet.

## Motion
Book open/close; interactive curl; folded bookmark; Pencil toolbar reveal; expandable margin and inserted sheet; selection to knowledge card; review flip; return to source; orientation/theme changes; LingOS confirmation. Prefer physically believable restrained motion. Provide crossfade or instant equivalent for reduced motion. Persist reading position after successful transition, not on animation start. Test interrupted and canceled gestures. Timing/easing values are design tuning decisions, not approved specifications.
