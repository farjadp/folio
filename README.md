# Folio — Engineering documentation

Version 1.0 | 2026-12-28 | Web reader built and tested; native apps and extension not started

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
| `apple/` | iPad, iPhone, macOS | Not started. Needs a Mac with Xcode |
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

### Not supported in the web reader
Ink on EPUB (waits for spike S03), page curl, two PDF pages side by side, sound, dictionary, sync, encrypted backups, password-protected PDFs and any file with DRM. Real Apple Pencil, Safari and Firefox have not been tested.

### Runtime dependency licences
React, React DOM, Vite client code, fflate, perfect-freehand: MIT. idb: ISC. pdf.js: Apache-2.0. Vazirmatn, Crimson Pro, Raleway, Caveat, Amiri: OFL-1.1.
