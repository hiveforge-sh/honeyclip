---
phase: 24-social-posting
plan: 17
subsystem: batch
tags: [nim, batch, integration, social]
requires: [24-15, 24-16]
provides:
  - "honeyclip batch --post / [post] enabled posts successful outputs"
  - "src/social/batchpost.nim: BatchOutput, planBatchPosts, runBatchPosts"
affects: [src/batch/runner.nim, src/cmds/batch.nim]
key-files:
  created:
    - src/social/batchpost.nim
    - tests/social/t_batchpost.nim
    - tests/social_e2e/test_e2e_batch.py
  modified:
    - src/batch/runner.nim
    - src/cmds/batch.nim
decisions:
  - "Posting runs on the main thread after runBatch returns; per-output runPost is pre-confirmed (yes=true) after a single batch-level confirmation"
  - "--post-to and --post-dry-run imply --post"
metrics:
  completed: 2026-12-11
  tasks: 3
---

# Phase 24 Plan 17: Batch posting Summary

Batch runs can post their outputs with template `[post]` metadata, per-output clip index and video title, one confirmation for the whole set, and `--post-dry-run`.

## Tasks
1. planBatchPosts/runBatchPosts (45785f9e): 10 unit tests pass, including readLineFn called exactly once for two outputs.
2. runBatch returns `seq[BatchResult]` with `outputPath`; batch command gains `--post`, `--post-to`, `--post-dry-run`, `--yes` (94f85441).
3. Batch E2E against the mock YouTube server (c1029a94): pre-check, dry-run, non-TTY refusal, `--yes` upload with title "testsrc part 1" and tags ["batch"], no-post leaves the mock untouched. Full `tests/test_social.py` passes (22, 1 skipped).

## Deviations from Plan

**1. [Rule 3 - Blocking] E2E template fields**
- The plan's `outputFormat = "mp4"`, `noFaces`, `noTranscript` make the batch subprocess fail on this build (`Unknown export format: mp4`, `Unknown option: --no-faces/--no-transcript`). The E2E template uses only `edit = "none"` and `outputSuffix = "_out"`; output is still `testsrc_out.mp4`.
- Plan acceptance grep on `edit = "none"` is satisfied.

**2. Usage text not verifiable via `honeyclip batch` with no args**
- main.nim intercepts the no-argument case and prints generic help, so the `--post-dry-run` usage grep returns 0. The usage text is in src/cmds/batch.nim; `--post-dry-run` behaviour is covered by E2E.

## Notes
- Pre-existing: a batch whose files all fail still exits 0 (not changed).
- Known Stubs: none.

## Self-Check: PASSED
