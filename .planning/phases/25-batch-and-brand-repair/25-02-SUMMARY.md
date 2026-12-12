---
phase: 25-batch-and-brand-repair
plan: 02
subsystem: editor
tags: [editor, parser, validation-seam]
requirements: [BATCH-01]
key-files:
  created: [src/util/editparse.nim, tests/batch/t_editparse.nim]
  modified: [src/log.nim, src/main.nim, src/palet/edit.nim]
metrics:
  completed: 2026-12-11
---

# Phase 25 Plan 02: Editor parse seam and --engage fix Summary

`log.error` can now raise `HoneyclipError` (when `errorRaises` is set), parseActions/parseMargin live in `util/editparse`, and `<input> --engage=N` no longer clobbers the input path.

## Tasks
1. Raising seam + editparse module: afc1cb90. `t_editparse` 5/5 OK.
2. `--engage` fix (`continue` after the engage branch): 4ba6e2af. Built binary produced output for `t.mp4 --engage=50`; `--bogus` still prints `Unknown option`.

## Deviations
- [Rule 3 - Blocking] Assumption A1 was partly false: `src/palet/edit.nim` `parseFloatInRange` was `{.raises:[].}` and calls `error`, which failed to compile under `nimble make` (the test build did not catch it). Removed that annotation (only such site).

## Verification
- tests/unit.nim: runs, 0 FAILED, exit 0.
- tests/social suites not re-run; log.nim change is additive (default `errorRaises=false`).

## Self-Check: PASSED
