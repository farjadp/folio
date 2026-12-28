# Folio — Engineering documentation

Version 1.0 | 2026-12-28 | Web reader and first iPad version built; iPhone, macOS and extension not started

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

Start with the feasibility spikes, not the entire backlog. Read [AGENTS.md](AGENTS.md) before editing code. English is used for engineering and agent compatibility; Persian and English are both product requirements. No repository, deployment target or LingOS API was supplied. Stack and contracts are proposals. Implementation status is below.

## Code

| Path | What it is | State |
|---|---|---|
| `packages/core` | Shared data contract: locators, search normalization, backup and export formats | Built, unit tested |
| `apps/web` | Offline web reader for PDF and EPUB | Built, tested in Chromium only |
| `packages/core/fixtures` | JSON cases that the Swift code must pass too | Ready |
| `apple/` | iPad app: library, PDF import, PDF reading. iPhone and macOS come later | First version. Tested on an iPad simulator only |
| Browser extension | Purpose not defined yet (card D04) | Not started |

### See it on your computer

Needs [Node.js](https://nodejs.org) 22.12 or newer. The first line downloads the code; the last one builds the app and opens `http://localhost:4173` in your browser. Press Ctrl+C to stop it.

```bash
git clone https://github.com/farjadp/folio.git
cd folio
npm ci
npm start
```

Books and notes stay in that browser, on that address. `npm run dev` uses another address, so it has a separate library.

### Run the iPad app

Needs a Mac with Xcode 26. Open the project, choose an iPad simulator and press Run (⌘R).

```bash
open apple/Folio.xcodeproj
```

To run it on your own iPad: connect it, choose it as the destination, and pick your team under Folio target, Signing & Capabilities. Xcode may ask for another bundle identifier.

```bash
swift test --package-path apple/FolioKit   # contract, import and storage tests
```

The build with UI tests runs on GitHub for every change under `apple/` (`.github/workflows/ipad.yml`) and keeps screenshots for 14 days.

### Commands

```bash
npm ci
npm start          # build, then open http://localhost:4173
npm run dev        # http://localhost:5173
npm run typecheck
npm test
npm run build
npm run e2e        # needs a build; runs Chromium through Playwright
```

Work is tracked on the Folio Build Board in Notion, a child of the master specification.

### Not supported on the iPad yet
EPUB, Apple Pencil, highlights and notes, bookmarks, deleting a book, changing a book's direction by hand, dark and sepia paper, page curl, sound, backup. A PDF with a password is refused. Nothing has been tested on a real iPad.

### Not supported in the web reader
Ink on EPUB (waits for spike S03), page curl, two PDF pages side by side, sound, dictionary, sync, encrypted backups, password-protected PDFs and any file with DRM. Real Apple Pencil, Safari and Firefox have not been tested.

### Runtime dependency licences
React, React DOM, Vite client code, fflate, perfect-freehand: MIT. idb: ISC. pdf.js: Apache-2.0. Vazirmatn, Crimson Pro, Raleway, Caveat, Amiri: OFL-1.1. The iPad app adds no packages; it uses the system's PDFKit and SQLite.
