---
phase: 29-arcface-re-id-wiring
plan: 07
subsystem: tracking
tags: [arcface, reid, fixture, calibration, TRACK-01]
requires: [29-06]
provides:
  - tests/ml/t_reid_fixture.nim (opt-in real-model ID-switch comparison and cosine probe)
  - reidThreshold 0.40 (data-backed), reidMargin 0.05 kept
affects: [29-08]
key-files:
  created:
    - tests/ml/t_reid_fixture.nim
  modified:
    - src/tracking/tracker.nim
    - tests/ml/t_reid_tracker.nim
key-decisions:
  - "reidThreshold 0.40 = midpoint (0.42, rounded to 0.05) of the YuNet-box cross-identity max (0.072) and same-identity min (0.772); margin 0.05 unchanged (no effect from 0.0 to 0.30)"
metrics:
  tasks: 2
  commits: 2
---

# Phase 29 Plan 07: Real-model fixture proof and threshold calibration Summary

Status: TRACK-01 real-fixture bar MET on CPU and CUDA. ArcFace gives 0 ID switches against 6 for IoU-only on face2speakers_28s.mp4, with zero false merges.

## Commits

- 817e2d15 test(29-07): opt-in real-model fixture test (ID switches, cosine distributions)
- 114e7a4d feat(29-07): set re-ID threshold 0.40 from measured fixture cosine distributions

## Acceptance results (D-10: arcface < iou and iou >= 2)

| Backend | IoU switches | ArcFace switches | ArcFace tracks | Re-IDs | False merges | rc |
|---------|-------------|------------------|----------------|--------|--------------|----|
| CPU  | 6 (8 tracks, fragments A4/B4) | 0 (2 tracks, fragments A1/B1) | 2 | 6 | 0 | 0 |
| CUDA | 6 | 0 | 2 | 6 | 0 | 0 |

Observations 43, unassigned 5 (guard windows). ArcFace run: embedCalls 8, cutSamples 3, skippedSmall 0, capSkipped 0, recovered false, disabled false (backend cpu / cuda respectively). The results are identical before and after the threshold change (0.50 and 0.40).

## Cosine distributions (real ArcFace, 3 frames per segment, 435 pairs)

| Source | Set | n | min | median | max |
|--------|-----|---|-----|--------|-----|
| YuNet box (what the tracker embeds) | same identity | 219 | 0.772 | 0.933 | 0.987 |
| YuNet box | cross identity | 216 | -0.075 | -0.028 | 0.072 |
| Whole 360x360 tile rect | same identity | 219 | 0.912 | 0.970 | 0.998 |
| Whole tile rect | cross identity | 216 | 0.424 | 0.501 | 0.574 |

The tile-rect set is looser (it includes shared background, so cross-identity similarity is inflated); it is printed for reference only. The YuNet-box set is what the tracker sees, and it separates cleanly (gap 0.072 to 0.772).

## Tuning table (CPU, margin 0.05 unless noted, via a temporary env override that was removed)

| Threshold | Margin | ArcFace switches | Re-IDs | False merges |
|-----------|--------|------------------|--------|--------------|
| 0.00, 0.10, 0.20, 0.25 | 0.05 | 0 | 6 | 0 |
| 0.30, 0.35, 0.40, 0.45, 0.50 | 0.05 | 0 | 6 | 0 |
| 0.55, 0.60, 0.65, 0.70, 0.75, 0.80 | 0.05 | 0 | 6 | 0 |
| 0.85 | 0.05 | 2 | 4 | 0 |
| 0.90 | 0.05 | 3 | 3 | 0 |
| 0.95, 0.99 | 0.05 | 6 | 0 | 0 |
| 0.40 | 0.00 / 0.10 / 0.20 / 0.30 | 0 | 6 | 0 |

The fixture has a wide plateau (0.0 to 0.80), so it constrains the threshold only from above (below 0.85). Chosen per the plan rule (midpoint of the measured gap, rounded to 0.05): reidThreshold 0.40, reidMargin 0.05. The tag becomes `r1:0.40:0.05:10:16`, so older tracking caches miss (intended).

## reframe on the fixture (CPU, largest-face)

- `--arcface <real model>`: `Tracks: 2 found, 6 re-identifications (ArcFace on cpu)`
- `--arcface <missing path>`: `Tracks: 8 found, 0 re-identifications (IoU only)` plus the one fallback Warning.

honeyclip.exe rebuilt with `nimble make` (20:40 local).

## Skip behaviour (checked)

With the clip renamed away, with HONEYCLIP_FFMPEG pointing at a missing file, and with the model env unset and HONEYCLIP_MODELS_DIR empty, the test prints `SKIP t_reid_fixture: <why> ...` and exits rc 0. It never resolves "auto", so it never downloads.

## Deviations from Plan

- t_reid_tracker.nim "config defaults and tag" asserted the old defaults (0.5 and tag r1:0.50:...); updated to 0.40 and r1:0.40:0.05:10:16. This is a config-default assertion, not a similarity input; all 20 tracker tests pass.
- The test additionally counts false merges (a track id attached to both identities) and checks it is 0 for ArcFace. This only tightens the bar.
- The test sets HONEYCLIP_ORT_DIR to build/lib/ort when unset (otherwise YuNet silently falls back to libfacedetection and the embedder cannot load).
- Because the 29-05 native cut score replaces scdet, the test sets cutScoreThreshold = DefaultCutScore for tracked runs (cutSamples == 3).
- Tuning used a temporary env override in defaultReidConfig, removed before the commit.

## Known Stubs

None.

## Self-Check: PASSED

tests/ml/t_reid_fixture.nim exists; commits present; t_reid_tracker rc=0 ok=20; t_reid_fixture rc=0 ok=2 on CPU and CUDA; no nim.exe or honeyclip.exe left running.
