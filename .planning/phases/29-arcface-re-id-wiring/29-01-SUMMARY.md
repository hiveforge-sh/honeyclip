---
phase: 29-arcface-re-id-wiring
plan: 01
subsystem: reframe
tags: [reframe, face-detection, scale-fix, TRACK-05]
requires: []
provides: [DetectHeight, detectionToSource, cropOriginFor, tests/test_reframe.py]
affects: [src/cmds/reframe.nim, src/reframe/crop.nim]
key-files:
  created: [tests/test_reframe.py]
  modified: [src/reframe/crop.nim, src/cmds/reframe.nim, tests/unit.nim, tests/ml/make_test_media.sh]
requirements-completed: [TRACK-05]
completed: 2026-12-15
---

# Phase 29 Plan 01: Reframe detection-to-source scale fix Summary

Reframe now converts 480-high detection boxes to source pixels via `detectionToSource` and `cropOriginFor`, so crops land on the speaker on 720p, 1080p and 4K sources.

## Commits
- a92b8ee4 feat(29-01): add detectionToSource and cropOriginFor (RED confirmed by compile failure, then GREEN)
- 79f99a1e fix(29-01): reframe wiring, right-aligned clips, ReframeScaleTests

## Results
- `tests/unit.nim`: rc=0 ok=447 failed=0 (435 + 12 new checks; 12 `reframe-scale-` tests)
- `python tests/test_reframe.py -v`: 3 tests, OK, none skipped
- `src/analyze/faces.nim` unchanged; reframe.nim has no `targetHeight: 480`

## Measurements
- ASTRO_FX = 0.439, ASTRO_FY = 0.228 (median box centre 397.25, 109.5 in detection frame on face720_10s, cpu/libfd detector)
- Filter lines (portrait crop): 720p `crop=404:720 x=392`; 1080p right `crop=606:1080 x=1011` (face centre ~1314); 4K right `crop=1214:2160 x=2021` (face centre ~2629)

## Deviations
- [Rule 1] Test helper `round_even` and expected width follow reframe.nim (`roundEven(int(h*9/16))`, floor to even) rather than rounding to nearest; the first draft mismatched by 2 px. No product change.
- E2E subprocess output decoded as UTF-8 with replacement (progress bar chars broke the cp1252 default).
- The "fails on old code" claim is documented in a comment but the old binary was not re-run.

## Self-Check: PASSED
