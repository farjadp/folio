# Folio — Engineering documentation

Version 1.0 | 2026-12-28 | Web reader, website, iPad and iPhone app and browser extension built; macOS not started

Source: Folio master specification (private Notion page), retrieved 2026-12-28.

Folio is a private iPad-first, offline-first reading app. Read. Think. Write. Remember.

## Reading order

1. [PRD](docs/01-PRD.md)
2. [Architecture](docs/02-ARCHITECTURE.md)
3. [Data model](docs/03-DATA-MODEL.md)
4. [Reader and ink](docs/04-READER-INK.md)
5. [UI and motion](docs/05-UI-UX.md)
6. [Atmosphere and focus](docs/06-ATMOSPHERE.md)
7. [Knowledge and integrations](docs/07-INTEGRATIONS.md)
8. [Security and sync](docs/08-SECURITY-SYNC.md)
9. [Testing](docs/09-TESTING.md)
10. [Backlog and roadmap](docs/10-ROADMAP.md)
11. [Decision records](docs/11-DECISIONS.md)
12. [Complete feature register](docs/12-FEATURE-REGISTER.md)
13. [Several devices and your own sync server](docs/13-ACCOUNT-SYNC.md), optional
14. [Website and one look](docs/14-SITE-AND-LOOK.md)

Start with the feasibility spikes, not the entire backlog. Read [AGENTS.md](AGENTS.md) before editing code. English is used for engineering and agent compatibility; Persian and English are both product requirements. No repository, deployment target or LingOS API was supplied. Stack and contracts are proposals. Implementation status is below.

## Code

| Path | What it is | State |
|---|---|---|
| `packages/core` | Shared data contract: locators, search normalization, backup and export formats | Built, unit tested |
| `apps/web` | Offline web reader for PDF and EPUB | Built, tested in Chromium only |
| `apps/site` | Website in Persian and English, with the web reader under `/read/`. Its screens for connecting a sync server are a preview; the real ones are in the reader and the apps | Built, tested in Chromium only. Not deployed |
| `packages/core/fixtures` | JSON cases that the Swift code must pass too | Ready |
| `packages/sync` | Sync client for web and extension: connection, queue, merge, files, adding a book | Built, tested on one computer. Used by the web reader and the extension |
| `services/sync` | Optional sync server for one owner, in their own free Cloudflare account ([guide](services/sync/README.md)) | Built, tested locally and once on Cloudflare, without book files |
| `apple/` | One app for iPad and iPhone, for PDF and EPUB: reading, notes, handwriting, statistics, optional AI. macOS comes later | Built. Tested on simulators only |
| `apps/extension` | Chrome extension: one click sends the open PDF or EPUB to the library ([guide](apps/extension/README.md)) | Built, tested in Chromium against a local server. It needs your own server with R2; the apps make its add code and pick up the books. Not in the Chrome Web Store |

### See it on your computer

