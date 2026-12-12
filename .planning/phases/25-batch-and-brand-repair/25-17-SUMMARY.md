---
phase: 25-batch-and-brand-repair
plan: 17
subsystem: testing
tags: [e2e, robustness, resume, progress, post]
requires: [25-09, 25-14]
provides:
  - tests/batch_e2e/test_robust.py (10 tests)
  - full-field social batch template and partial-failure post tests
key-files:
  created: [tests/batch_e2e/test_robust.py]
  modified: [tests/social_e2e/test_e2e_batch.py]
requirements-completed: [BATCH-02, BATCH-03, BATCH-04, BATCH-05]
completed: 2026-12-11
---

# Phase 25 Plan 17: Robustness E2E Summary

E2E proof of spaces in paths (folders, template, exe), real failure errors with exit 1, piped progress/ETA, resume retries, -j parallel parity, in-place runs ignoring their own outputs, and partial-failure posting that never re-posts on resume.

## Tasks
1. Spaces / exe with spaces / failure reporting / brand failure / piped progress (RobustTests, 5 tests) - commit for tasks 1+2 combined (same file).
2. Resume and parallel (ResumeParallelTests, 5 tests including in-place resume ignoring outputs and crash-left `.brand2.` temps).
3. Social: EDIT_FIELDS replaced with the fuller template (audio, margin, whenSilent, whenNormal, outputFormat, outputSuffix); added test_post_partial_failure_posts_successes and test_resume_post_never_reposts (6 tests total).

## Results
- test_robust: 10 tests OK; test_exe_with_spaces ran (not skipped).
- test_e2e_batch: 6 tests OK.
- Full runs: test_batch.py 57 OK; test_social.py 44 OK (1 skipped).

## Deviations
- Tasks 1 and 2 were committed together as one commit (they share one file).
- The in-place `--check` assertion matches "Plan for N file(s)" (the actual output) rather than "Found N video file".
- No product bugs found; no product code changed.

## Self-Check: PASSED
