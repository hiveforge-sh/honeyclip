---
phase: 29-arcface-re-id-wiring
plan: 05
subsystem: tracking
tags: [faces, re-id, face-cache, framequeue, cut-score, harness]
requires: [29-03, 29-04]
provides:
  - faces() runs the two-stage tracker on the pooled BGR slot (track = tmIou / tmArcface)
  - face cache v2 (trackId, reid), tracking-aware cache key
  - lastTrackingStats() / TrackingReport
  - native hard-cut score (running max per sample) and DefaultCutScore
  - faces_harness --track / --arcface
affects: [29-06, 29-07, 29-08]
key-files:
  modified:
    - src/analyze/faces.nim
    - src/ml/framequeue.nim
    - src/facecache.nim
    - src/tracking/tracker.nim
    - tests/ml/t_facecache.nim
    - tests/ml/t_framequeue.nim
    - tests/ml/faces_harness.nim
key-decisions:
  - "Cut score is computed natively (64x36 luma MAFD, scdet formula), not read from lavfi.scd.score, because the shipped FFmpeg has no scdet or fps filter"
  - "DefaultCutScore = 10.5 (scale 0..100)"
  - "Tracker counts cutSamples for every flagged cut, also IoU-only"
metrics:
  tasks: 3
  commits: 3
---

# Phase 29 Plan 05: faces() tracking wiring Summary

faces() now assigns track IDs (IoU or ArcFace re-ID) on the pooled BGR slot before it is released, persists them in face cache v2, and reports counts through `lastTrackingStats()`; on face2speakers_28s ArcFace re-ID gives 0 identity switches against 6 for IoU-only.

## Commits

- 988b5e1b feat(29-05): face cache v2 with track ids, tracking params and cache key
- ce30e265 feat(29-05): run the re-ID tracker inside faces() with a native cut score
- c5079737 feat(29-05): faces_harness --track/--arcface with trackId JSON and timing split

## What was built

- facecache.nim: `FACE_CACHE_VERSION = 2`, `trackId` (int16, -1 none) and `reid` per face; a v1 file is a safe miss (test writes a hand-made v1 file).
- faces.nim: `TrackMode`, `FaceDetection.trackId/reid`, params `track/arcfacePath/arcfaceId/cutScoreThreshold`, exported `toCacheArgs` (tmOff string is byte-identical to pre-phase, pinned in a test; tracking appends mode, model id, `reidConfigTag`, cut threshold), `TrackingReport`, `lastTrackingStats()`, `foldCutScore`, `DefaultCutScore`.
- faces() loop: detect, filter, consensus, `tracker.update(...)` on the slot, then `release(q, idx)` in a `finally` (once per slot; the fatal-detect path releases before `break`). The embedder opens only on a cache miss with tmArcface, on the detector's ONNX backend, CPU fallback per 29-04. A cache hit builds the report from cached track ids via `countTracks`.
- framequeue: slot `cutScore`, `setSlotMeta(..., cutScore = 0.0)`, `slotCutScore`.
- Harness: `--track off|iou|arcface`, `--arcface PATH|auto`, per-face trackId/reid, `tracking` object, `model_open_ms`, `face_stage_ms`.

## Measured cut-score scale (acceptance record)

The plan assumed `lavfi.scd.score`. The linked FFmpeg (`honeyclip.nimble` filter allow-list) has neither `scdet` nor `fps`, so every `lavfi.scd.score` read as 0 (temporary log showed scene=0.0 on every sample; the pre-existing adaptive sampler therefore never saw a scene change either). The cut score is instead computed natively in the decode thread for every decoded frame: a 64x36 luma point-sample, MAFD as 0..100 percent, `score = min(mafd, |mafd - prev mafd|)` (the scdet formula), folded to a running max per sample.

