---
phase: 28-batch-gpu-control
plan: 04
subsystem: batch
tags: [gpu, cuda, batch, retry, gate]
requires: [28-02, 28-03]
provides: [runtime CUDA slot gate, CPU overflow, single CPU retry, GPU summary line]
affects: [src/batch/runner.nim, src/batch/progress.nim, src/cmds/batch.nim, src/cmds/engagement.nim, src/analyze/faces.nim]
key-files:
  modified:
    - src/analyze/faces.nim
    - src/cmds/engagement.nim
    - src/batch/progress.nim
    - src/batch/runner.nim
    - src/cmds/batch.nim
    - tests/batch/t_progress.nim
    - tests/batch/t_runner.nim
    - tests/batch_e2e/test_gpu.py
decisions:
  - "GPU flags are locals captured by the nested finish proc, so every return path carries them"
  - "E2E template engage threshold lowered 40 -> 30 (fixture scored 39.97)"
metrics:
  tasks: 3
  completed: 2026-12-15
---

# Phase 28 Plan 04: Runtime GPU gate, CPU retry and summary

Batch now caps concurrent CUDA engage children with an atomic slot gate, sends overflow files to CPU with a log line, retries a GPU-failed engage once on CPU, counts in-process fallbacks separately, and prints a GPU summary line after the Done line.

## Commits

- 40275f7c feat(28-04): engage child emits gpu-failure and gpu-fallback markers
- d9dbfd63 feat(28-04): CUDA slot gate, CPU overflow, single CPU retry, GPU summary
- 34c35fdb test(28-04): lower engage threshold in GPU E2E template

## What changed

- faces.nim: exactly 2 insertions / 2 deletions (the two fatal message sites wrapped in `gpuFailureMessage`).
- engagement.nim: one `[gpu-fallback]` stderr line (direct write, survives `-q`) when face detection fell back for a non-CPU request.
- progress.nim: `progressNote` lock-protected single-line write.
- runner.nim: `GpuGate` in SharedCtx, slot held across the engage child only (released in `finally`), overflow/closed-gate to CPU, one CPU retry with sticky gate close on "is unavailable", flags as locals captured by `finish`, `addNotice` so brand and GPU notes coexist, BatchReport counters and `cudaSlots`, GPU plan line.
- cmds/batch.nim: `formatGpuSummary` echoed after the Done line when non-empty.

## Acceptance

- `t_progress`: RUN_NIM_TEST: rc=0 ok=7 failed=0
- `t_runner`: RUN_NIM_TEST: rc=0 ok=16 failed=0 (gpu gate integration test ran, not skipped)
- `t_gpugate`: RUN_NIM_TEST: rc=0 ok=45 failed=0
- `t_detector`: RUN_NIM_TEST: rc=0 ok=25 failed=0
- `python tests/test_batch.py -k test_gpu`: Ran 13 tests, OK, 0 skipped
- `python tests/test_batch.py` (full regression): Ran 75 tests, OK
- `tests/ml/cli_gpu_smoke.sh` with HONEYCLIP_ORT_DIR unset, no CUDA env: `failures: 0` (CUDA-unavailable mode)

## Deviations

**[Rule 3 - Blocking] E2E fixture threshold.** The 28-02 template used `engage = "40"`, but testsrc.mp4 averages 39.97 without a face boost (42.67 on some runs), so the edit step failed with "Timeline is empty" in test_workers_zero_runs_cpu and test_auto_fallback_counted. Changed ENGAGE_TPL to `engage = "30"` in tests/batch_e2e/test_gpu.py (commit 34c35fdb). No production code involved.

Also: t_runner.nim needed `import ml/backend` for `gcAuto`. t_runner.nim was committed with `git add -f`.

## Known Stubs

None.

## Self-Check: PASSED

Commits 40275f7c, d9dbfd63, 34c35fdb exist; no stray nim.exe or honeyclip.exe processes.
