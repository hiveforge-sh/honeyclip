---
phase: 26-gpu-and-memory-wiring
plan: 10
subsystem: faces
tags: [faces, detector-wiring, cache-key, harness]
requires: [26-08, 26-09]
provides:
  - "faces() detects via FaceDetector facade; backend line logged once per run"
  - "FaceAnalysisParams.gpu, defaultFaceParams(), detectFaces(det, ...) overload"
  - "Face cache key carries the detector id (not the backend)"
  - "analyzeEngagement(..., gpu: GpuChoice = gcAuto)"
  - "detector.lastDetectorId()"
  - "tests/ml/faces_harness.nim CLI"
key-files:
  modified: [src/analyze/faces.nim, src/analyze/engagement.nim, src/ml/detector.nim]
  created: [tests/ml/faces_harness.nim]
requirements-completed: []
completed: 2026-12-12
---

# Phase 26 Plan 10: Face pipeline on the detector facade Summary

faces() now opens the FaceDetector before the cache lookup, logs its backend lines with `info`, exits non-zero on an unavailable explicit `--gpu`, and keys the cache on the detector id (`yunet-2026may-s0.6-n0.3` / `libfd-v3` / `none`).

## Commits
- dd2827bf feat(26-10): facade in faces(), detector id in cache key, --gpu through analyzeEngagement
- c87c7259 fix(26-10): faces filter graph uses the stream time_base (deviation, below)
- d9ec766c test(26-10): faces_harness CLI

## Harness runs (face720_10s.mp4, HONEYCLIP_ORT_DIR=build/lib/ort, fixture model)
- a) `--gpu cpu`: `[gpu] backend: cpu (requested)`; `harness: frames=10 faces=10 backend=cpu detector=yunet-2026may-s0.6-n0.3 elapsed_ms=788 peak=184.9 MiB`
- b) `--gpu auto`: `[gpu] backend: cpu (CUDA unavailable: ...providers_cuda.dll ... Error 127)`; frames=10 faces=10, elapsed 957 ms. `--frames-only` output byte-identical to (a): PARITY_OK.
- c) `--gpu cuda`: exit 1, `--gpu cuda requested but CUDA is unavailable: ...`
- d) `--gpu coreml`: exit 1, `...CoreML is only available on macOS (Apple Silicon)`
- e) empty HONEYCLIP_ORT_DIR, auto: `using libfacedetection`, `detector=libfd-v3`, frames=10 faces=10; with `--gpu cuda`: exit 1.

## Tests
`nimble test` (full suite incl. tests/ml): exited 0, no [FAILED] in the tail.

## Deviations
**[Rule 1 - Bug] faces filter graph got the analysis frame rate as buffer time_base.** After 26-09's analysisRate change, `processor.tb = tb` (30/1) fed `buffer` source `time_base=30/1` while frame pts are in the stream tick length. Timestamps were thousands of seconds (frameIndex 460800) and the sampler kept every frame (300 frames instead of ~10 for a 10 s clip; libfacedetection run took 26 s). Fix: VideoProcessor.tb = `videoStream.time_base`; `tb` argument still only converts timestamp to frameIndex. Commit c87c7259. Other engage consumers of face frames now see sane timestamps/indices (frameIndex in analysisRate units).

## Notes for next plans
- Harness flags: `--gpu`, `--out`, `--max-queue`, `--keep-cache`, `--frames-only` (prints only the frames JSON, for `cmp`). Needs `getopt` value form `--gpu cpu` (space) which works. Build: NIMTEST flags + `-d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper -d:enable_ml -d:enable_ort -o:build/faces_harness.exe` (about 2 min). Output exe under build/ is gitignored.
- Harness copies the clip to a temp dir, so no `.honeyclip` cache lands in build/test-media.
- On this PC CUDA load fails with Error 127 (providers_cuda.dll procedure not found, likely missing cuDNN/CUDA runtime), auto falls back to CPU as expected.
- reframe.nim still builds FaceAnalysisParams literally (gpu zero value = gcAuto); 26-11 wires the flag.
- Log output on Windows is preceded by long padding whitespace (bar clear line); grep with `-a`.
