---
phase: 25-batch-and-brand-repair
plan: 13
subsystem: batch
tags: [batch, runner, workers, pipeline]
requires: [25-06, 25-08, 25-10, 25-11, 25-12]
provides: [runBatch -> BatchReport, processOneFile, engageArgs, editorArgs, engageFresh]
affects: [src/cmds/batch.nim (25-14)]
key-files:
  modified: [src/batch/runner.nim, src/cmds/batch.nim]
  created: [tests/batch/t_runner.nim]
requirements: [BATCH-02, BATCH-03, BATCH-04, BATCH-05, BRAND-04]
metrics:
  completed: 2026-12-11
---

# Phase 25 Plan 13: Batch runner rewrite Summary

Runner now runs engage pre-step, editor and brand steps per file as argv-list subprocesses, with exactly `-j` workers, per-file progress/ETA, per-file checkpoint saves and a `BatchReport` return.

## What was built
- `runner.nim`: `BatchConfig` (+ `templatePath`, `exePath`, `whisperModel`, `progressWrite` test hook), `BatchResult` (+ `startedAt/endedAt`, wall-clock `durationMs`), `BatchReport`, `engageArgs`, `engageFresh`, `editorArgs` (input last), `processOneFile`, `runBatch`.
- Errors are real: `engage: `, `edit: `, `<brand step>: ` prefixes with `errorTail`; brand failures are file failures.
- Resume uses `tryLoadCheckpoint` + `pendingFiles(isDone)`; corrupt checkpoint prints a notice and starts fresh; `filterBatchInputs` runs right after `findVideoFiles`; `report.completed` is computed even when nothing is pending.
- Workers: Preferred design worked (A2 confirmed). A `createShared` context holds files, results, checkpoint state and the embedded `BatchProgress`; `workers` spawned `workerLoop(ctx)` tasks pull indexes from an `Atomic[int]`; results, checkpoint update + save happen under the progress lock, then `fileDone`. No chunk fallback used.
- Tests: `tests/batch/t_runner.nim` (argv, engageFresh, processOneFile incl. edit/watermark/intro failures, 2-worker batch with a corrupt file, progress text, resume/nothing-pending/deleted-output/corrupt-checkpoint, `-j 1` non-overlap, in-place runs). All pass against a freshly built honeyclip.exe.

## Deviations
- [Rule 3] `src/cmds/batch.nim` minimal adapter (2 lines): `let report = runBatch(config)` and the post loop iterates `report.completed` so `nimble make` builds. Full rework is 25-14.
- Workers are clamped to malebolgia `ThreadPoolSize` (8) and to the pending count; `-j` above 8 therefore runs 8.
- Tasks 1 and 2 were committed together in a single commit (one file rewritten in one pass).
- Bug found by test and fixed: `dir / ""` does not add a separator, so `engageFresh` initially built a wrong path.

## Verification
- t_runner, t_templates, t_toargs, t_validate, tests/unit.nim: all green.
- `nimble make` rebuilt honeyclip.exe (spurious "Failed to execute task make" only); the binary was rebuilt before the tests too (BINARY_FRESH).

## Commits
- e51ada26 feat(25-13): per-file pipeline, exact -j workers, checkpoint per file, BatchReport

## Self-Check: PASSED
