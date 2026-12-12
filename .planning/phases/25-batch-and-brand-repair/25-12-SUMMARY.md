---
phase: 25-batch-and-brand-repair
plan: 12
subsystem: batch
tags: [validation, templates, d-11]
requires: [25-02, 25-03, 25-04, 25-05, 25-10]
provides:
  - src/batch/validate.nim (validateAll, checkOutputs, defaultValidateCtx, needsWhisper, formatProblems)
  - plannedOutput and filterBatchInputs in src/batch/discover.nim
  - EditFunctionNames in src/palet/edit.nim
key-files:
  created: [src/batch/validate.nim, tests/batch/t_validate.nim]
  modified: [src/batch/discover.nim, src/palet/edit.nim]
requirements: [BATCH-01, BRAND-01, BRAND-02, BRAND-03, BRAND-04]
completed: 2026-12-11
---

# Phase 25 Plan 12: Template validation Summary

One call (`validateAll`) lists every template problem by field using the editor's own parsers (parseActions, parseMargin, parseEngageValue, palet lexer/parser), with `errorRaises` always reset in `finally`.

## Tasks

Both tasks touch the same files and landed in one commit (9f7f917a).

- Task 1: edit/margin/whenSilent/whenNormal/engage/outputFormat checks, `plannedOutput`, `filterBatchInputs`, `EditFunctionNames`.
- Task 2: brand (watermark, intro/outro, captions), whisper filter/model rules, NLE+brand, outputSuffix separators, `checkOutputs`, `formatProblems`, `needsWhisper`.

## Results

`tests/batch/t_validate.nim`: 22 tests, all OK, 0 failures.

## Deviations from Plan

- The edit expression unbalanced-paren check is a manual bracket count, because the palet parser silently accepts a missing `)` at EOF.
- The `EditFunctionNames` sync test checks the quoted name appears in edit.nim (not `of "<name>"`), since `"all/e"` only appears inside `of "all", "all/e"`.
- Both tasks committed together (shared files), not separately.
- Tests compare planned paths using the `/` operator since generateOutputPath returns native separators on Windows.

## Known Stubs

None.

## Self-Check: PASSED
