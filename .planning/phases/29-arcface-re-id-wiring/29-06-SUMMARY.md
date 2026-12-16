---
phase: 29-arcface-re-id-wiring
plan: 06
subsystem: reframe
tags: [reframe, arcface, follow, e2e, readme]
requires: [29-05]
provides:
  - reframe --arcface auto|PATH end to end (resolution, notices, follow-by-track-id, Tracks report, [gpu-fallback] marker)
  - src/reframe/follow.nim (FollowState, chooseFace, applyTracking)
affects: [29-07, 29-08]
key-files:
  created:
    - src/reframe/follow.nim
    - tests/ml/t_reframe_follow.nim
  modified:
    - src/cmds/reframe.nim
    - tests/test_reframe.py
    - README.md
key-decisions:
  - "applyTracking() in follow.nim sets cutScoreThreshold = DefaultCutScore whenever tracking is on; unit-tested so reframe can never again build tracking params with a 0.0 cut score"
  - "Follow-by-track-id applies whenever --arcface is given, whatever --strategy says"
metrics:
  tasks: 3
  commits: 3
---

# Phase 29 Plan 06: reframe --arcface wiring Summary

`reframe --arcface auto|PATH` now tracks with ArcFace re-ID, follows one speaker by track id with a 0.5 s hold, falls back to IoU-only with one notice and exit 0, and always reports `Tracks: N found, M re-identifications (...)`.

## Commits

- d013e4d8 feat(29-06): follow-the-track face selection with 0.5 s hold
- dce29f42 feat(29-06): wire reframe --arcface (resolution, follow, Tracks report)
- fe5241c0 test(29-06): reframe --arcface fallback and Tracks report E2E; document it

## Results

- `t_reframe_follow.nim`: rc=0, 9 tests (8 selection tests, 1 applyTracking/cut-score guard).
- `python tests/test_reframe.py -v`: 11 tests OK, none skipped (3 scale, 6 fallback, 2 report incl. the real-model cache run).
- Smoke, face720_10s.mp4 `--gpu cpu --arcface <cached model>`: `Tracks: 1 found, 0 re-identifications (ArcFace on cpu)`.
- face2speakers_28s.mp4 `--gpu cpu --strategy largest-face`:
  - with the real model: `Tracks: 2 found, 6 re-identifications (ArcFace on cpu)`; second run `Tracks: 2 found, 6 re-identifications (ArcFace, from cache)`
  - missing model path: `Tracks: 8 found, 0 re-identifications (IoU only)` plus one `Warning! ArcFace: ArcFace model not found: ...; tracking with IoU only`
  - matches the 29-05 harness (2 tracks / 6 re-IDs vs 8 tracks IoU-only).

## Deviations from Plan

- The "-q" part of test_bad_model_file_iou_only is skipped: reframe has no -q option. The CPU-failure notice is written directly to stderr (not via log.warning), so it would survive quiet mode.
- A tiny `applyTracking` helper (follow.nim) was added so the cut-score requirement from 29-05 is unit-testable without importing the whole command.
- "ignored with --no-faces" is printed via `info` only (stderr); no extra conwrite.

None of these needed a rule 1-4 fix; no pass bar was weakened.

## Known Stubs

None.

## Self-Check: PASSED

Files exist (follow.nim, t_reframe_follow.nim, reframe.nim, test_reframe.py, README.md); commits d013e4d8, dce29f42, fe5241c0 present; no nim.exe or honeyclip.exe left running.
