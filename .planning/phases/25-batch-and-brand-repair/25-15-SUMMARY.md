---
phase: 25-batch-and-brand-repair
plan: 15
subsystem: tests
tags: [e2e, templates, success-criterion-1]
requires: [25-09, 25-14]
key-files:
  created: [tests/batch_e2e/test_fields.py]
requirements: [BATCH-01, BATCH-02]
metrics:
  completed: 2026-12-11
---

# Phase 25 Plan 15: Template field E2E Summary

`tests/batch_e2e/test_fields.py` runs the real binary against every template field (edit, margin, actions new and old syntax, outputFormat mp4/mov/premiere/resolve, outputSuffix/outputDir, engage int/string/preset, noFaces, noTranscript), plus the engage pre-step, validation refusals and `--check`.

## Results
`python tests/test_batch.py -k test_fields`: 25 tests OK (EditFieldTests 13, EngageFieldTests 6, ValidationTests 6).

## Tasks
Both tasks were written in one file and share one commit (the file was created in a single pass).

## Deviations from Plan
- `test_engage_prestep_creates_json` uses `engage = "40"` instead of `"50"`. The real engage analysis of resources/testsrc.mkv scores 49.95, so a threshold of 50 keeps nothing and the editor correctly reports "Timeline is empty". This is data, not a product bug. The pre-step itself worked (JSON created beside input).
- No product bugs found; no product code changed.

## Self-Check: PASSED
