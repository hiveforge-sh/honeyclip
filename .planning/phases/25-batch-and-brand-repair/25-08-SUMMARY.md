---
phase: 25-batch-and-brand-repair
plan: 08
subsystem: batch
tags: [checkpoint, resume]
requires: []
provides: [pendingFiles retry semantics, clearFailure, tryLoadCheckpoint]
affects: [src/batch/runner.nim]
key-files:
  modified: [src/batch/checkpoint.nim, tests/unit.nim]
  created: [tests/batch/t_checkpoint.nim]
decisions:
  - "Failed files are pending on resume (D-17); completed files with missing output are retried via optional isDone callback"
metrics:
  completed: 2026-12-11
---

# Phase 25 Plan 08: Checkpoint resume semantics Summary

Resume now retries failed files and skips completed ones, with deduplicated state and a corrupt-safe loader (BATCH-04).

## Tasks
1. Resume semantics in checkpoint.nim (c10b2e52): `pendingFiles` no longer excludes failed files and takes an optional `isDone` closure; added `clearFailure`, `tryLoadCheckpoint`; `markCompleted`/`markFailed` dedup and move entries between lists. New `tests/batch/t_checkpoint.nim` (6 tests, green).
2. Rewrote the old unit test to "pendingFiles retries failed files and skips completed" (expects c, d, e). tests/unit.nim: 410 OK, 0 FAILED.

## Deviations from Plan
None. Note: `src/batch/runner.nim:203` still calls `pendingFiles(state, allFiles)` without `isDone` and `tryLoadCheckpoint`; wiring is left to the later runner plan.

## Self-Check: PASSED
