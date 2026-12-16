# Phase 29: ArcFace Re-ID Wiring - Research

**Researched:** 2026-12-15
**Domain:** Nim 2.2.2 CLI; face tracking with ONNX Runtime embeddings inside the `faces()` decode/detect pipeline, consumed by `reframe`
**Confidence:** HIGH for what exists and for the TRACK-05 verdict (read from source, with line numbers). MEDIUM for the tracker design. LOW for cost and threshold numbers, because nothing was run (compiling Nim and running honeyclip were out of scope for this research). Those numbers must be measured by the phase.

<user_constraints>
## User Constraints (from CONTEXT.md)

No `29-CONTEXT.md` exists yet (`.planning/phases/29-arcface-re-id-wiring/` was empty). The constraints below are the locked items from REQUIREMENTS.md, ROADMAP.md Phase 29 and STATE.md decisions. Treat them as locked until a discuss-phase says otherwise.

### Locked Decisions
- Phase 28 lands before 29 (done, 5/5 plans): both touch `faces.nim` error paths. D-04 stays: explicit `--gpu cuda` is fatal for the standalone detector. D-02: `HONEYCLIP_GPU` is batch-only (reframe does not read it).
- ArcFace stays opt-in. The 261 MB model is never downloaded without opt-in (TRACK-02, D-20 in modelcache.nim). Only `--arcface auto` may fetch.
- The first plan of this phase verifies the 480p versus source coordinate question (TRACK-05) before re-ID is built on top of it (ROADMAP research flag).
- Requirements: TRACK-01..TRACK-06 (text in the Phase Requirements table below). Target for TRACK-04 is at most 30% extra face-stage time.
- Project anti-features (FEATURES.md): no ArcFace by default, no cross-file identity database, no silent no-op flags.

### Claude's Discretion
Everything not listed above: tracker algorithm shape, thresholds, cache format, where the counters live, test fixture construction. Open questions that need a user decision are marked **[USER DECISION]** in "Open Questions".

### Deferred Ideas (OUT OF SCOPE)
- Landmark-aligned ArcFace crops (YuNet landmarks are not decoded today). Only do it if the fixture fails without it.
- `--arcface-threshold` CLI knob, batch-level ArcFace accounting (reframe is not a batch step), persistent identities across files, emotion or attribute inference.
</user_constraints>

<phase_requirements>
## Phase Requirements

| ID | Description | Research Support |
|----|-------------|------------------|
| TRACK-01 | `reframe --arcface` keeps a speaker on the same track ID across cuts and occlusions, with fewer ID switches than IoU-only on a two-speaker fixture | Section "Tracker design" (two-stage matching, lost-track gallery) and "Measuring ID switches" |
| TRACK-02 | Model missing: IoU-only with a notice, exit 0, never download without opt-in | Section "Model resolution and fallback"; `resolveArcfaceModel` already exists |
| TRACK-03 | Embedder GPU failure falls back to CPU embedding, not silently to "off" | Section "GPU to CPU embedder fallback"; reuse `recoverFromFailure` and `GpuFallbackMarker` patterns |
| TRACK-04 | Embed only new/unmatched/ambiguous detections; at most the stated budget (target 30%) of face-stage time | Section "Embed gating" and "Cost budget measurement" |
| TRACK-05 | Crops land correctly on 1080p and 4K | Section "TRACK-05 verdict": the bug is REAL, fix in `reframe.nim` |
| TRACK-06 | Report track count and re-identification count | Section "Reporting" |
</phase_requirements>

## Summary

