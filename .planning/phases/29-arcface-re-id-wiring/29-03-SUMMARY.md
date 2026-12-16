---
phase: 29-arcface-re-id-wiring
plan: 03
subsystem: tracking
tags: [reid, tracker, arcface, tdd, mock-embeddings]
requires: [29-02]
provides:
  - "update/newReidTracker/ReidConfig/classifyDetections/countTracks/reidConfigTag in src/tracking/tracker.nim"
  - "appearanceAssign in src/tracking/assignment.nim"
  - "BgrView, EmbedFn, TrackStats, Track gallery fields in src/tracking/types.nim"
affects: [29-04, 29-05, 29-06, 29-07]
key-files:
  created: [tests/ml/t_reid_tracker.nim]
  modified: [src/tracking/types.nim, src/tracking/assignment.nim, src/tracking/tracker.nim]
requirements-completed: [TRACK-01, TRACK-04, TRACK-06]
completed: 2026-12-15
---

# Phase 29 Plan 03: Re-ID tracker core Summary

Two-stage tracker (unchanged IoU stage plus a separate cosine/margin/one-to-one appearance stage over live-unmatched and lost tracks) with embed gating, a 16-entry lost gallery and track/re-ID counters, proven with mock embeddings.

## Commits
- ea5fc917 test(29-03): failing re-ID tracker tests + types contract (RED: compile failure on missing tracker procs)
- 3d353701 feat(29-03): two-stage re-ID tracker with embed gating (GREEN)

## Results
- t_reid_tracker: `RUN_NIM_TEST: rc=0 ok=20 failed=0`
- tests/unit.nim: `rc=0 ok=447 failed=0`; `git diff tests/unit.nim` is empty (legacy "Tracker Integration" (15 tests) and "TrackingState" suites untouched and green).
- Scripted scenario (cut+swap, occlusion longer than maxAgeSamples, close-up, return):
  - ID switches, IoU-only (embed nil): **6**; with embeddings: **0**
  - reidCount 6, embedCalls 13 (whole 52-sample script), tracksCreated 2, tracksConfirmed 2 (IoU-only created 5 tracks)
- With embed nil, per-detection track ids are identical to the legacy `updateTracks` path on the same boxes, and embedCalls is 0.

## ReidConfig defaults
iouThreshold 0.5, ambigFloor 0.1, reidThreshold 0.5, reidMargin 0.05, updateIou 0.7, maxAgeSamples 10, minHits 3, galleryCap 16, exemplars 5, minEmbedHeight 40, maxEmbedsPerSample 4, minEmbedConfidence 0.5. `reidConfigTag(default)` = `r1:0.50:0.05:10:16`. 29-07 tunes reidThreshold/reidMargin on the real fixture.

## Cut-sample behaviour (explicit)
On cut samples (only when an embed function is set) the stage-1 IoU matches are held back, because spatial continuity is void after a cut. They can be overridden by the appearance stage. Detections that get no embedding (skipped small/low-confidence, capped, or empty result) fall back to their held IoU match, so a cut never loses tracking when embedding is unavailable. The stage-1 IoU computation itself (`computeCostMatrix` + `hungarianAssignment`) is unchanged and is the IoU-only baseline; with embed nil, `isCut` is ignored entirely. The same fallback also applies to ambiguous matches that were released but found no appearance partner.

## Deviations from Plan
1. **[Test fixture] mock embedding drift.** `mockEmbeddingSequence(seed, n, 0.01)[sampleNo]` scales noise by the frame index, so at sample 20+ the vector no longer resembles the base (cosine around 0.2 or less). The scenario test therefore uses `mockEmbeddingSequence(seed, 8, 0.005)[sampleNo mod 8]`. Fixture file untouched.
2. **[Test interpretation] ambiguous case.** "Two dets both overlapping one live track" cannot yield two matched ambiguous dets with a single track. The test uses two overlapping live tracks (IoU 0.33 each other) re-observed at the same boxes, giving ambiguousEmbeds == 2.
3. Margin tests build exactly orthogonalized vectors (Gram-Schmidt in the test) so cosines are exactly 0.62/0.60 and 0.70/0.40 rather than approximate.
4. Contested-match release (algorithm step 5) also falls back to its IoU match if stage 2 finds no partner (small addition so a failed re-ID attempt never makes things worse than baseline).
5. `state.maxAge`/`state.minHits` (set from cfg at construction) drive retirement/confirmation, so legacy tests that adjust them still work.

## Known Stubs
None. `src/cmds/reframe.nim` is not yet wired to `update` (plans 29-05/29-06). The legacy per-detection embedding of `frame.data[0]` in `updateTracks` was removed, as the plan directed.

## Threat Flags
None. Embeddings stay in tracker memory; TrackResult/TrackStats carry ids and counts only (T-29-06). Per-sample cap and galleryCap 16 bound cost and memory (T-29-05).

## Self-Check: PASSED
Both commits exist; t_reid_tracker.nim, tracker.nim, assignment.nim, types.nim present; no nim.exe or honeyclip.exe running.
