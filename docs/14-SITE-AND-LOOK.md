# Website and one look for web and iPad

Requirements: R04, R07, R12, R25, R27 (offline, privacy), R28 (accessibility). Decisions: ADR40, ADR41.

## Part B: web reader against the iPad app

Compared on 2026-12-28: `apps/web/src` with `apple/App` at commit 620eb96. Values come from `Theme.swift`, names from `Localizable.xcstrings`.

| Area | iPad | Web before | Web now |
|---|---|---|---|
| Colors | Headings and icons in `ink` (navy, light at night) | Headings and icons in the text color | `--ink` token |
| Paper | Screens and bars on ivory, only the book lies on the desk | Everything on the desk color | Same as iPad |
| Interface type | Vazirmatn for both scripts, or Classic book (Crimson Pro and Amiri), or the system font | Raleway for Latin, no choice | Same three choices. Raleway and Caveat are removed |
| Interface size | Small, normal, large, larger | Fixed | Same four sizes |
| Corners | 8 for buttons and fields, 12 for floating bars and the rail item | 10, 14, 16, 28 | 8 and 12 |
| Rail | 88 wide, item 76 by 58, "FOLIO", a gear | 80 wide, "Folio", a slider icon | Same as iPad |
| Rail order | Library, Reading, Notes, Statistics, Settings | Library, Reading, Notes, Settings | Same order without Statistics, which the web does not have |
| Shelf | Plain cover, thin line, title in the book face, small bar | Page edges, five cover colors, brass frame | Same as iPad |
| Filters | Navy when chosen, no box otherwise, order beside them | Brass when chosen, white boxes, order in the header | Same as iPad |
| Reader bar | Title, page, bookmark, contents, search, notes, pen, appearance, focus | Title, contents, search, notes, appearance, bookmark, full screen | Same order. A back button stays first, for phones |
| Pen | One button opens the ink bar; Done closes it | Ink tools always open | Same as iPad. A real pen still writes without opening it |
| Page buttons | Round, paper color | Tall strips | Round |
| Selection | Default color is marked, tools have a name under them | Icons only | Same as iPad |
| Settings | Colors, font, while you read, sound, AI, statistics, backup, privacy | Color, backup, storage, privacy | Same groups and order, without sound, AI and statistics |
| Themes | White, ivory, sepia, night, shown as small papers; PDF pages can take the color | Four chips; PDF always white | Small papers; PDF pages can take the color |
| Notes | Color square, place, quote in the book face, own words in clay | Side stripe, own words in Caveat and blue | Same as iPad |
| Names | "کتابخانهٔ تو", "برگزیده‌ها", "سپیا", "تمرکز", "ظاهر" | Other words for the same things | iPad words |

Kept because only the web has them: list view, the "continue reading" strip, EPUB with its own text settings, the margin tab, the ink lasso, zoom and rotate buttons, hiding notes, storage state.

Still different: no English interface, no page curl, no sound, no statistics, no AI and one PDF page at a time on the web.

Found on the iPad, not changed here: with colored pages at night, blue and navy handwriting keeps its dark color on the navy page (`Ink.swift`). The web lightens it.