`reframe --arcface` does nothing today. `src/cmds/reframe.nim:220-225` parses the flag and prints a notice that it is not wired. Worse, `reframe` does not use the tracker at all: it takes `frameData.faces[0]` or the largest face per sampled frame and hard-codes `trackId` 0 (`reframe.nim:316-353`). `FaceTracker.updateTracks` has no production caller (confirmed by grep: only `tests/unit.nim`). So TRACK-01 needs three new things: (a) a tracker run inside `faces()` (the only place the pixels exist), (b) track IDs carried in `FrameFaces` and the face cache, (c) reframe selecting by track ID instead of per-frame largest face. The embedder code (`embeddings.nim`), model cache (`modelcache.nim`, pinned and SHA-256 verified, already present in this machine's cache) and the provider loader exist and work, but the tracker's design blocks re-ID: `computeCostMatrix` sets cost 1e6 when IoU < 0.5 (`assignment.nim:281-283`), so appearance can only re-rank spatially overlapping boxes and can never re-identify a speaker who reappears elsewhere after a cut or occlusion. The two-speaker fixture does not exist either: `resources/` has no multi-face clip, and `build/test-media` only contains single-astronaut clips.

TRACK-05 is a real bug. `faces()` returns boxes in the scaled detection frame (`scale=-1:480`, `faces.nim:371`), and `reframe.nim:330-338` uses them directly against source dimensions. On 1080p, a speaker at source x=968 is detected at x=430 and the crop is centered on 430, so in portrait the crop window covers x=127..733 and misses the speaker. 4K is worse. 480p sources are the only case that works. The fix is a uniform scale of `sourceHeight / 480` applied in reframe before crop math, as a pure, unit-tested helper. Re-ID itself should run in detection space (consistent inside `faces()`).

**Primary recommendation:** Plan 1 fixes and tests TRACK-05 (pure helper + 1080p/4K E2E). Plan 2 adds `BgrView` + injectable embed function to the tracker with two-stage matching (IoU stage unchanged = the baseline, then an appearance stage against a lost-track gallery) with embed gating and counters, tested with mock embeddings. Plan 3 wires it into `faces()` (params, cache key, cache v2 with `trackId`), embedder CPU fallback and `--arcface` resolution. Plan 4 wires reframe selection/reporting and builds the two-speaker fixture plus the real-model measurement (ID switches, cost budget, VRAM).

## Architectural Responsibility Map

Single-process CLI; "tiers" here are pipeline stages.

| Capability | Primary Owner | Secondary | Rationale |
|------------|---------------|-----------|-----------|
| Pixel access for embedding | `faces()` main-thread detect loop (`faces.nim:697-754`) | frame queue slot (BGR, scaled) | Pixels exist only in the pooled slot until `release(q, idx)` (`faces.nim:734`) |
| Track/ID assignment and re-ID | `src/tracking/tracker.nim` (called from `faces()`) | `assignment.nim`, `embeddings.nim` | Needs pixels, so it cannot live in reframe without re-decoding |
| Embedder session + backend fallback | `src/tracking/embeddings.nim` | `src/ml/backend.nim` (`BackendDecision`, markers) | Mirrors `FaceDetector.recoverFromFailure` in `detector.nim:221` |
| Model resolution / download opt-in | `resolveArcfaceModel` (embeddings.nim:51) via `ensureModel` | reframe prints notices | The only 261 MB fetch point |
| Track IDs persisted | `facecache.nim` (`CachedFace.trackId`) | `FrameFaces`/`FaceDetection` | Cheaper than caching 512-float embeddings |
| Detection-to-source coordinate scale | `reframe.nim` (pure helper in `src/reframe/crop.nim`) | none | `faces()` is also used by engage, which only counts faces; keep the detection space stable and cacheable |
| Speaker selection by track ID | `reframe.nim` face-selection loop | `compositor.addKeyframe(trackId)` | Today hard-coded to 0 |
| Track/re-ID report | reframe final summary | `faces.nim` stats accessor (like `lastBackendDecision()`) | TRACK-06 |

## TRACK-05 Verdict (verified by reading the code paths)

**The bug is real. Confidence: HIGH (source read end to end; not executed).**

Evidence chain:

1. `reframe.nim:203-215`: `FaceAnalysisParams(... targetHeight: 480 ...)`, then `frameFaces = faces(bar, container, inputPath, tb, faceParams)` at `:216`.
2. `faces.nim:371-372`: the sampling filter graph is `fps=... , scale=-1:{targetHeight}, format=bgr24`. So every frame the detector sees is `scaledW x 480` (`scaledW = round(srcW*480/srcH)`, queried at `:657-658`).
3. `faces.nim:710-717`: `detectFaces(det, slotData(q, idx), scaledW, scaledH, ...)` runs on the scaled slot, so every `FaceDetection.x/y/width/height` is in scaled (480-high) pixels. `filterBySize` also uses `scaledH` (`:739`). Nothing rescales to the source. The cache stores the same scaled values as `uint16` (`faces.nim:532-542`) and the cache key includes `targetHeight` (`:527`).
4. `reframe.nim:189-190` reads `sourceWidth/sourceHeight` from `codecpar`. Crop sizes are in source pixels (`:250-260`, portrait `targetHeight = sourceHeight`, `targetWidth = sourceHeight*9/16`).
5. `reframe.nim:330-338` computes `faceCenterX = selectedFace.x + selectedFace.width div 2` from the scaled box, then `cropX = faceCenterX - targetWidth div 2`, then clamps to `sourceWidth - targetWidth`. No scale factor anywhere in the file (grep for a scale factor or `480` in reframe.nim finds only the `targetHeight: 480` param at `:205`).
6. The resulting crop is passed to `comp.addKeyframe` and then to ffmpeg `crop=...:x:y` on the source (`:373-399`), which is in source pixels. Mismatch confirmed.

Worked example, 1920x1080 source, speaker face box centered at source (968, 517): detected at scaled (430, 230) (factor 2.25 on a 480-high frame, scaled width 853). Portrait target 606x1080. Current code: `cropX = 430 - 303 = 127`, window 127..733, the speaker at 968 is outside the crop. Correct: `cropX = 968 - 303 = 665`, window 665..1271. For 3840x2160 the factor is 4.5 and the miss is larger. For 480p sources the factor is 1, which is why it was never noticed. Vertical (cropY) is a no-op for portrait (crop height equals source height) and horizontal is a no-op for 16:9 landscape; Square uses both. There is no existing reframe E2E test (no `reframe` in `tests/*.py`), which is how it survived.

**Fix location:** `reframe.nim` between face selection and crop math (`:329-338`), via a new pure proc, for example `detectionToSource(face, detH, srcW, srcH): tuple[cx, cy, w, h]` in `src/reframe/crop.nim`, with unit tests in `tests/unit.nim` next to the crop tests (`tests/unit.nim:3196`). Use one uniform factor `sourceHeight / targetHeight(480)` for both axes: `scale=-1:480` preserves the aspect ratio, and the factor is independent of cache hits (the cache-hit path returns before the graph is built, `faces.nim:625-626`, so `scaledW` is unknown there). Do not change `faces()` output space: engage consumes it only as counts (`engagement.nim:53`), the cache is keyed on it, and ArcFace crops are correct in it (the embed crop must come from the scaled slot that the boxes belong to). Pass the same constant (`const DetectHeight = 480`) to both `FaceAnalysisParams.targetHeight` and the helper so they cannot drift. The edge case "source shorter than 480" upscales and the factor is below 1; the same formula holds.

Verification: unit test (1080p and 4K numbers above, 480p identity, odd widths, clamping) plus an E2E on the existing `build/test-media/face4k_20s.mp4` and `face720_10s.mp4` (astronaut at a known position from the generator's `scale/pad` filters, see `tests/ml/make_test_media.sh:30-40`): run reframe, extract a frame from the output, and run YuNet on it to assert the face lies inside the output frame at roughly the horizontal center. Unverified: rotation metadata (display matrix) and non-square pixel aspect; the filter graph hard-codes `pixel_aspect=1/1` (`faces.nim:298`). Out of scope unless cheap; note as a risk.

## What exists today (item 1)

| Piece | Where | State |
|-------|-------|-------|
| Pinned spec, SHA-256, size 261036388, env override `HONEYCLIP_ARCFACE_MODEL` | `modelcache.nim:30-35` | Done and tested (`t_modelcache.nim`, `t_embedder.nim`) |
| `ensureModel(spec, allowDownload, download)`: env override, cache hit (size+SHA-256 verify), else download only if `allowDownload`, temp `.part`, checksum, atomic move | `modelcache.nim:102-147` | Done. A cache hit re-hashes 261 MB each call (about a second; fine, but count it as one-time model load, not per-frame) |
| `resolveArcfaceModel(arg)`: `""` returns nothing (no network), `"auto"` calls `ensureModel(..., allowDownload=true)`, path must exist | `embeddings.nim:51-61` | Done, no caller outside tests |
| `FaceEmbedder` (own `OrtEnv` + `OrtSession`, move-only), `initEmbedder(path, backend)` through `loadModelWithProviders`, raises `EmbeddingError` | `embeddings.nim:11-49` | Works on CPU/CUDA. Creates its own `initOrtEnv` instead of `sharedOrtEnv()` (`detector.nim:42`) |
| `preprocessFace`: box to 112x112 CHW RGB, raw 0..255 (`ArcFaceRawInput = true`), nearest-neighbour resize, unaligned, non-square | `embeddings.nim:63-123` | Works on packed BGR24 with stride. Quality risks: aspect squash, no margin, aliasing |
| `extractEmbedding`: runs input `data` to output `fc1`, L2-normalizes | `embeddings.nim:125-186` | **Swallows `OrtError` and every `Exception`, returns `@[]`** (`:181-186`), so any GPU failure looks like "no embedding" |
| `cosineSimilarity` | `embeddings.nim:188-208` | Done |
| `FaceTracker` (Kalman, `embedder: Option[FaceEmbedder]`, `embedderError`), `newTracker(modelPath, maxAge=90, minHits=3, backend)` | `tracker.nim:18-60` | Catches `EmbeddingError` and silently degrades to IoU-only (`:55-58`); `embeddingThreshold = 0.7` is declared and **never read** |
| `updateTracks(tracker, detections, frame: ptr AVFrame)` | `tracker.nim:62-191` | No production caller. Embeds every detection every call (`:96-109`), assumes `frame.data[0]` is packed BGR (it is not for decoder frames), and the pooled slot is not an `AVFrame` |
| `computeCostMatrix` / `hungarianAssignment` | `assignment.nim:249-360` | Cost = `0.7*(1-IoU) + 0.3*(1-cos)`, **IoU < 0.5 is cost 1e6** (`:281-283`), so appearance cannot re-ID across cuts. "Hungarian" is greedy min-cost (`:325-360`). Kalman `predictedBboxes` is computed (`tracker.nim:89-92`) but never used for matching |
| Smoothing of track embedding (0.9/0.1) | `tracker.nim:139-149` | Not re-normalized after blending, and alpha is per update, not per elapsed time |
| `Track`/`TrackedFace`/`TrackingState` | `types.nim` | `Track.embedding` single vector, no gallery, no lost-state timestamps |
| Backend decision plumbing | `backend.nim`, `detector.nim` (`BackendDecision.recovered`, `fellBack`, `useOnnx`, `lastBackendDecision()`), markers `GpuFailureMarker`/`GpuFallbackMarker` | Done (Phase 28). `fallback()` comment at `detector.nim:118-119` says reframe reads `useOnnx` to place ArcFace |
| `reframe --arcface` | `reframe.nim:55,80-81,105,152-153,220-225` | Accepts a value (`auto` or a path); prints "not used yet". README lines 177 and 190 document the same non-behaviour and must be rewritten |
| Unit tests for tracker | `tests/unit.nim:3607-3990` (19 `tracker-*` tests, all pass `nil` frames), mock embeddings `tests/fixtures/mock_embeddings.nim`, synthetic faces `tests/fixtures/synthetic_faces.nim`, `tests/ml/t_embedder.nim` (10 checks incl. opt-in real-model similarity and CPU-vs-CUDA parity) | Keep green: keep a `ptr AVFrame` overload as a thin wrapper |
| Landmarks | Not decoded: grep for "landmark" in `src/ml` only hits the libfacedetection comment; `FaceRect` has no landmark fields | Alignment is not possible without changing `yunet_decode.nim` |
| ArcFace model on this machine | `%LOCALAPPDATA%\honeyclip\models\arcfaceresnet100-8.onnx`, 261036388 bytes (exact pinned size) | Real-model tests can run without network |

## Standard Stack

No new packages. Everything is already in the repo.

| Component | Version | Purpose | Source |
|-----------|---------|---------|--------|
| ONNX Runtime | 1.30.1 prebuilt (`nimble fetchort`, `build/lib/ort`) | Embedder session on CPU/CUDA (and CoreML) | CLAUDE.md; `build/lib/ort/VERSION` present [VERIFIED: ls] |
| ArcFace `arcfaceresnet100-8.onnx` | pinned onnx/models commit `c5cae0f...`, SHA-256 `f3a6bc28...` | 512-d embedding, input `data` [1,3,112,112], output `fc1` | `modelcache.nim:30-35` [VERIFIED: file read; size matches cache copy] |
| YuNet 2026may | pinned opencv_zoo commit | Detection (already wired) | `modelcache.nim:24-29` |
| Nim std/unittest | Nim 2.2.2 | Tests | repo convention |

**Package Legitimacy Audit:** Not required. This phase installs no external package (npm/PyPI/crates). slopcheck was not run. If the planner adds a fixture download (a second portrait image), it must be SHA-256 pinned like `astronaut.png` in `tests/ml/make_test_media.sh:11-20`, with the licence recorded in `tests/fixtures/yunet/README.md` style.

## Architecture Patterns

### Data flow (new)

```
faces()  (faces.nim)
  decode thread: packets -> fps/scale=-1:480/format=bgr24/scdet -> pool slot (BGR, scaledW x 480, sceneScore in slot meta)
  main thread, per slot:
    YuNet detect (existing, recoverFromFailure chain)
    filterBySize -> consensus -> stableFaces            (detection space)
    IF tracking on (reframe only):
      tracker.update(stableFaces, BgrView(slotData, stride, scaledW, scaledH), isCut = slotSceneScore >= sceneThreshold, ts)
        stage 1: IoU match live tracks (unchanged baseline, no pixels)
        classify detections: clear / ambiguous / unmatched
        embed ONLY ambiguous + unmatched (+ new-track birth embed), via embed fn
        stage 2: cosine match leftover detections vs gallery of lost + unmatched tracks (no IoU gate)
        create new track for leftovers; count re-identifications
      FaceDetection.trackId = id, FaceDetection.reid flag
    release(q, idx)   (AFTER tracking: pixels are needed until here)
  cache write (version 2: + trackId, reid) ; stats accessor lastTrackingStats()
reframe.nim
  resolve --arcface -> path | notice (IoU-only)
  faces(params with tracking/arcface)
  per sampled frame: follow chosen trackId with hysteresis, else largest face
  detectionToSource() scale -> crop -> compositor.addKeyframe(ts, crop, trackId)
  summary: "Tracks: N found, M re-identifications (ArcFace: <backend>)"
```

### Recommended structure (touch list)

```
src/tracking/types.nim        Track: + gallery: seq[seq[float32]], lastSeenTs, embedAge; TrackStats object
src/tracking/embeddings.nim   extractEmbedding raises EmbeddingError on OrtError (catch OrtError only); recovery proc; sharedOrtEnv
src/tracking/assignment.nim   keep computeCostMatrix (IoU stage); add appearanceAssign (cosine, gallery, margin rule)
src/tracking/tracker.nim      BgrView, EmbedFn seam, update(), gating, counters; keep updateTracks(ptr AVFrame) wrapper
src/analyze/faces.nim         FaceDetection.trackId/reid, FaceAnalysisParams.track/arcfacePath, cache key, lastTrackingStats()
src/facecache.nim             CachedFace.trackId:int16 + reid:bool, FACE_CACHE_VERSION = 2
src/reframe/crop.nim          detectionToSource(...)
src/cmds/reframe.nim          resolve model, notices, follow-track selection, scale fix, summary lines, help text
README.md                     rewrite the two "not wired" statements (lines 177, 190) and document the new flag, report line, fallbacks
tests/...                     see Validation Architecture
```

### Tracker design (item 3)

**Where IoU matching happens today:** `tracker.nim:112-119` (`computeCostMatrix` then `hungarianAssignment`), with `iou()` at `assignment.nim:218`. The same 0.5-IoU idea is duplicated in `faces.nim:83-106,132-143` (the consensus filter), which is independent and stays as is.

**Keep stage 1 exactly as it is.** It is the "IoU-only" baseline TRACK-01 compares against. Run the baseline and the ArcFace variant through the same code with the embed function absent, so the comparison is honest. (Known weaknesses left alone: greedy assignment, Kalman prediction unused. Fixing them would change the baseline and 19 passing tests.)

**Sample-domain units.** `maxAge = 90` and `minHits = 3` assume 30 fps (`tracker.nim:30`), but `faces()` samples at 1 to 5 fps (`baseFps 1.0`, `maxFps 5.0`), so 90 "frames" is 18 to 90 seconds of memory and merges different people (PITFALLS #10). Pass sample-domain values, or better define lifetimes in seconds and convert with the sample timestamps (the slot gives `timestamp`). Kalman `predict` has no dt term (`kalman.nim` per-call), so it is rate-dependent too; since prediction is unused for matching, ignore it.

**Embed gating (TRACK-04).** Classify each detection after stage 1 using only IoU values (no pixels):
- **Clear match:** exactly one live track has IoU >= `iouThreshold` (0.5) with this detection, no other detection also claims that track, and the track is not newly lost. No embedding. (This is the overwhelmingly common case: one stable face.)
- **Ambiguous:** two or more tracks/detections compete (IoU above a small floor, say 0.1, with more than one counterpart), or best IoU lies in a band just under the threshold. Embed the competing detections.
- **Unmatched / new:** no live track at IoU >= threshold. Embed (this is the re-ID path, and the birth embedding of a genuinely new track).
- **Cut frame:** if `slotSceneScore(q, idx) >= params.sceneThreshold` (slot meta already carries it, `faces.nim:424`, `framequeue.nim:137-142`), spatial continuity is void, so treat every detection as unmatched. This is what makes "across cuts" work and keeps the embed count low on non-cut frames.
- **Refresh (optional, budget permitting):** a matched track gets at most one new gallery exemplar every ~2 s of media time, only when IoU is high and the face is >= 40 px in the 480p slot. Default this off unless the fixture needs it.
- **Never embed** faces under ~40 px tall in detection space or with low confidence (noise, and it would pollute galleries). In detection space a 480p frame has few such pixels; note the embed crop comes from the scaled 480p slot, not the source, so small faces embed poorly. Accepting this keeps cost bounded; a source-resolution crop would need a second decode path (rejected for this phase).
- **Cap:** hard limit of embeds per sample (for example 4) and per second, with counters, so a crowd cannot blow the budget.

**Stage 2 (re-ID).** For unmatched/ambiguous embedded detections, compute cosine against the gallery of every track that is not matched this sample (lost tracks and live-but-unmatched), with no IoU gate. Accept the best candidate only if `cos >= reidThreshold` AND `best - second >= margin` (so two similar candidates do not flip a coin) AND the pairing is one-to-one (greedy by descending cosine). Otherwise create a new track. A track revived this way counts as one **re-identification** (only when the track had been lost, `timeSinceUpdate > 0`, or the revival crosses a cut). Keep lost tracks with embeddings in a gallery that outlives the IoU `maxAge` (the purpose is across cuts), bounded to N identities (for example 16, LRU). Gallery per track: mean of up to K=5 L2-normalized exemplars, re-normalized after every change (the current smoothing never re-normalizes, PITFALLS #12); update only on high-confidence matches (IoU high and cosine high) to avoid polluting identities at crossings.

**Threshold.** Start at cosine 0.5 with margin 0.05 and pick the final value from fixture data, not from "0.7 per research" (`embeddings.nim:198`, `tracker.nim:49`; FEATURES.md suggests 0.4 to 0.5). `embeddingThreshold` is dead today; either wire it or delete it. [ASSUMED] numbers; to be calibrated on the real fixture with similarity distributions printed by the test (same person across poses versus different people).

**Preprocessing quality.** Replace the nearest-neighbour resize with a margin-expanded (about 10 to 20%), squared crop and bilinear or area sampling, keeping the `ArcFaceRawInput` contract (raw 0..255 RGB, the graph normalizes internally; `t_embedder.nim:89` pins it). Add a golden test that a coloured square lands in the right channel/region (PITFALLS #11). Landmark alignment stays deferred.

**Seams for tests.** `EmbedFn = proc(view: BgrView, box: FaceRect): seq[float32]` injected into the tracker (default: the real embedder). Unit tests then use `mockEmbedding(seed)` from `tests/fixtures/mock_embeddings.nim` with no ONNX. This mirrors the `SessionFactory` seam in `detector.nim:144`. `BgrView = object(data: ptr uint8, stride, width, height: int)` replaces `ptr AVFrame` (the pooled slot is not an AVFrame).

### Measuring ID switches on a two-speaker fixture (item 3, last part)

There is **no** two-speaker fixture. `resources/` holds only generic media (`testsrc*.mp4`, audio), `tests/fixtures/yunet/face_320x320.bgr` is one astronaut frame, and `tests/ml/make_test_media.sh` builds single-astronaut clips into gitignored `build/test-media/`. Mock-embedding unit tests (synthetic boxes) prove the algorithm; they cannot prove the real model separates two people. Do both.

1. **Algorithmic regression test (CI, deterministic, no ONNX):** `tests/ml/t_reid_tracker.nim` drives the tracker with synthetic boxes plus mock embeddings: two identities, a cut that swaps their screen positions, an occlusion (faces absent for N samples) then reappearance elsewhere, and a crossing. Run the identical script with the embed fn unset (IoU-only) and set; assert `switches(arcface) < switches(iou)`, `switches(iou) >= 2` (the fixture must actually break the baseline, otherwise the test is vacuous), and exact gating counts (embeds only on unmatched/ambiguous/cut).
2. **Real-model fixture (opt-in, gated on `HONEYCLIP_ARCFACE_MODEL` or the cached model):** extend `make_test_media.sh` with `face2speakers_20s.mp4` (1280x720, 30 fps, built with ffmpeg overlays, deterministic ground truth by construction): speakers A and B are two different public-domain portraits (A = the existing SHA-pinned astronaut.png; B = a second NASA-type portrait, SHA-pinned download; licence recorded). Timeline: both visible side by side; hard cut with positions swapped (IoU-only will swap IDs); A occluded by a black box for a few seconds then visible; hard cut to a close-up of B only; cut back to the pair. Ground-truth speaker per time and approximate box center are known from the overlay coordinates.
3. **Metric:** run `faces()` through the existing developer harness `tests/ml/faces_harness.nim` (already dumps per-frame faces as JSON, copies the clip to a temp dir to avoid cache collisions); extend it with `--arcface PATH` and `trackId` in the JSON. A scorer (Nim or Python) maps each detection to the ground-truth identity by nearest known center, then counts **ID switches** = times the track id attached to one ground-truth identity differs from the previous one used for that identity, plus **fragmentation** (distinct ids per identity). Assert `arcface switches < IoU-only switches` on the same clip, and print both numbers into the plan summary (the evidence for success criterion 1).
4. The face-quality caveat: YuNet must detect both portraits on the composited clip at `minConfidence 0.3`. Phase 28 runs detected the astronaut in `face720_10s.mp4`, so the pipeline works for that image; the second portrait must be checked in Wave 0 (fixture sanity step) before any re-ID work depends on it.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Model download, checksum, atomic install | New downloader | `ensureModel` / `resolveArcfaceModel` | Already pinned, SHA-256, temp file, tested |
| Backend choice and GPU failure recovery | New decision logic | `BackendDecision`, `resolveBackend`, the `recoverFromFailure` pattern, `GpuFallbackMarker` | Phase 28 contract; markers are what batch/tools key on |
| ORT session creation with providers | Direct ORT calls | `loadModelWithProviders` | CUDA options, DLL search, CoreML handled |
| Cosine, IoU, Kalman | New math | `cosineSimilarity`, `iou`, `kalman.nim` | Exists and tested |
| Face cache | New file | `facecache.nim` with a version bump | Same invalidation story |
| Test fixtures for embeddings/boxes | Ad-hoc | `tests/fixtures/mock_embeddings.nim`, `synthetic_faces.nim` | Existing deterministic generators |

## Common Pitfalls

1. **IoU gate blocks re-ID** (`assignment.nim:281`): wiring embeddings into `updateTracks` as-is yields zero re-identifications. Needs a separate appearance stage. Warning sign: re-ID count stays 0 on the cut fixture.
2. **Pixel lifetime:** the slot is recycled at `release(q, idx)` (`faces.nim:734`); tracking must finish before it (or copy faces). Passing the wrong buffer gives garbage embeddings, not an error.
3. **Detection space versus source:** embed crops must use the scaled slot and scaled boxes together. Convert to source only in reframe, after tracking. A box scaled but a buffer full-res (or vice versa) silently crops the wrong region. Pin with a coloured-square golden test.
4. **Silent degradation:** `extractEmbedding` returning `@[]` on any exception hides CUDA OOM and also swallows `Defect`s. Catch `OrtError` only; recover once; otherwise announce.
5. **Cache poisoning:** `toCacheArgs` (`faces.nim:521-530`) currently has no tracking input, so a cached IoU run would be served to an `--arcface` request. Add tracking mode and embedder identity (model SHA prefix) to the key only when tracking is on, so engage caches stay valid. A format change needs `FACE_CACHE_VERSION` 2 (`facecache.nim:27`); a version mismatch raises in `loadFaceCache`, and `readFaceCache` catches every exception and returns none (`facecache.nim:119-122`), so old caches are a safe miss [VERIFIED: source read].
6. **Cache hit loses stats:** counters from the run are not in the cache. Persist `trackId` and a `reid` flag per face so a cached run can still report distinct-track and re-ID counts.
7. **Move-only ORT types:** `FaceEmbedder` holds a move-only `OrtSession`/`OrtEnv`. `Option[FaceEmbedder]` and `tracker.embedder.get()` already work; do not copy. Field destruction order matters (session before env, `embeddings.nim:13-16`). If switching to `sharedOrtEnv()`, the embedder should hold no env.
8. **Windows `-d:ssl` and MinGW quirks** for tests: see "Windows realities".
9. **Smoothing drift and polluting updates** (PITFALLS #12): re-normalize, update only on confident matches.
10. **Hysteresis in reframe:** following a track must not snap when ids change; keep the existing 0.5 s debounce (`reframe.nim:284`) and fall back to largest-face only when the followed track is gone.

## Model resolution and fallback (item 4, TRACK-02)

How it works today: `resolveArcfaceModel("")` returns an empty path with no network (tested: `t_embedder.nim:55-60`). `"auto"` calls `ensureModel(ArcFaceSpec, allowDownload = true)`: env override `HONEYCLIP_ARCFACE_MODEL` wins (no hash check, by design), else the cache file `%LOCALAPPDATA%\honeyclip\models\arcfaceresnet100-8.onnx` if its size and SHA-256 match, else download to a `.part`, verify, move. An explicit path must exist. Nothing else in `src/` calls it, and `reframe` currently never resolves anything, so nothing can download today.

Required behaviour in reframe:
- Resolve **only** when `arcfacePath != ""`. Not passing `--arcface` must not touch the model cache or the network (add an E2E that sets `HONEYCLIP_MODELS_DIR` to an empty temp dir and `HONEYCLIP_MODELS_URL` to a dead loopback URL and asserts no download attempt and success).
- On `err != ""` (missing path, download failed, checksum mismatch, load failure): one visible notice (`warning`/`info` plus `conwrite`), `IoU-only tracking` continues, exit 0. The existing `tracker.embedderError` field exists for the load-failure message. `--arcface PATH` pointing at nothing must not fail the run.
- `--arcface auto` with the model absent: print a size notice before the fetch (about 261 MB); this is the opt-in. If the user passed only a path or nothing, never fetch. A model found via `HONEYCLIP_ARCFACE_MODEL` needs no fetch.
- `--arcface` with `--no-faces`: print a notice that it is ignored.
- Hash verification of a cache hit costs one pass over 261 MB per run; report it inside "model load time", not per-frame cost.
- If ORT is unavailable (`decision.useOnnx == false`, detector fell back to libfacedetection) the embedder cannot run: notice and IoU-only. Note `ArcFaceRawInput` and the embedder are compiled only with `-d:enable_ort`; stub builds return a clear `EmbeddingError` that the same fallback path handles.

## GPU to CPU embedder fallback (item 5, TRACK-03)

Reuse these Phase 28 contracts exactly: embedder backend = detector backend when `lastBackendDecision().useOnnx` (comment at `detector.nim:118`), `--gpu cpu` means CPU embedder, `recovered` set only when an accelerator was actually tried and failed, notices appended and printed on the main thread, no logging inside the inference proc, marker written straight to stderr so `-q` cannot hide it.

Design (mirror of `detector.nim:156-253`):
- Failure at **open**: `initEmbedder(path, CUDA)` raising `EmbeddingError` must retry on CPU (today `newTracker` swallows it and goes IoU-only, which is the exact silent-off bug). Notice: `CUDA session failed (<why>); using CPU`.
- Failure at **run**: `extractEmbedding` raises `EmbeddingError` (from `OrtError`); a new `recoverEmbedder(var FaceEmbedder, why, factory)` releases the session, reopens on CPU, sets `recovered`, appends notice `CUDA embedding failed (<why>); retrying on CPU`, the same embed is retried once. If the CPU session fails too, disable embedding with a loud notice `ArcFace embedding failed on CPU (<why>); continuing with IoU-only tracking` (not silent). Sticky: once down, never back up in the process (PITFALLS #7).
- Test seam: an injectable session factory for the embedder, like `SessionFactory` in `detector.nim:144`, with tests that throw on open and on run (`t_detector.nim` already does this for YuNet).
- Marker: after `faces()` returns, reframe writes `GpuFallbackMarker & " ArcFace embedding fell back to CPU: <reason>"` to stderr when the embedder recovered, in the same shape as `engagement.nim:316-324`. reframe is not a batch step, so the marker is for consistency and tooling; keep the format.
- Explicit `--gpu cuda`: D-04 makes the detector fatal when CUDA fails. For the embedder, an optional feature that must "never make reframe fail" (FEATURES.md), I recommend it still falls back to CPU with the marker. **[USER DECISION]** (see Open Questions).
- Measure real VRAM: ResNet100 adds a second, larger session beside YuNet's roughly 280 to 360 MiB (28-05-SUMMARY, GPU-07). The 3090 Ti currently has 23028 MiB total, 3076 MiB used by the desktop (nvidia-smi). Measure the embedder session with the existing `tests/ml/vram_before_after.sh` / `vram_probe.nim` pattern and record it; do not assume. [ASSUMED: "hundreds of MB more"; PITFALLS #8 says more than 261 MB, unmeasured.]

## Cost budget measurement (item 6, TRACK-04) and reporting (TRACK-06)

**Define the metric before coding.** Face-stage time = wall-clock of one `faces()` call (decode + scale + detect + consensus + track + embed) on the same clip, same `--gpu`, cache bypassed (the harness copies the clip to a temp dir, so no cache hit). Budget: `(T_arcface - T_iouonly) / T_iouonly <= 30%`, measured steady state (median of 3 runs after one warm-up), with one-time model resolution/hash/session creation reported **separately**, not counted in the 30% (a 261 MB hash and session create are fixed costs; state this explicitly). Report on CPU and on CUDA; the budget must hold on the CPU path where ResNet100 is slow, which is what forces the gating. **[USER DECISION]** if the user wants model load included.

Instrumentation: the tracker keeps `embedCalls`, `embedSeconds` (monotonic clock), `samples`, `cutSamples`, `ambiguousEmbeds`, `unmatchedEmbeds`, `skippedSmall`, `capSkipped`; `faces()` exposes them via an accessor in the style of `lastBackendDecision()`/`lastDetectorId()` (module variable, set at the end of the run). The harness JSON reports `faceStageSeconds`, `embedSeconds`, `embedCalls`, `peakMemory`. A quick sanity bound without running anything: at 5 fps sampling a 60 s clip is at most 300 samples; if the baseline stage costs about tens of ms per sample, a 30% budget leaves roughly 10 ms per sample, and a ResNet100 forward is on the order of 100 ms or more on CPU, so the budget implies at most about one embed per ten samples on CPU. That is [ASSUMED] arithmetic from the PITFALLS note (about 24 GFLOPs per face); it is why gating, the cut rule and the cap are mandatory, and why the target is only provable by measurement.

**Reporting (TRACK-06).** Counters kept by the tracker: `tracksCreated` (distinct ids ever created, minus none; define "found" as confirmed tracks that reached `minHits`, to exclude one-sample false positives, or report both, **[USER DECISION]**) and `reidCount` (revivals of a lost track by appearance). `reframe` prints, in the final block next to `Fallback usage` (`reframe.nim:431-432`), for example: `  Tracks: 3 found, 2 re-identifications (ArcFace on cuda)` and for IoU-only `  Tracks: 4 found, 0 re-identifications (IoU only)`. Also `info` lines: `[gpu] arcface: cuda (<device>)` (the log line FEATURES.md says WR-11 removed) and the model-load time. From a cache hit, derive the track count from cached `trackId`s and the re-ID count from the cached `reid` flags; label it `(from cache)`.

## Code Examples

### Pure source-space conversion (TRACK-05 fix shape)
```nim
# src/reframe/crop.nim (new). One uniform factor: scale=-1:H preserves aspect.
const DetectHeight* = 480           # same constant FaceAnalysisParams.targetHeight uses
proc detectionToSource*(x, y, w, h, srcW, srcH: int,
                        detH = DetectHeight): tuple[cx, cy, w, h: int] =
  let f = srcH.float / detH.float
  (cx: int((x + w div 2).float * f), cy: int((y + h div 2).float * f),
   w: int(w.float * f), h: int(h.float * f))
# reframe.nim:330-338 then uses cx/cy and the existing clamp to source bounds.
```

### Embedder recovery (shape, mirrors detector.nim:221)
```nim
proc recoverEmbedder*(e: var FaceEmbedder, why: string,
                      factory: EmbedSessionFactory = realEmbedSession): bool =
  ## true: reopened on CPU, caller retries the same embed once.
  ## false: nothing left; caller disables embedding with a loud notice.
  if e.backend == CPU: return false
  let was = e.backend
  reset(e.session)                     # release the failed session first
  e.notices.add $was & " embedding failed (" & why & "); retrying on CPU"
  try:
    e.session = factory(e.modelPath, CPU); e.backend = CPU; e.recovered = true
    true
  except CatchableError as ex:
    e.notices.add "CPU session also failed (" & ex.msg & ")"; false
```

### Gating predicate (pure, unit-testable)
```nim
type EmbedReason* = enum erNone, erUnmatched, erAmbiguous, erCut, erBirth
proc classify*(iouRow: seq[float], isCut: bool, claimedBy: int,
               iouThr = 0.5, ambigFloor = 0.1): EmbedReason = ...
```

## State of the Art

| Old | Current | Impact |
|-----|---------|--------|
| Embed every detection every frame (`tracker.nim:96-109`) | Embed only new/unmatched/ambiguous plus cut frames | Only way to meet the 30% budget |
| Single mean embedding per track | Small exemplar gallery + lost-track retention | Better after long occlusion/cuts |
| Unaligned nearest-neighbour crop | Margin-expanded square bilinear crop (alignment deferred) | Fewer false negatives at fixed threshold |
| Reframe largest-face per frame, trackId 0 | Follow track with hysteresis | Smooth speaker-following |

**Deprecated/dead in this codebase:** `embeddingThreshold` field (unread), the Kalman `predictedBboxes` result (unused), the greedy "Hungarian".

## Runtime State Inventory

Not a rename/migration phase. State worth noting: existing `.honeyclip/` face caches next to videos (version 1) become unreadable after the format bump; they are keyed per file/args and are a safe cache miss, nothing to migrate. Model cache and ORT folders are unchanged.

## Windows build/test realities (item 7)

Verified from the repo and this machine (2026-12-15):
- `nim.exe` can return from `nim c -r` while still compiling. Always use `bash tests/run_nim_test.sh <file.nim> [flags]`, which deletes the exe, compiles, waits for `nim.exe` to exit (cap `RUN_NIM_TEST_WAIT_SECS`, default 1800), runs, and prints `RUN_NIM_TEST: rc=.. ok=.. failed=..`. It adds `-d:enable_ml` if `build/lib/libfacedetection.a` exists and `-d:enable_ort` if `build/include/onnxruntime/onnxruntime_c_api.h` exists, uses the mingw gcc from choosenim. Run test binaries one at a time (Phase 28 did all 54 serially).
- `.gitignore` begins with `tests/*` and re-includes selectively: `tests/*.nim`, `tests/*.py`, `tests/fixtures/*.nim`, `tests/ml/*.nim`, `tests/ml/*.sh`, `tests/batch/*.nim`, `tests/batch_e2e/*.py`, the yunet fixtures. Anything else (a new directory such as `tests/reframe/`, new fixture files like `.json`, `.mp4`, `.md` outside the listed ones) needs `git add -f` or a new `!` rule in `.gitignore`. New files under `tests/ml/` and `tests/*.py` are fine. `tests/ml/*.exe` is ignored. Generated media goes to `build/test-media/` (ignored).
- GPU tests need the env that Phase 28's real run used: `CUDA_PATH` = CUDA v12.9, `HONEYCLIP_CUDA_DIR` = the cuDNN 9 bin dir, `HONEYCLIP_ORT_DIR=build/lib/ort`, `HONEYCLIP_FACE_MODEL=tests/fixtures/yunet/face_detection_yunet_2026may.onnx` for offline detector, `HONEYCLIP_ARCFACE_MODEL` for the real embedder (or rely on the cache copy, which exists), and `HONEYCLIP_TEST_CUDA=1` to enable the CPU-vs-CUDA checks in `t_embedder.nim:116`/`t_cuda_parity.nim`. This research shell had none of `HONEYCLIP_*` or `CUDA_PATH` set (`env | grep`), so the executor must set them explicitly per command.
- Nim 2.2.2 at `~/.nimble/bin/nim`; `honeyclip.exe` (115.9 MB) is already built at the repo root; rebuild with `nimble make` (prints a spurious "Failed to execute task" even on success; check the output file; LTO off on Windows).
- `nimble test` builds everything and is slow; per-task use `run_nim_test.sh` on the specific file. The full unit file `tests/unit.nim` currently has ok=435 checks.
- ffmpeg is on PATH here (WinGet link) and honeyclip's own build is preferred (`ffmpegBin()`); reframe's render step shells out to ffmpeg.
- Do not hold nim/honeyclip processes open between tasks; per STATE/28-05 the earlier phase verified none were left running.
- Commit hygiene: STATE.md/ROADMAP.md are not staged by research; docs for this phase are under `.planning/phases/29-arcface-re-id-wiring/` (check `git check-ignore` if `git add` refuses).

## Environment Availability

| Dependency | Required By | Available | Version | Fallback |
|------------|-------------|-----------|---------|----------|
| NVIDIA GPU + driver | TRACK-03 real-GPU check, VRAM measurement | yes | RTX 3090 Ti, 23028 MiB total, 3076 MiB in use (nvidia-smi) | CPU-only runs |
| ONNX Runtime | embedder | yes | `build/lib/ort` (onnxruntime.dll, providers_cuda/shared; 1.30.1 per CLAUDE.md) | none needed |
| ArcFace model | real-model tests | yes | `%LOCALAPPDATA%\honeyclip\models\arcfaceresnet100-8.onnx`, 261036388 bytes | env override; tests skip |
| YuNet model | detection | yes | cached 229738 bytes + `tests/fixtures/yunet` copy | libfacedetection |
| Nim | build | yes | 2.2.2 | none |
| ffmpeg | fixture generation, reframe render | yes | on PATH | honeyclip build |
| Python | `tests/*.py` E2E | yes | `C:\Python314` | none |
| Second portrait image (for speaker B) | fixture | not yet | needs a pinned public-domain source (network at fixture-build time only) | synthesize with one face + hue/flip is NOT acceptable (same identity); must be a different person |
| `honeyclip.exe` | E2E | yes | built 2026-12-15 | `nimble make` |

## Validation Architecture

Nyquist validation is enabled (`.planning/config.json` has no `nyquist_validation: false`; `workflow` keys are research/plan_check/verifier). Suitable for `29-VALIDATION.md`.

### Test Framework
| Property | Value |
|----------|-------|
| Framework | Nim `std/unittest` via `tests/run_nim_test.sh`; Python `unittest` E2E (`tests/test_reframe.py`, new; `tests/*.py` is un-ignored) |
| Config file | none (flags in `run_nim_test.sh` and `honeyclip.nimble`) |
| Quick run command | `bash tests/run_nim_test.sh tests/ml/t_reid_tracker.nim` (pure, mock embeddings) |
| Full suite command | `nimble test` plus every `tests/ml/t_*.nim`, `tests/batch/t_*.nim` via `run_nim_test.sh`, `python tests/test_reframe.py`, `python tests/test_batch.py` |

### Phase Requirements to Test Map
| Req | Behavior | Type | Automated command | Exists |
|-----|----------|------|-------------------|--------|
| TRACK-05 | `detectionToSource`: 480/1080/4K numbers, clamping, odd sizes | unit | `bash tests/run_nim_test.sh tests/unit.nim` (new `reframe-scale-*` tests) | Wave 0 |
| TRACK-05 | Speaker inside crop on 1080p and 4K output | E2E | `python tests/test_reframe.py` (uses `build/test-media/face720_10s.mp4`, `face4k_20s.mp4`; ffmpeg frame grab + YuNet check) | Wave 0 |
| TRACK-01 | Fewer switches with embeddings than IoU-only; baseline must switch at least twice | unit | `bash tests/run_nim_test.sh tests/ml/t_reid_tracker.nim` | Wave 0 |
| TRACK-01 | Same on real two-speaker clip with real ArcFace | integration, opt-in | `HONEYCLIP_ARCFACE_MODEL=... bash tests/run_nim_test.sh tests/ml/t_reid_fixture.nim` | Wave 0 (fixture needs building) |
| TRACK-02 | `--arcface` missing path/model: notice, exit 0, IoU-only; no flag means no network; no download without `auto` | E2E | `python tests/test_reframe.py` (empty `HONEYCLIP_MODELS_DIR`, dead `HONEYCLIP_MODELS_URL`) | Wave 0 |
| TRACK-02 | `resolveArcfaceModel` never downloads for `""`, path | unit | `t_embedder.nim` (exists, 10 checks) | exists |
| TRACK-03 | Open failure and run failure on CUDA retried on CPU, `recovered` set, notice emitted, CPU failure announces | unit | `bash tests/run_nim_test.sh tests/ml/t_embedder.nim` (new factory-injected tests) | Wave 0 additions |
| TRACK-03 | Real CUDA to CPU embedding similarity > 0.99 | integration, opt-in | `HONEYCLIP_TEST_CUDA=1 HONEYCLIP_ARCFACE_MODEL=... bash tests/run_nim_test.sh tests/ml/t_embedder.nim` | exists |
| TRACK-04 | Gating classes and counters: no embed for a clear single-face match; embed on cut, new, ambiguous; cap respected | unit | `t_reid_tracker.nim` | Wave 0 |
| TRACK-04 | Face-stage overhead <= 30% (steady state) CPU and CUDA | measurement | extended `tests/ml/faces_harness.nim --arcface`, recorded in the summary | Wave 0 harness change |
| TRACK-06 | Summary line with track and re-ID counts, also from cache | E2E | `python tests/test_reframe.py` (parse `Tracks:` line) | Wave 0 |
| cache | v2 round trip with `trackId`/`reid`; key differs with tracking; v1 file is a miss | unit | new tests next to existing face-cache tests (`tests/unit.nim`) | Wave 0 |
| regression | tracker unit tests (19) and embedder tests still pass | unit | `tests/unit.nim`, `t_embedder.nim` | exists |

### Sampling Rate
- **Per task commit:** the single relevant test file via `run_nim_test.sh` (budget: compile on Windows takes minutes, so one file per task).
- **Per wave merge:** all `tests/ml/t_*.nim` and `tests/unit.nim`, one at a time, plus `python tests/test_reframe.py`.
- **Phase gate:** all suites green (as in Phase 28: unit 435, ml, batch, social, test_batch.py) plus the recorded measurements: ID-switch counts (IoU-only vs ArcFace), face-stage overhead %, embedder VRAM, `[gpu-fallback]` forced-failure run.

### Wave 0 Gaps
- [ ] `tests/ml/t_reid_tracker.nim` (mock embeddings; covers TRACK-01, TRACK-04)
- [ ] `tests/ml/t_reid_fixture.nim` + `make_test_media.sh` two-speaker clip and a scorer (TRACK-01 real)
- [ ] `tests/test_reframe.py` E2E (TRACK-02, TRACK-05, TRACK-06); there is currently no reframe E2E
- [ ] `faces_harness.nim` `--arcface`, trackId and timing fields (TRACK-04)
- [ ] fixture sanity: second portrait is detected by YuNet; both faces found on the composite
- [ ] explicit `git add -f` list for any new non-allow-listed test file

## Security Domain

`security_enforcement` is not set to false in config, so it applies. No new network endpoint, no new input parsing beyond a CLI path.

| ASVS Category | Applies | Control |
|---------------|---------|---------|
| V5 Input validation | yes | `--arcface` value is `auto` or an existing file (`resolveArcfaceModel`); `HONEYCLIP_MODELS_URL` is validated by `isAllowedBaseUrl` (https, or http to loopback only, `modelcache.nim:63-70`) |
| V6 Cryptography / integrity | yes | SHA-256 + size pin of the 261 MB model; download to `.part`, verified before atomic move; env override intentionally trusted (documented) |
| V12 Files | yes | temp `.part` names are per process and random; file names only from `ModelSpec` consts |
| V2/V3/V4 | no | no auth or session |

| Threat | STRIDE | Mitigation |
|--------|--------|------------|
| Malicious or truncated model download | Tampering | pinned commit URL + SHA-256, discard on mismatch (tested) |
| Unrequested 261 MB fetch | Denial of service / privacy | download only on `--arcface auto`; test that no flag means no network |
| Face embeddings as biometric data | Information disclosure | embeddings stay in memory, are never written to the cache or logs (only `trackId`), IDs are file-local |
| Malformed ONNX at a user path | Tampering | session load failure becomes a fallback notice, never a crash |

## Assumptions Log

| # | Claim | Section | Risk if wrong |
|---|-------|---------|---------------|
| A1 | Cosine 0.5 with a 0.05 margin is a workable starting threshold for r100 on unaligned 480p crops | Tracker design | Re-ID misses or false merges; mitigated by fixture calibration |
| A2 | ResNet100 forward is on the order of 100 ms+ on this CPU and a few ms on the 3090 Ti | Cost budget | Budget/gating parameters mis-set; measure first |
| A3 | The embedder adds hundreds of MB of VRAM beyond YuNet | GPU fallback | Only affects documentation; measure |
| A4 | Embedding from the 480p scaled slot is good enough for faces >= 40 px tall | Tracker design | If not, a higher `targetHeight` or source-res crops needed (costly) |
| A6 | A second SHA-pinned public-domain portrait (different person) is available and YuNet detects it on the composite | Fixture | Fixture cannot be built; fallback is a Wikimedia/NASA portrait with recorded licence |
| A7 | A single process can hold two ORT envs, or the shared env works for the embedder | Standard stack | If two envs conflict, switch to `sharedOrtEnv()` (recommended anyway) |
| A8 | Rotation metadata / non-square SAR sources are out of scope for TRACK-05 | TRACK-05 | Crops off on rotated phone footage; note in README |

## Open Questions (RESOLVED)

All questions were answered by the user on 2026-12-16; see 29-CONTEXT.md.

1. **RESOLVED (D-02): Should reframe default to following track IDs, or only when `--arcface` is given?** Today reframe picks the largest face per sampled frame (no tracker). Following a track needs the IoU tracker anyway. Recommendation: run the IoU tracker and follow-track selection **only when `--arcface` is present** (no change in default behaviour, smaller blast radius), and keep default largest-face otherwise; the IoU-only baseline for the comparison comes from the same code with the embed fn off (test/harness-level, not a CLI mode). If wanted later, make IoU following the default in a separate phase.
2. **RESOLVED (D-03): `--gpu cuda` explicit and the embedder fails.** D-04 makes the detector fatal. Recommendation: the embedder never fails the run; it falls back to CPU with the `[gpu-fallback]` marker and a notice even for explicit `--gpu cuda`, because ArcFace is optional and TRACK-03 says "falls back to CPU". Fatal-only-for-detector keeps D-04 intact.
3. **RESOLVED (D-05): What counts toward the 30% budget.** Recommendation: steady-state `faces()` wall time ratio, median of 3, one-time model hash/load reported separately, measured on CPU and CUDA, on the two-speaker fixture plus `face720_10s.mp4`.
4. **RESOLVED (D-06): "Tracks found" definition.** Recommendation: count tracks that reached `minHits` (confirmed), and print the raw created count in a `-v`/info line. Re-identification = a lost track revived by appearance (including across a cut).
5. **RESOLVED (D-10): Two-speaker fixture source.** No such clip exists. Recommendation: synthesize from two SHA-pinned public-domain portraits (existing astronaut.png plus a second NASA portrait) with ffmpeg overlays inside `make_test_media.sh`, generated into gitignored `build/test-media/`, deterministic ground truth, plus a mock-embedding unit test that runs in CI without media. Needs the user to confirm the second image's licence/source, or supply a real two-person clip.
6. **RESOLVED (D-07): Default lifetime of the lost-track gallery.** Recommendation: keep embedding-bearing lost tracks for the whole run, capped at 16 identities (LRU), because the goal is re-ID across cuts; IoU-only tracks still age out in a few seconds of media time.
7. **RESOLVED (D-08): Face-cache format.** Recommendation: bump `FACE_CACHE_VERSION` to 2 adding `trackId:int16` and `reid:bool`; include tracking mode and model SHA prefix in the cache key only when tracking is on. Alternative (bypass cache when `--arcface`) is simpler but makes repeated runs slow.
8. **RESOLVED (D-09): Should ArcFace use landmark alignment now?** Recommendation: no; margin-expanded square bilinear crop first, add YuNet landmark decoding only if the fixture fails the threshold calibration.

## Sources

### Primary (HIGH confidence, source read in this session)
- `src/cmds/reframe.nim` (full), `src/analyze/faces.nim` (full), `src/tracking/{tracker,types,embeddings,assignment}.nim`, `src/ml/{modelcache,backend,detector,yunet,gpu_runtime}.nim`, `src/facecache.nim`, `src/reframe/compositor.nim`, `src/cmds/engagement.nim:300-325`
- `tests/ml/t_embedder.nim`, `tests/run_nim_test.sh`, `tests/fixtures/{mock_embeddings,synthetic_faces}.nim`, `tests/ml/make_test_media.sh`, `tests/ml/faces_harness.nim`, `tests/unit.nim:3607-3730`
- `.planning/REQUIREMENTS.md`, `.planning/ROADMAP.md` (Phase 29), `.planning/research/{ARCHITECTURE,FEATURES,PITFALLS}.md` (WI-1; pitfalls 7, 10, 11, 12), `.planning/phases/28-batch-gpu-control/28-05-SUMMARY.md`, `28-CONTEXT.md`, `CLAUDE.md`, `.gitignore`
- Machine probes: nvidia-smi query, model cache listing, `build/test-media`, `build/lib/ort`, tool versions

### Secondary / Tertiary
- ArcFace behaviour (similarity ranges, aligned-crop training, compute cost) is from the milestone research notes and training knowledge, not verified this session: LOW confidence, flagged [ASSUMED] above.

## Metadata

**Confidence breakdown:**
- Existing code inventory and TRACK-05 verdict: HIGH (read, with line numbers; not executed)
- Tracker/gating design: MEDIUM (sound, unmeasured)
- Cost, threshold, VRAM numbers: LOW (must be measured in the phase)
- Windows test mechanics: HIGH (from repo scripts and Phase 28 summary)

**Research date:** 2026-12-15
**Valid until:** stable (internal codebase); re-check line numbers if Phase 27/28 follow-ups touch `faces.nim` or `reframe.nim` first.
