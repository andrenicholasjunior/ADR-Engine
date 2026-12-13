# NoteForge optimization report — revision 3

## Changes in this update

### 1. Direct Flixel batch-array writes

`NoteForgeRenderLayer.draw()` no longer calls `FlxDrawQuadsItem.addQuad()` once per queued quad. It appends the same atlas rectangle, six transform values, and per-vertex alpha values directly into the existing `FlxDrawQuadsItem` arrays through `@:access`. It appends after the current vector lengths because `startQuadBatch()` may return a batch already populated by another drawable. The atlas rectangles are read directly from `NoteForgeNoteSkin.rects`, avoiding the per-atlas `FlxFrame` objects and per-quad `FlxMatrix` setup.

This removes the public per-quad wrapper and avoids repeated vector pushes for rectangle and transform data. It still uses Flixel's `FlxDrawQuadsItem` and OpenFL `Graphics.drawQuads` backend; there is no GPU instancing, no custom persistent GPU buffer, and no verified reduction in hardware draw calls. The access depends on Flixel 5.6.1 private fields `rects`, `transforms`, and `alphas`; upgrades must verify the same layout.

### 2. Lower-memory per-lane source-note counts

The old `cum:Array<Float>` stored one 64-bit cumulative value per compacted lane entry. It is replaced by:

- `weights:Array<Int>` — one 32-bit source-note multiplicity per compacted entry.
- `overflowWeights:IntMap<Float>` — allocated only if a compacted entry exceeds signed 32-bit range.
- `prefix:Array<Float>` — one cumulative checkpoint every 16 entries.
- `notesBefore(i)` — read the nearest prefix and sum at most 15 weights.

For native storage payload estimates only, the common-case source-count metadata changes from about 8 bytes per entry to 4 bytes plus 8 bytes per 16-entry group (about 4.5 bytes per entry). This is an estimate excluding Haxe array metadata, capacity slack, allocator overhead, the occasional sparse overflow map, and GC/runtime representation. It is not a measured process-memory reduction. Large aggregate counts use the sparse side table, preserving exact totals without splitting or duplicating rendered note entries.

### 3. In-place decoded lane compaction

The decoder now reuses the temporary timestamp array as the final millisecond timestamp array. When present, the source-count and sustain-length arrays are also reused as the final compact arrays. This avoids allocating another copy of each corresponding per-entry array during block decoding. The cache serialization format and compatibility signature are unchanged.

## Algorithm validation performed

A separate Python reference-model check compared the new compact-weight/prefix logic with the previous cumulative-Float behavior across 540 randomized combinations of lane lengths, note spacings, density windows, optional counts, and optional sustains. A separate explicit high-density case exercised the sparse overflow-weight path with an aggregate above signed 32-bit range, without splitting visual entries. A second check compared the direct batch-array append layout with the value ordering in Flixel's `addQuad()` path for both 4- and 6-vertex alpha arrays, preserving any pre-existing batch contents; 200 cases were run for each layout. All checks passed.

These Python reference-model checks validate count/compaction behavior and the numeric batch-array append order only. They are not a Haxe runtime test, a full engine compile, or a gameplay benchmark.

## Validation and limitations

| Check | Result |
|---|---|
| Haxe compiler | Not available in this environment; Haxe compile not run |
| Full ADR project root / `Project.xml` / `PlayState` | Not present in the supplied module-only archive |
| Full ADR gameplay run | Not run |
| Real rendering FPS and 1% low | Not measured |
| GPU execution time / hardware draw calls | Not measured |
| Process memory / GC activity | Not measured |
| Python count-prefix equivalence model | Passed 540 randomized cases plus an explicit aggregate above signed 32-bit range |
| Python batch-array layout equivalence model | Passed 400 append-layout cases (200 per supported alpha layout), including pre-existing batch contents |

The user-reported screenshot baseline remains 7 FPS and approximately 1.14 GB / 1.15 GB displayed memory. It has not been reproduced in this environment. This update is designed to reduce CPU submission overhead and lane-cache memory, but no new FPS or process-memory result is claimed.

## Remaining bottlenecks

- Note positions and transforms are still prepared on the game thread each frame.
- Flixel/OpenFL still own the graphics batch and GPU submission path.
- There is no GPU instancing, custom vertex/index buffer, or GPU-side culling implementation.
- Cache streaming is worker-based, but geometry preparation and graphics calls remain on the render thread.
- The 1.1M quad ceiling is still a queue limit, not a performance guarantee.

## Required target-machine validation

Merge this folder into the full ADR Engine tree and compile using its pinned dependencies. Then benchmark the same chart and settings before/after with `benchmarkMode` enabled. Record average FPS, 1% low, p99 frame time, NoteForge build/submit CPU time, queued quads, source-note throughput, and process memory. Do not compare runs with different chart density, scroll speed, skip/compaction settings, camera/resolution, or opponent visibility.
