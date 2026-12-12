---
phase: 25-batch-and-brand-repair
plan: 14
subsystem: batch
tags: [cli, batch, check, exit-codes, post]
requires: [25-12, 25-13]
provides: [parseBatchArgs, planSteps, formatPlan, batch --check, batch exit codes]
key-files:
  modified: [src/cmds/batch.nim, README.md]
  created: [tests/batch/t_batch_cli.nim]
requirements: [BATCH-01, BATCH-02, BATCH-03, BATCH-04, BRAND-04]
metrics:
  completed: 2026-12-11
---

# Phase 25 Plan 14: Batch command wiring Summary

batch now validates the template up front (exit 2), supports `--check`, posts all completed outputs after the single confirmation, and ends with a failure summary and exit 1 when any file failed.

## What was built
- `parseBatchArgs` (no echo/quit; missing values, non-numeric or negative `-j`, bad `--post-to`, extra positional all code 2), `planSteps`, `formatPlan`.
- `main`: load template (IOError -> exit 2), `validateAll` + `checkOutputs` with `filterBatchInputs` discovery (same as runner), notices/warnings, problems listed by field -> exit 2; `--check` prints plan and `[batch] Template OK`; `[batch] Steps:` line replaces old brand echoes.
- Post handoff uses `report.completed` (resume-safe, post log dedups); "Nothing to post." no longer returns early; final `Done: N succeeded, M failed` line plus `formatFailureSummary`; exit postCode, else 1 on failures, else 0.
- README "### Batch templates" section.

## Deviations
- Tasks 1 and 2 share one commit (same file rewritten in one pass).
- Note: a corrupt (non-video) input fails with the editor's message "Input file doesn't exist" (pre-existing editor wording), surfaced verbatim in the summary.

## Verification
- t_batch_cli: all green. `nimble make` rebuilt honeyclip.exe.
- Smoke: mixed folder rc=1 with bad.mp4 listed twice; good rc=0; bad template --check rc=2 naming `margin`; spaced-path batch rc=0 with 100%/ETA output; --check rc=0.
- `python tests/test_social.py`: 42 tests OK (1 skipped), including batch --post tests.

## Commits
- 74d7425e feat(25-14): batch up-front validation, --check plan, failure summary and exit codes
- README commit: docs(25-14): README batch templates section

## Self-Check: PASSED
