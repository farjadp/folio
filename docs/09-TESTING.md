# Verification plan

All targets proposed; no tests executed. Establish target iPad model, OS, available memory, release build and fixture hashes before benchmark. Use licensed/public-domain or synthetic fixtures only.

| Test ID | Requirements | Procedure / expected |
|---|---|---|
| T01 | R01,R13 | Import PDF/EPUB, scanned PDF, corrupt/unsupported file; recoverable errors; original hash unchanged |
| T02 | R01–03 | Persian/English/mixed bidi, RTL spread, chapter jump, search, resume after restart |
| T03 | R02,R10 | Complete/cancel/rapid turns; locator commits once, sound only on completed turn, reduce motion works |
| T04 | R04–06 | Draw, erase, lasso, undo, rotate/zoom; compare persisted stroke geometry after reload |
| T05 | R04–05 | EPUB reflow across font/width/orientation; correct anchor or visible recovery state; no silent loss |
| T06 | R05,R14 | Add, resize, collapse sheet; reopen, source jump and export with original unchanged |
| T07 | R07–08 | Theme/typography live preview, restore default, readable text; PDF font controls limited |
| T08 | R09–10 | Mixer independence, mute, loop, interruption, offline, page effect timing |
| T09 | R11 | Deep Focus hides controls and reminders, Pencil/audio work as configured, accessible exit |
| T10 | R12–14 | duplicate import, collection filters, search and notes across restart |
| T11 | R15–17 | capture provenance, card reveal/rating, due queue, deterministic scheduling |
| T12 | R18–20 | LingOS outbox offline/retry/dedup; Markdown/JSON/CSV round-trip; permission failures |
| T13 | R21–24 | opt-in AI, no unsolicited send, source citations; optional features disabled without breaking reader |
| T14 | R26–27 | crash after save, interrupted import, backup restore, migration, privacy network audit |
| T15 | R26 | concurrent offline edits, tombstone conflicts, no silent loss |
| T16 | R28 | VoiceOver, contrast, keyboard and gesture alternatives, reduced motion |
| T17 | R29 | open latency, frame time, ink latency, memory/thermal/battery, large PDF and audio concurrent |

## Benchmark protocol
Warm open: measure from selecting stored book to first interactive readable page; report median/p95 across at least 20 runs per fixture, proposed goal <2s p95 (tightening of source target, validate). Cold open separately. Page turn goal 60 FPS on target, inspect frame time and dropped frames via Instruments. Ink latency measure with device instrumentation or high-speed video, establish numeric threshold from spike; do not invent. Large fixture matrix: short text PDF, 500+ page PDF, scanned/image-heavy PDF, RTL EPUB, mixed-language EPUB, invalid files. Record actual fixture sizes and hardware. Network-disabled core journey passes. Crash injection after acknowledged save must restore every acknowledged annotation. Accessibility and UI visual regression in landscape/portrait and themes.

## Release gate
P0 scoped milestone tests pass, no known data-loss or security blocker, manual device sign-off for Pencil/RTL/audio/focus. Document exceptions and owner approval. Build/test commands to be filled from actual project, not assumed. Evidence per task: commit, test logs, device, fixture hash, result and outstanding issues.