Needs [Node.js](https://nodejs.org) 22.12 or newer. The first line downloads the code; the last one builds the app and opens `http://localhost:4173` in your browser. Press Ctrl+C to stop it.

```bash
git clone https://github.com/farjadp/folio.git
cd folio
npm ci
npm start
```

Books and notes stay in that browser, on that address. `npm run dev` uses another address, so it has a separate library.

### Run the iPad and iPhone app

Needs a Mac with Xcode 26. Open the project, choose an iPad or iPhone simulator and press Run (⌘R).

```bash
open apple/Folio.xcodeproj
```

To run it on your own iPad or iPhone: connect it, choose it as the destination, and pick your team under Folio target, Signing & Capabilities. Xcode may ask for another bundle identifier. Testers get it through TestFlight (ADR36): raise `CURRENT_PROJECT_VERSION` for every upload, archive with the Release configuration, then upload with `xcodebuild -exportArchive`.

```bash
swift test --package-path apple/FolioKit   # contract, import and storage tests
```

The client against the real server, and against the web app's client, on this Mac and without an account:

```bash
node packages/sync/test/with-host.mjs swift test --package-path apple/FolioKit --filter ClientTests
```

The handwriting font is not in the repository; the app works without it. See `apple/App/Hand/README.md`.

The build with UI tests runs on GitHub on an iPad and an iPhone simulator for every change under `apple/` (`.github/workflows/ipad.yml`) and keeps screenshots for 14 days.

### Commands

```bash
npm ci
npm start          # build, then open http://localhost:4173
npm run dev        # reader, http://localhost:5173
npm run site       # website, http://localhost:5180, with a fake sync service
npm run typecheck
npm test
npm run build      # reader, then the website with the reader inside: apps/site/dist
npm run e2e        # needs a build; runs Chromium through Playwright, reader and website
npm run test:browser -w @folio/sync       # sync on the web database, in Chromium
npm run e2e:sync -w @folio/web            # two browsers and the sync server, all on this computer
FOLIO_SYNC_SERVER=https://folio-sync.example.workers.dev npm start   # reader with sync, for your own server only
npm run build -w @folio/extension         # the extension, into apps/extension/dist
npm run e2e -w @folio/extension           # builds it and tests it in Chromium with a local server
```

Work is tracked on the Folio Build Board in Notion, a child of the master specification.

### On the iPad and iPhone
PDF and EPUB reading in both directions, search, bookmarks, highlights, underline, notes, a notebook with Markdown and JSON export, handwriting on the page, a writing margin beside the book, inserted sheets (ruled, dotted or blank), an advanced mode with text boxes, pictures and stickers on them, notebooks of your own that belong to no book (covers, pages, search, PDF export), four paper colors, interface font and size, pages that turn like paper and follow the finger, page sound and background sound, focus mode, adding books from Files, by paste, through the share sheet of another app, or by drag (a drag from another app is not tested yet), reading statistics, backup and restore.

**EPUB 2 and 3** are set as one page or two, with your font, size, line spacing and margins, contents, footnotes and links inside the book. A book cannot run scripts or reach the network. A highlight made in the web reader is found at the same words on the iPad, and the other way round. When its words cannot be found, the note stays, is marked, and can be placed again. You write on a blank sheet beside the text: a button opens it, it belongs to a place in the text, and a small mark on the page opens it again (ADR48). Handwriting on the text itself, AI on EPUB text and files with DRM are not supported; DRM files get a message.

**AI is optional and off.** In Settings, add your own key for Anthropic Claude, OpenAI or Google Gemini. Then you can explain, translate, summarize or ask about selected text, the open pages, a chapter or your notes. The text goes straight to that provider, after you agree. It has not been tested with a real key yet.

**On the iPhone** one page is open at a time. Drag to turn, or tap the outer edge. Pinch or tap twice to enlarge: then the finger moves the page first, and turns it when the line has ended. Tap the middle to hide the bars. The margin opens over the page while the phone is upright. The pen asks once before the finger may draw (ADR42).

**Several devices, optional.** In Settings, "Your own server" connects the iPad and iPhone to a small server that you run in your own free Cloudflare account ([how](services/sync/README.md)). Books, notes, notebooks, handwriting, margins, covers and reading places are then the same on all of them. Everything is sealed on the device first; the server cannot read it. Folio is complete without it (ADR56). Tested on simulators with the server on the same Mac, not yet with real devices and Cloudflare.

### Not supported on the iPad and iPhone yet
Handwriting on EPUB text itself (ADR46), arrows between the page and the margin, margins in the Markdown and JSON export, links from a notebook to a place in a book, music, sync of collections, statistics and settings, encrypted backups. A PDF with a password is refused. Nothing has been tested on a real iPad or iPhone, or with a real Apple Pencil.

### Not supported in the web reader
Ink on EPUB (waits for spike S03), page curl, two PDF pages side by side, sound, dictionary, encrypted backups, password-protected PDFs and any file with DRM. Sync works only in a reader that you build with the address of [your own server](services/sync/README.md); margins, sheets and notebooks from the iPad are kept and passed on, but not shown. Real Apple Pencil, Safari and Firefox have not been tested.

### Licence
The code is under the [MIT License](LICENSE). Fonts and packages keep their own licences.

### Runtime dependency licences
React, React DOM, Vite client code, fflate, perfect-freehand: MIT. idb: ISC. pdf.js: Apache-2.0 (its worker is changed at build time, see `apps/web/scripts/pdf-worker.mjs`). Vazirmatn, Crimson Pro, Amiri: OFL-1.1. Tailwind CSS (MIT) is used only to build the website. The handwriting fonts for notes and the Persian print font of the site are commercial and not in this repository: see `apps/web/src/hand/README.md` and `apps/site/src/fonts/README.md`. The iPad app adds no packages; it uses the system's PDFKit and SQLite. Sync adds no runtime packages. Its server is tested and deployed with Wrangler and workers-types (MIT or Apache-2.0) and Miniflare (MIT); they bring sharp, whose image library is LGPL-3.0, on the developer's computer only.
