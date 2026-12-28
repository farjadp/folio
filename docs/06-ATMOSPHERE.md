# Atmosphere, sound, lighting and focus

## Audio engine
Independent channels: music, environment (initially one layer), page turn, book open/close, pencil (optional); master gain. Per-channel volume 0..1, mute independent of stored volume, master mute, silence all. AVFoundation candidate: streaming/file player for long tracks and short sound buffers for effects; choose audio session category/mixing based on desired external audio behavior and test on device. Keep audio separate from render loop. Handle interruptions, route changes, unplugged headphones, background transitions and media controls. Do not auto-resume after interruption unless user preference and platform allow. Loop without clicks; fade and sleep timer P1. Missing file means channel unavailable, not crash.

Page-turn effect fires once on committed page change, never on cancelled drag or layout rebuild. Vary samples later. All supplied music/sounds must be owned or licensed; document provenance. Offline bundled assets for core presets; no streaming service required.

| Preset | Music | Environment | Appearance |
|---|---|---|---|
| Oxford Library | soft piano | fireplace | ivory warm |
| Rainy Evening | instrumental | rain | cool muted |
| Kyoto Silence | minimal ambient | nature | sage |
| Deep Work | optional ambient | brown noise | neutral |
| Midnight Reader | quiet ambient | optional | dark warm |
| Morning Pages | acoustic | birds | light ivory |

Preset CRUD, duplicate and restore defaults. Separate paper color, texture, ambient background, app-level dimming, warmth and contrast. System brightness control only through supported APIs; do not claim access to system Night Shift. Store appearance per book or global; define precedence per-book > active preset > defaults, with explicit reset. Preview changes before save.

## Focus state machine
Normal -> Focus -> DeepFocus; exit restores previous reader UI without altering location/ink. Configurable duration or unlimited; clock/progress visibility; audio and effects optional; suppress in-app reminders, AI, vocabulary/review suggestions. Pencil remains active and toolbar accessible on demand. Always expose accessible exit via gesture alternative or control. System notifications require user-configured iPadOS Focus; app cannot promise blocking other apps. Session completion optional sound/reflection; no lock-in.

## Tests
Independent channel mute, master silence, volume persistence, interruption and route changes, offline loop, no duplicate page sound, timers after background/foreground, focus restore, Pencil in focus, preset reset, readable contrast across themes and no audio starvation under rendering load.
