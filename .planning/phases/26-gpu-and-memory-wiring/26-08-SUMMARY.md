---
phase: 26-gpu-and-memory-wiring
plan: 08
subsystem: ml
tags: [yunet, detector, fallback, cuda-parity]
requires: [26-02, 26-04, 26-05, 26-06, 26-07]
provides: [YuNetDetector, FaceDetector facade, opt-in CUDA parity test]
key-files:
  created: [src/ml/yunet.nim, src/ml/detector.nim, tests/ml/t_yunet_cpu.nim, tests/ml/t_detector.nim, tests/ml/t_cuda_parity.nim]
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 08: YuNet detector and facade Summary

YuNet runs on ONNX Runtime through `loadModelWithProviders`, behind a `FaceDetector` facade that resolves the backend with real probes and falls back to libfacedetection or "none" with a notice for every downgrade.

## Commits
- eee6a548 feat(26-08): YuNet ONNX face detector
- 19745f68 feat(26-08): face detector facade with GPU/CPU/libfacedetection fallback
- test(26-08): opt-in CUDA vs CPU parity and timing test (see git log)

## Tests (all with -d:enable_ort -d:enable_ml)
- t_yunet_cpu: 4/4 OK (face found, gray frame empty, padded 853x480 canvas, deterministic and buffer reused)
- t_detector: 11/11 OK, including auto vs cpu identical results (SC-2) and the lying-CUDA-probe fallback
- t_cuda_parity: prints SKIP without HONEYCLIP_TEST_CUDA; with =1 on this PC it fails with "CUDA requested for the parity test but unavailable: ... Error 127" as intended

## Deviations
None of substance. Added test-only `inputBufferAddr` to yunet.nim. detector.nim re-exports GpuChoice, BackendUnavailable, BackendDecision, Probes, ProbeFn so callers need one import.

## Notes for next plans
- faces.nim swap is 26-10: call `openFaceDetector(req)`, log `logLines`, use `detectorId` in the cache key, `detect(d, ptr, w, h, stride)`.
- `sharedOrtEnv()` must be first called on the main thread; `FaceDetector` holds an ORT session so move it, do not copy.
- Notice text for session failure uses the backend name uppercased ("CUDA session failed (...); using CPU").
- Tolerance and CUDA numbers still unverified: needs a CUDA machine at the 26-15/16 checkpoint.

## Self-Check: PASSED
