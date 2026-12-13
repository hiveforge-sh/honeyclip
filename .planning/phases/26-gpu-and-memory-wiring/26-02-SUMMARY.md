---
phase: 26-gpu-and-memory-wiring
plan: 02
subsystem: ml-backend
tags: [gpu, backend-selection, tdd]
requires: [26-01]
provides: [GpuChoice, parseGpuChoice, Probes, resolveBackend, decisionLogLine, nvidiaDriverPresent]
affects: [26-07, 26-08, 26-10, 26-11]
key-files:
  created:
    - src/ml/backend.nim
    - tests/ml/t_backend.nim
  modified:
    - src/ml/gpu_runtime.nim
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 02: Backend resolution Summary

Pure `src/ml/backend.nim` implementing `--gpu auto|cuda|coreml|cpu` with injectable probes, explicit-request errors (`BackendUnavailable`), and CPU / no-ONNX fallback; plus a Windows `nvidiaDriverPresent()` probe in `gpu_runtime.nim`.

## Commits
- 657c8095: RED, 15 failing tests (module missing)
- feat commit: GREEN, backend.nim + gpu_runtime.nim

## Verification
- tests/ml/t_backend.nim: 15/15 OK on Windows.
- backend.nim has no echo/quit/error/info; GpuBackend imported, not redefined; `detectGpu` on Windows unchanged (still `deviceName: "CPU"`).

## Deviations from Plan
None. Commit trailer uses "Claude Sonnet 5.5" per the session attribution reminder (plan text said Opus 5.5).

## Notes for next plans
- Explicit cuda/coreml with ONNX Runtime not loadable raises with "...unavailable: ONNX Runtime could not be loaded: <reason>".
- `BackendDecision.reason` holds the device name (CUDA), "Apple Neural Engine/GPU" (CoreML), "requested", or the fallback reason ("CUDA unavailable: <r>"); `decisionLogLine` formats it. For ORT-missing the reason is the raw probe reason.
- `nil` probes are treated as usable.
- Non-Windows/Linux branches (coreml, Intel Mac) are compiled but not exercised by the tests here.

## Self-Check: PASSED
