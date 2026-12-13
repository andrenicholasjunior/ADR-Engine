# NoteForge benchmark procedure

## Live rendering benchmark

1. Merge this NoteForge directory into the matching ADR Engine source tree and build the usual target.
2. In `manifest/Settings.json`, enable `NoteForge.benchmarkMode` and choose one `renderGroupCapacity` from `16000`, `32000`, `64000`, `128000`, or `256000`.
3. Use the same chart file, gameplay mode, key count, skin, scroll speed, density compaction, note draw skip, antialiasing setting, resolution, camera zoom, and opponent visibility for every run. For a full-fidelity test that does not compact or intentionally skip chart entries, set `laneDensityCompaction` to `0` and `noteDrawSkip` to `0`; keep every chart note in the source file.
4. Let the chart play through the same segment for at least 60 seconds after any loading/stutter warm-up. Keep `benchmarkMode` enabled for each run.
5. Record the periodic `[NoteForge Benchmark]` lines. Repeat each configuration at least three times; compare medians rather than selecting the best single run.
6. Change only `renderGroupCapacity`, restart the game, and repeat. The group setting controls CPU loop window size; it is not expected to directly change Flixel's internal GPU batch size.

The reported average FPS and 1% low come from actual gameplay frame deltas while NoteForge is active. Build and submit CPU times are measured around the real render-layer work. The source-notes-in-view, source-notes-per-second, and lane-entries-per-second metrics describe the actual chart interval being drawn, not synthetic test data. Source-notes-per-second weights density-compacted lane entries by the number of original chart notes they represent. Submit time includes resizing and writing the Flixel batch arrays; it does not measure completed GPU execution. The renderer's bulk array access is tied to the private `FlxDrawQuadsItem` field layout in the targeted Flixel 5.6.1 source, so revalidate it when changing Flixel versions.

## Group-size test matrix

| Run | `renderGroupCapacity` | Average FPS | 1% low FPS | p99 frame ms | Build ms | Submit ms | Source notes/s | Lane entries/s | Quads | Groups | Batch starts |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 1 | 16000 | — | — | — | — | — | — | — | — | — | — |
| 2 | 32000 | — | — | — | — | — | — | — | — | — | — |
| 3 | 64000 | — | — | — | — | — | — | — | — | — | — |
| 4 | 128000 | — | — | — | — | — | — | — | — | — | — |
| 5 | 256000 | — | — | — | — | — | — | — | — | — | — |

Fill this table with recorded log output. Do not use target FPS values as measured results.

## LZMA compression benchmark

Call `NoteForgeCodec.benchmarkCompression(rawBlock, info.raw)` on bytes returned by `CacheReader.readBlock(info)` for a representative real cache block. Pass `info.raw` because the reader's reusable backing buffer can be larger than the current logical block. The helper tests levels 3, 5, 7, and 9 and reports encoded bytes, ratio, encode/decode milliseconds, and round-trip correctness. Repeat with several small, medium, and large real blocks. The helper intentionally runs outside normal cache creation.

## What the current instrumentation cannot measure

- GPU execution time or GPU occupancy.
- Actual driver-level draw calls/flushes. `Flixel batch starts` counts `startQuadBatch()` calls only.
- Total process or GPU memory. The displayed byte estimate is only the NoteForge quad vectors and assumes 32-bit values.
- Garbage-collection counts or pause time.
- More than the active gameplay chart segment without loading a chart containing that number of simultaneously visible notes.

Do not report any of these as measured. A real 64K–2M simultaneous-note test requires the full ADR runtime and actual chart workloads.

## Native LZMA smoke test already performed

The bundled native LZMA C encoder/decoder was compiled with Clang `-O2` and round-tripped deterministic 1 MiB structured and pseudorandom inputs at levels 3, 5, 7, and 9. All checks passed. The timing table is recorded in `PERFORMANCE-REPORT.md`. These are synthetic native-library checks, not real `.nfcache` block measurements and not a substitute for calling `NoteForgeCodec.benchmarkCompression()` on real cache blocks in ADR.
