---
phase: 28-batch-gpu-control
plan: 03
subsystem: batch
tags: [gpu, cuda, nim, batch, cli]
requires: [28-02]
provides:
  - BatchTemplate.gpu key, engageArgs gpu param, effectiveWorkers, BatchConfig.gpu/gpuSet
  - batch --gpu / --gpu-workers, precedence resolution, exit-2 problems, --check GPU line
affects: [28-04]
key-files:
  modified: [src/batch/templates.nim, src/batch/runner.nim, src/cmds/batch.nim, tests/batch/t_templates.nim, tests/batch/t_runner.nim, tests/batch/t_batch_cli.nim]
requirements-completed: [GPU-04, GPU-05]
completed: 2026-12-15
---

# Phase 28 Plan 03: Batch GPU selection and cap config Summary

Backend chosen by flag > HONEYCLIP_GPU > template `gpu` > auto, invalid values rejected as exit-2 problems, CUDA slot cap shown by `--check`, and `--gpu <choice>` passed to each engage child.

## Commits
- 24d2403d feat: template gpu key and runner plumbing
- b1dabf7c feat: batch flags, resolution, --check GPU line

## Results
- t_templates: `RUN_NIM_TEST: rc=0 ok=12 failed=0`
- t_runner: `RUN_NIM_TEST: rc=0 ok=14 failed=0`
- t_batch_cli: `RUN_NIM_TEST: rc=0 ok=8 failed=0`
- test_gpu.py: GpuSelectTests 6/6 OK, test_check_shows_slots OK, test_workers_invalid OK; ValidationTests 6/6 OK (honeyclip.exe rebuilt)
- HONEYCLIP_GPU / GpuEnv appear only in src/batch/gpugate.nim and src/cmds/batch.nim (D-02)

## Deviations from Plan
None.

## Known Stubs
None. Runtime gating and retry are 28-04.

## Self-Check: PASSED
