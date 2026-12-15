---
phase: 28-batch-gpu-control
plan: 02
subsystem: batch
tags: [gpu, cuda, nim, batch, vram]
requires: [28-01]
provides:
  - src/batch/gpugate.nim (resolution, VRAM cap, atomic slot gate, failure classifier, all GPU strings)
  - GpuFailureMarker / GpuFallbackMarker / gpuFailureMessage / platformCheck in src/ml/backend.nim
  - tests/batch_e2e/test_gpu.py scaffold (green in 28-03 / 28-04)
affects: [28-03, 28-04]
key-files:
  created: [src/batch/gpugate.nim, tests/batch/t_gpugate.nim, tests/batch_e2e/test_gpu.py]
  modified: [src/ml/backend.nim]
requirements-completed: [GPU-04, GPU-05, GPU-06]
completed: 2026-12-15
---

# Phase 28 Plan 02: Batch GPU gate logic Summary

Pure, ORT-free `gpugate.nim` covering backend precedence (flag > HONEYCLIP_GPU > template > auto), the VRAM-derived CUDA slot cap with an atomic gate, GPU-failure classification and every user-visible GPU string, plus the E2E scaffold.

## Commits
- e54211de test: markers, platformCheck, failing t_gpugate (RED)
- 5776d33a feat: gpugate.nim (GREEN)
- b975c3f7 test: tests/batch_e2e/test_gpu.py scaffold

## Results
- `tests/ml/t_backend.nim`: `RUN_NIM_TEST: rc=0 ok=16 failed=0` (resolveBackend messages unchanged)
- `tests/batch/t_gpugate.nim`: `RUN_NIM_TEST: rc=0 ok=45 failed=0` (10 suites, includes 16-thread gate test)
- `python -m py_compile tests/batch_e2e/test_gpu.py` OK, 13 tests (expected red until 28-03/28-04)

## Deviations from Plan
None. No test needed changing. The 16-thread test uses a global Atomic peak with a CAS loop as specified.

## Known Stubs
None.

## Self-Check: PASSED
