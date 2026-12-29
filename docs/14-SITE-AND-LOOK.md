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
| Notes | Color square, place, quote in the book face, own words in clay | Side stripe, own words in Caveat and blue | Same as iPad, but own words are in a handwriting font (see below) |
| Names | "کتابخانهٔ تو", "برگزیده‌ها", "سپیا", "تمرکز", "ظاهر" | Other words for the same things | iPad words |

Kept because only the web has them: list view, the "continue reading" strip, EPUB with its own text settings, the margin tab, the ink lasso, zoom and rotate buttons, hiding notes, storage state.

Still different: no English interface, no page curl, no sound, no statistics, no AI and one PDF page at a time on the web.

**Handwriting fonts for notes.** The owner asked for them back on 2026-12-28 and chose Hilda. Settings also offer Gohar, Maneli and plain. Caveat, used before, had no Persian letters. The three fonts are bought from fontiran.com. Their files are not in this public repository, and each needs a commercial licence in the product's name before a public release: see `apps/web/src/hand/README.md`. A build without the files hides the setting and shows notes in the menu font. The iPad does not have this yet.

Found on the iPad, not changed here: with colored pages at night, blue and navy handwriting keeps its dark color on the navy page (`Ink.swift`). The web lightens it.

## Part A: the website

`apps/site`, ADR40. Persian under `/fa/`, English under `/en/`, the closed book at `/`, which opens the remembered language on the next visit.

| Page | Address after the language |
|---|---|
| Home, a book of ten pages | `/` |
| iPad app, web reader, run it yourself, privacy, support | `/ipad/`, `/web/`, `/run/`, `/privacy/`, `/support/` |
| Your own server: connect, devices, storage, export, erase | `/sync/connect/`, `devices/`, `storage/`, `export/`, `erase/` |
| Web reader | `/read/`, without a language |

**The book.** The HTML is ten loose sheets, one below the other. This is what a phone, a browser without JavaScript, a very low window (under 560 px), reduced motion and very large letters get. In a wide window the sheets become five open spreads, and scrolling turns the page. Arrow keys, two buttons and Tab work too. Since 2026-12-28 the turning sheet swings about the spine in three dimensions (`src/client/turn.ts`, CSS `rotateY` with perspective) and throws a shadow; it is a stiff sheet, not the Metal curl of the iPad. The print of the book is sized from the window's height, so a low laptop screen (1366 by 650) still gets the book; `e2e/run.mjs` checks three such sizes.

**Faces.** Menus, buttons and small text are in Vazirmatn, as in the reader. Persian headings and text are in Farhang 2, since 2026-12-28: the owner did not like Amiri. English ones are in Crimson Pro. Farhang is bought, so its file is not in this repository (`apps/site/src/fonts/README.md`), and a build without it uses Vazirmatn.

**A book that has been read.** Since 2026-12-28 the pages carry what Folio is for: one highlighted phrase on some pages (`mark` in `content.ts`), a few words written in the margin (`hand`), a pen line under the title, and screenshots stuck to the page a little askew with a handwritten caption. Margin notes of the chapter pages are in the same handwriting. The notes are the voice of a reader and make no claim that the text beside them does not make. The handwriting is Hilda, read from `apps/web/src/hand/hilda.ttf` when that file is present; without it the notes are in the print face, in pen blue.

**Texts** are in `src/content.ts` and `src/sync/words.ts`, both languages side by side. A test compares their structure. When a feature ships, the last page of the book, the limits lists and the privacy page change with it.

**Screenshots** are real. The iPad ones come from the app's own UI tests on an iPad simulator, with the sample books. The web ones are made by `npm run shots -w @folio/site` after a build.

**Build.** `npm run build` writes `apps/site/dist`, which any static host can serve. The host must answer unknown addresses with `404.html`.

| Variable | Use |
|---|---|
| `SITE_ORIGIN` | `https://…`; adds canonical and language links and `sitemap.xml`. Unset: they are left out |
| `SITE_CONTACT_EMAIL` | Address on the support page. Unset: the page says that one will come |
| `BOUGHT_FONTS_LICENSED` | `yes` only after the owner has agreed. Without it, a build with `SITE_ORIGIN` stops if the site or the reader holds bought fonts, and any other build warns |

**Security policy.** Every page has its policy in a `meta` element: own files only, no inline code, no connections, no forms. Two things need headers from the host: `Content-Security-Policy: frame-ancestors 'none'` and `X-Content-Type-Options: nosniff`. The reader keeps its own policy.

### Your own server

The owner changed the plan on 2026-12-28: no central service, no sign-up, nothing sold. Each person who wants sync runs a free server and connects devices with a code. These screens replace the account screens.

`src/sync/service.ts` holds the one interface: connect with a code or an address, devices, storage, export, disconnect, erase the server. `src/sync/fake.ts` is for development only. It shows a label on every screen, accepts one test code and one test address, and keeps its state in the tab. The build drops it, and a test reads every built file to check that. In the build every one of these pages says that sync is coming.

The exact fields wait for the new `13-ACCOUNT-SYNC.md`. Open until then: what an address without a code may do, the QR code, a recovery code, device names, and what the export holds. The texts make no claim about encryption yet.

To connect the real thing: write a `SyncService` and return it from `openSyncService()`. `connect-src` in `scripts/build.mjs` is closed, and the address of a reader's own server is not known when the site is built. That needs a decision in ADR form.

### Run it yourself

`/run/` names only steps that were tried on 2026-12-28 from a fresh public clone: `npm ci`, the build and serving the reader on `main`, and an Xcode 27.3 simulator build of `claude/ipad-app`. Running on a real iPad was not tried, and the page says so.

### Before it goes public

- Owner: domain, contact address, name and tagline, and the wording of both languages.
- The site says "open source, MIT". `LICENSE` is on `claude/ipad-app` since 2026-12-28; it must be on `main` before the site is public.
- When the iPad app reaches `main`, remove `git switch claude/ipad-app` and the sentence before it from `/run/`, in both languages.
- The privacy page describes what the code does today. It has had no legal review.
- The web library belongs to the address in the browser. Moving to another domain later leaves it behind; readers would need a backup file first.
- Commercial licences for Farhang, Hilda, Gohar and Maneli in the name of Folio, for web and app. Until the owner says yes, a public build is made without the files, for example from a fresh clone. The site does not mention these fonts, and its pictures show plain notes.
- Safari, Firefox and a real screen reader have not been tried.
