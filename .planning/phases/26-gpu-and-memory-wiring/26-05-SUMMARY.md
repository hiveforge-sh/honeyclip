---
phase: 26-gpu-and-memory-wiring
plan: 05
subsystem: ml
tags: [yunet, decode, nms, parity, tdd]
requires: [26-01]
provides: [src/ml/yunet_decode.nim, src/ml/parity.nim]
key-files:
  created: [src/ml/yunet_decode.nim, src/ml/parity.nim, tests/ml/t_yunet_decode.nim, tests/ml/t_parity.nim]
requirements: [GPU-01, GPU-03]
---

# Phase 26 Plan 05: YuNet decode and parity tolerance Summary

Pure (no ORT) YuNet preprocessing, 12-output decode with cv::dnn-style greedy NMS, and the CUDA-vs-CPU parity tolerance.

## Commits
- e025a542 test: failing YuNet decode tests
- (feat) YuNet preprocess, decode and NMS
- (test) failing parity tests
- (feat) backend parity tolerance

## Results
t_yunet_decode: 10/10 OK. t_parity: 8/8 OK. Acceptance greps pass (no onnx import, detector id and "kps_32" present, `maxEdgePx: 2`).

## Notes for later plans
- Rounding: x/y = floor(clipped edge + 1e-3), width/height = round(clipped size). Boxes < 2 px after clipping are dropped.
- preprocessBgr zero-fills the whole buffer each call (so padding stays zero when reused); no realloc when size is unchanged.
- bbox w/h exponent is clamped to [-10,10]; NaN scores are rejected (T-26-15).
- facesMatch checks edges, then score, then IoU. At 2 px edge error, IoU needs boxes of roughly >=100 px to stay above 0.95; tolerance is tunable in plan 26-15.
- Test running: do not set MSYS_NO_PATHCONV with the nim command (breaks the gcc path).

## Deviations
None. Test fixture boxes in t_parity were enlarged (200x240) so the "2 px edge ok" case is consistent with minIou 0.95.

## Self-Check: PASSED
