# Architecture proposal

Status: candidate, verify SDK and dependency versions before adoption.

## Candidate stack
Swift, SwiftUI shell with UIKit bridges where necessary; PDFKit for fixed-layout PDF; evaluate Readium Swift Toolkit versus WKWebView-based EPUB rendering; PencilKit for ink; AVFoundation for audio; SQLite via a vetted Swift wrapper (e.g. GRDB) or another persistence layer after spike. Local sandbox for immutable book files and ink assets. Keychain for secrets. macOS later; no backend required for first local build. CloudKit is a candidate for optional Apple-device sync, not an approved decision. Use XCTest/XCUITest and Instruments. Verify licensing, platform versions and real device compatibility before pinning packages.

## Dependency direction

```text
AppShell / SwiftUI feature views
  -> application use cases / state coordinators
  -> domain models and protocols
  <- infrastructure adapters (PDF / EPUB / storage / audio / export)
```

Reader session coordinates layout, locator, page transition and ink. UI does not directly mutate persistence. Use async operations for file import/indexing/export; isolate UI state on main actor; cancel work when sessions close. Bound page/cache memory. Avoid retaining multiple full-resolution page bitmaps. Use a serial persistence writer or equivalent transaction guarantees.

## Proposed modules

| Module | Responsibility |
|---|---|
| FolioCore | IDs, locator, domain errors, interfaces |
| Library | import, catalog, search, collections |
| Reader | adapters, navigation, page snapshots, gesture arbitration |
| Ink | stroke persistence, overlays, anchoring, margins |
| Atmosphere | audio graph, appearance, focus state |
| Knowledge | notebook, capture, source links, review |
| Integrations | export jobs, LingOS, optional AI |
| Persistence | migrations, files, transaction and backup |
| AppUI | shared tokens, native views, accessibility |

## Suggested repository layout

```text
Folio.xcodeproj or workspace
App/
Packages/FolioCore/
Packages/FolioReader/
Packages/FolioInk/
Packages/FolioAtmosphere/
Packages/FolioStorage/
Packages/FolioKnowledge/
Packages/FolioIntegrations/
Tests/Fixtures/
Tests/Integration/
UITests/
docs/
```

Start fewer packages if appropriate; preserve boundaries. Do not create a network service solely for local reading. Define injectable clocks, audio output, file store and reader adapters for deterministic tests. Store canonical locators, not UI page numbers. Version all external contracts and database migrations. Avoid selecting exact minimum OS until hardware and framework spike is complete.
