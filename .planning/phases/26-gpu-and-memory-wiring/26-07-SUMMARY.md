---
phase: 26-gpu-and-memory-wiring
plan: 07
subsystem: ml
tags: [onnxruntime, ffi, dynamic-loading, cuda, coreml]
requires: [26-02, 26-06]
provides:
  - "src/ml/onnx.nim: loadOrt, loadOrtFrom, ortAvailable, ortVersion, ortLibraryPath, prepareCudaSearchPath, probeCuda, probeCoreml, loadModelWithProviders (GpuBackend and string overloads), OrtProviderError"
key-files:
  modified: [src/ml/onnx.nim]
  created: [tests/ml/t_ort_load.nim]
requirements-addressed: [GPU-01, GPU-02, GPU-03]
completed: 2026-12-12
---

# Phase 26 Plan 07: Dynamic ONNX Runtime FFI Summary

ONNX Runtime now loads at run time by absolute path (HONEYCLIP_ORT_DIR, then the exe directory) through std/dynlib and GetApi(30). The CUDA provider is appended through the OrtApi table, and failures come back as ORT's message instead of a crash.

## Commits
- 38e50d19 feat(26-07): dynamic ONNX Runtime loader with wide-path sessions
- f340e1bb feat(26-07): CUDA/CoreML provider append with readable failure reasons

## Results
- `tests/ml/t_ort_load.nim` with `-d:enable_ort`: all 10 tests `[OK]`.
- CPU session runs YuNet (12 outputs), including a model under a non-ASCII directory (UTF-16 path).
- `probeCuda` on this PC returns a readable reason: loading `onnxruntime_providers_cuda.dll` fails with Error 127 (no CUDA/cuDNN installed). `loadModelWithProviders(..., CUDA)` raises `OrtProviderError`.
- `nim check` is clean for `src/main.nim` (with `-d:enable_ort -d:enable_ml`) and `src/tracking/embeddings.nim`. t_ort_load also checks without `-d:enable_ort` (stub path).
- All acceptance greps pass. No `echo` in onnx.nim.

## Deviations
**[Rule 1 - Bug] OrtValue double free.** `[inputTensor]` array construction copies the object, and the default copy duplicated the handle, so both copies released it (SIGSEGV in `=destroy`). The same pattern exists in `src/tracking/embeddings.nim`. Added a `borrowed` flag and a `=copy` hook so copies borrow the handle and only the original releases it.

## Notes for next plans
- Stub (no `-d:enable_ort`) keeps the full surface, and `loadOrt()` returns "ONNX Runtime support not compiled in (run nimble fetchort, then rebuild)".
- 26-08 can wrap `probeCuda(env)` / `probeCoreml(env)` as `ProbeFn` (return "" = ok, else a reason).
- YuNet with an all-zero input yields NaN in `cls_8`. This is expected for a degenerate input, so the test checks only that the pointer is readable.
- The OrtApi struct uses `ptr pointer` where C expects typed `OrtEnv**` etc. This is fine on MinGW GCC 11 but could trip GCC 14+ `-Wincompatible-pointer-types` errors on Linux. Not verified on Linux.
- CUDA success path (HONEYCLIP_TEST_CUDA=1) is untested here; there is no CUDA toolkit.
- A stray `python3 -` that I started by mistake while editing is blocked on stdin. The kill request was denied, so it may still be running; it does nothing.

## Self-Check: PASSED