On face2speakers_28s.mp4 (cuts 6.4 / 20.4 / 24.4 s), running-max score per sample:
- cut samples (t = 7.0, 21.0, 25.0 s): 15.32, 19.79, 20.25
- largest non-cut: 7.41 (16 s, face reappearing), then 6.44 (12 s, occlusion box), 0.65 (15 s); all others <= 0.12
- single-face face720_10s: max 0.76
- no overlap. DefaultCutScore = 10.5 (rounded geometric midpoint of 7.41 and 15.32), scale 0..100.
- `cutSamples == 3` exactly, in tmIou and tmArcface runs (asserted in t_facecache).

## Acceptance results

- t_facecache: `RUN_NIM_TEST: rc=0 ok=15 failed=0`, no SKIP (11 cache/key/fold/native-score tests plus 3 integration tests on build/test-media: single face found == 1 with identical trackId, embedCalls 0, cache hit fromCache and found == 1; cutSamples == 3; tmOff trackId all -1 and mode tmOff).
- t_framequeue rc=0 ok=7; t_reid_tracker rc=0 ok=20; tests/unit 447 OK, 0 FAILED.
- `nimble make` produced a fresh honeyclip.exe; `honeyclip engage <face720_10s copy> --no-transcript --gpu cpu` succeeded (tmOff path).

Harness runs (CPU YuNet, `--gpu cpu`, offline models, ground-truth scoring via throwaway python):

| Run | found | reids | embedCalls | cutSamples | switches | face_stage_ms | model_open_ms |
|---|---|---|---|---|---|---|---|
| face720_10s --track iou | 1 (one trackId) | 0 | 0 | 0 | - | 1142 | 0 |
| face720_10s --arcface | 1 | 0 | 1 | 0 | - | 1191 | 631 |
| face2speakers_28s --track iou | 8 | 0 | 0 | 3 | 6 | 2026 | 0 |
| face2speakers_28s --arcface | 2 | 6 | 8 (5 cut) | 3 | 0 (A=0, B=1) | 2617 | 624 |
| face2speakers_28s --arcface, CUDA | 2 | 6 | 8 | 3 | 0 | 2382 | 852 |

Peak memory 576 MiB (CPU arcface), 1087 MiB (CUDA arcface). Face-stage overhead of ArcFace on this fixture is about +29% (2026 -> 2617 ms CPU); 29-07/29-08 own the formal budget check.

## Deviations from Plan

**1. [Rule 3 - Blocking] Native cut score instead of lavfi.scd.score**
- Found during: Task 2 step a1. The shipped FFmpeg has no `scdet`/`fps` filters, so the planned signal does not exist and `cutSamples == 3` was unreachable.
- Fix: native scdet-formula score in faces.nim (`sampleThumb`, `cutFrameScore`, unit-tested), same 0..100 scale, same running-max plumbing. Alternative (add scdet/fps to the FFmpeg filter list and rebuild FFmpeg, 1-2 h) was not taken: it changes the shipped build and would not help users with an existing build.
- Files: src/analyze/faces.nim, tests/ml/t_facecache.nim.

**2. [Rule 1 - Bug] Tracker counted cutSamples only when embedding was on**
- IoU-only tracking ignored `isCut` entirely, so `cutSamples` was 0 with `--track iou` while the plan requires 3. `cutSamples` now counts every flagged cut; matching behavior is unchanged (IoU-only still ignores the cut). src/tracking/tracker.nim.

**3. TDD ordering:** Task 1 tests and implementation were committed together rather than a separate RED commit.

## Known Stubs / Deferred

- Pre-existing: the adaptive sampler's `sceneScore` is always 0 in this FFmpeg build (no scdet), so it never spikes to maxFps. Out of scope; not changed.
- reframe.nim builds `FaceAnalysisParams` literally, so `cutScoreThreshold` is 0.0 there; irrelevant while `track = tmOff`, 29-06 must set `DefaultCutScore` when it enables tracking.
- No notices are printed inside faces(); callers must print `lastTrackingStats().notices`.

## Self-Check: PASSED

Commits 988b5e1b, ce30e265, c5079737 present; all listed files exist; no nim.exe or honeyclip.exe running.
