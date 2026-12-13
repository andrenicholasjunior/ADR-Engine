# NoteForge renderer update — 2026-12-09

## Implemented

- Added optional per-lane sustain-body merging. Overlapping or adjacent sustain intervals share one continuous body quad while individual visible note heads and sustain end caps remain separate. Merged bodies use dedicated reusable, geometrically grown buffers; there are no per-visible-note scratch arrays. Chart data, cache bytes and source-note totals are unchanged. Set `NoteForge.mergeOverlappingHolds` to `false` in `manifest/Settings.json` to compare the original per-sustain body drawing. Overlapping texture compositing can differ, so visually sensitive skins can disable it.
- Sustain bodies are appended before the regular note/head/cap queue within each side. Opponent and player sides keep their original OPP-before-PLAYER order and share one Flixel quad-batch start per camera. Per-quad alpha preserves the opponent tint.
- The path still uses Flixel/OpenFL `FlxDrawQuadsItem` / `drawQuads`; it is not GPU instancing, compute rendering or a custom shader backend. Direct array writes follow Flixel 5.6.1's `addQuad` layout (four rectangle floats, six transform floats and four/six alpha values).
- Render copy-group capacities are configurable at 16K, 32K, 64K, 128K or 256K. They are CPU copy chunks, not a promise of corresponding GPU draw calls.
- Benchmark output includes visible source-note/entry throughput, frame timings, Flixel batch starts, queue allocations and an estimate of NoteForge's own reusable index/transform buffers. Sustain body counters show the reduction and any groups limited by the total quad ceiling.
- Streaming startup binary-seeks to the active preload window and resumes the worker after those blocks, rather than starting at block zero and revisiting the preloaded range.
- Removed Andres HUD from PlayState, the Visuals menu and saved preferences. The normal ScoreTxt and regular popup path are restored.

## Settings

- `NoteForge.mergeOverlappingHolds`: default `true`; set to `false` to compare without sustain-body merging.
- `NoteForge.benchmarkMode`: enable for the in-game NoteForge diagnostics.
- `NoteForge.renderGroupCapacity`: 16000, 32000, 64000, 128000 or 256000.

## Validation limits

The supplied archive contained a `source/` tree only—no `Project.xml`, `.hxml`, Lime/OpenFL dependency metadata or build wrapper. Haxe, Haxelib and Lime are not installed in the execution environment. Full engine compilation and in-game FPS/memory testing therefore could not be performed. No FPS improvement is claimed from static/model tests.
