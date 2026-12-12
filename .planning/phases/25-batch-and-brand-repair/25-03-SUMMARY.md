---
phase: 25-batch-and-brand-repair
plan: 03
subsystem: export
tags: [export, nle, output-extension]
requires: []
provides: [exportkinds module, shared NLE extension table]
affects: [src/edit.nim, batch output extension (25-12)]
key-files:
  created: [src/exportkinds.nim, tests/batch/t_exportkinds.nim]
  modified: [src/edit.nim]
requirements: [BATCH-01]
metrics:
  completed: 2026-12-11
---

# Phase 25 Plan 03: Shared export kinds table Summary

`src/exportkinds.nim` holds one NLE kind to extension table (plus video containers and multi-file kinds), and the editor's `setOutput` now reads it, so `premiere` maps to `.xml` in both editor and batch.

## Tasks

1. Task 1: exportkinds module (nleKindOf, nleExt, isNleKind, isVideoContainer, isMultiFileKind, outputExtFor) with tests. Commit 5642c5e4.
2. Task 2: `setOutput` exported (`setOutput*`) and its hard-coded extension `case` replaced by `nleExt(myExport)`, keeping the v1 `.json` exception. Anti-drift suite in the test imports `edit` directly (linking worked, so the text-scan fallback was not needed). Commit a4276f67.

## Verification

`tests/batch/t_exportkinds.nim`: 6/6 tests OK (3 exportkinds, 3 editor anti-drift). T-25-05 mitigated: unknown values, including `../evil`, give "" from `outputExtFor`.

## Deviations from Plan

None. Plan executed as written. `nimble make` was not run (edit.nim change is a small refactor compiled and exercised by the test).

## Self-Check: PASSED
