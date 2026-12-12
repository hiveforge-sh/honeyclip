---
phase: 25-batch-and-brand-repair
plan: 06
subsystem: batch
tags: [subprocess, progress, eta, malebolgia]
requires: []
provides:
  - "src/batch/exec.nim: runCaptured, errorTail, FfmpegQuiet"
  - "src/batch/progress.nim: fmtDur, formatBatchStatus, formatResultLine, formatFailureSummary, BatchProgress, initProgress, fileDone, deinitProgress"
affects: [25-13]
key-files:
  created:
    - src/batch/exec.nim
    - src/batch/progress.nim
    - tests/batch/t_exec.nim
    - tests/batch/t_progress.nim
  modified:
    - src/util/bar.nim
decisions:
  - "A2 probe PASSED: a ptr BatchProgress (createShared, Lock-guarded) can be passed to malebolgia spawned procs under ORC; no chunked fallback needed for the progress sink."
  - "runCaptured reads the child pipe with a manual readData loop, not Stream.readAll."
metrics:
  tasks: 2
  commits: 2
completed: 2026-12-11
---

# Phase 25 Plan 06: argv subprocess runner and batch progress Summary

Argv-list subprocess runner with real-error extraction (D-15, D-16) and a per-file progress formatter and sink with ETA (D-20), ready for the rewritten runner in 25-13.

## A2 probe result (for plan 25-13)

PASSED. `tests/batch/t_progress.nim` allocates a `BatchProgress` with `createShared`, calls `initProgress`, then spawns 4 tasks via `m.spawn worker(bp, i)` inside `m.awaitAll`. Each task calls `fileDone(bp, ...)`. The test compiles under ORC with threads on and gcsafe checking, and runs correctly: done == 4, failed == 1, 8 lines emitted, last line `[batch] 4/4 100% ...`, no `\r`. Plan 25-13 can use the shared-pointer approach; the chunked fallback is not required. Note: the `write` proc field is `{.gcsafe, nimcall.}`, so a test/caller writer that touches globals needs a `{.gcsafe.}:` block plus its own lock.

## Commits

- a5dd2945 feat(25-06): argv-list subprocess runner and errorTail
- 6a43e936 feat(25-06): batch progress formatter/sink with ETA; drop dead bar helpers

## Tests

- tests/batch/t_exec.nim: all OK (errorTail x4, ffmpeg -version, spaced exe and arg paths, missing exe returns code 127 without raising)
- tests/batch/t_progress.nim: all OK (formatters x4, non-TTY no-CR sink, malebolgia shared-pointer probe)
- src/util/bar.nim still compiles after deleting `startBatch`/`batchSummary`; grep finds no remaining references.

## Deviations from Plan

**1. [Rule 1 - Bug] Stream.readAll truncates child output on Windows**
- **Found during:** Task 1 (spaced-path test)
- **Issue:** `Stream.readAll` stops at the first short read, so a child that writes in several pieces (ffmpeg's `[in#0 @ addr] ` prefix then the message) returned only the first fragment. This would have lost the real error line (D-16).
- **Fix:** `runCaptured` loops `readData` into a 4096-byte buffer until it returns 0.
- **Files:** src/batch/exec.nim
- **Commit:** a5dd2945

**2. [Rule 3 - Blocking] Test copy of a WinGet symlinked ffmpeg**
- **Issue:** `copyFile` of the `ffmpeg.exe` symlink produced a dangling link, so the spaced-exe test could not run.
- **Fix:** the test copies via `writeFile(tool, readFile(ff))`, which follows the link. It still skips if the copy fails.
- **Files:** tests/batch/t_exec.nim

## Known Stubs

None.

## Self-Check: PASSED

Files exist, both commits present, acceptance greps clean (no poEvalCommand/execCmdEx/poUsePath in exec.nim, no cpuTime in progress.nim, no startBatch/batchSummary in src).
