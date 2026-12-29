# Reader, physical book and ink engineering

## Adapter contract (conceptual Swift)

```swift
protocol ReaderAdapter {
    func open(_ edition: Edition) async throws
    func resolve(_ locator: Locator) async throws -> ResolvedLocation
    func render(_ request: RenderRequest) async throws -> PageSurface
    func search(_ query: String) async throws -> [SearchHit]
    func tableOfContents() async throws -> [Chapter]
}
```

Types are conceptual; refine after SDK spike. Keep text selection and hit testing in adapter; render page snapshots for animation only while turning. Commit target locator exactly once when gesture completes; cancel returns to source, no sound or progress commit. Preload adjacent pages within budget. RTL reverses progression gestures and spread placement. Handle cover/odd page/last page, orientation changes, zoom, crop and scanned documents.

## Ink state
Pencil input writes immediately while touch navigates; offer finger ink explicitly. Gesture coordinator states idle, selecting, drawing, zooming, turning, resizingMargin. Reject conflicting transitions; Pencil stroke wins over page-turn gesture until stroke ends; no permanent lockout. Save stroke batches and flush on close/background. Undo/redo updates persisted model. Keep source PDF unchanged. Convert coordinates through page/crop/rotation/zoom transforms, with round-trip tests.

## EPUB reflow
Prototype two modes: stable annotated-layout snapshot with original viewport, and semantic note anchoring for selected text. For freehand ink that cannot map reliably to new line geometry, retain original appearance in a recoverable snapshot or margin note and signal needsReview. Never promise perfect freehand reflow. Gate full EPUB ink release on actual device evidence and owner approval of fallback.

S03 measured both modes in the simulator: ink around one word survives a change of settings, ink around a sentence does not. The owner chose on 2026-12-28: no pen on the text, and a blank sheet beside it that belongs to a place in the text (not built yet). Numbers and decision: [S03 result](11-DECISIONS.md#s03-result-epub-on-the-ipad-2026-12-28).

## Margins
Margin sheet is its own coordinate space and stable source anchor. Expand/collapse only changes layout; does not delete. Width constraints keep book readable; if insufficient width switch to single page or separate sheet view. Insert white sheet (P0); lined/dotted/grid later. Linked arrows retain endpoint anchors; unresolved endpoint is visibly marked. Export includes explicit choice to include sheets.

Built on the iPad: the margin, its width, both sides, closing, ruled, dotted and blank sheets, folding and removing. The Pencil writes in the margin without choosing a tool first; a finger draws only after a tool is chosen. A turn does not start while a stroke is being written, and a stroke in the margin never reaches the page. Not built: arrows between page and margin, tags, a grid, and margins in the Markdown and JSON export.

Advanced mode (ADR44) adds text boxes, pictures and stickers under the ink. The tools stand above the paper, where the keyboard does not cover them. With a pen in the hand the items cannot be touched, so writing over a picture never moves it.

## Spikes
- S01: PDF/EPUB import and navigation, Persian shaping, mixed bidi, selection and search; test representative files.
- S02: Pencil overlay on PDF at rotation/zoom; crash and reload.
- S03: EPUB selection/ink across font size, width, theme, orientation; compare adapters, record failures and recovery behavior.
- S04: page curl prototype, interactive cancellation and audio synchronization; benchmark with large PDF and ink.

Deliver reproducible fixtures, device/SDK version, measured results, screen recording and ADR before selecting final reader architecture.
