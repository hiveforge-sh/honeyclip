---
phase: 25-batch-and-brand-repair
plan: 11
subsystem: batch
tags: [brand, captions, watermark, intro-outro, pipeline]
requires: [25-05, 25-06, 25-07]
provides: [runBrandSteps, BrandCtx, StepResult, captionBurnArgs, transcriptArgs, brandTempPath, replaceOutput, probeClip]
key-files:
  created: [src/batch/brandsteps.nim, tests/batch/t_brandsteps.nim]
requirements: [BRAND-01, BRAND-02, BRAND-03, BRAND-04]
completed: 2026-12-11
---

# Phase 25 Plan 11: Brand steps pipeline Summary

Per-file brand pipeline (captions -> watermark -> intro/outro join) as isolated argv-list passes with temp files carrying real media extensions, safe backup-then-move replacement, and step-named real errors.

## Accomplishments
- `brandTempPath`, `transcriptArgs`, `captionBurnArgs`, `replaceOutput` (restores backup on failure, errors if tmp missing).
- `probeClip` (via `initMediaInfo`) and `runBrandSteps`: captions only when enabled (D-07), watermark on the main clip only (D-03), join re-encodes intro/outro to the main clip's size/fps/audio (D-04). Any failure returns `(false, step, err)`; temp files are cleaned and the edited output is left intact.
- Tests: builder tests plus real-ffmpeg runs (watermark only, watermark+intro+outro ~4.0 s 320x240 with audio, corrupt intro fails with step "intro/outro" and output still probes, nothing-enabled leaves mtime untouched, captions disabled never invokes exePath). t_brandsteps: all OK, ffmpeg suite ran (not skipped).

## Task commits
Both tasks share one commit (builders and pipeline were written together): see git log for `feat(25-11)`.

## Deviations from Plan
- [Rule 1 - Bug] `brandTempPath` initially used `/` (which yields backslashes on Windows) and failed the spec'd `C:/o d/x_out.brand1.mp4` expectation; it now keeps the caller's directory text verbatim by slicing the output string.
- Tasks 1 and 2 committed as a single commit rather than two.
- Caption step (real transcript + burn subprocess) is not exercised in tests (no model/exe run); only argv builders and the disabled path are tested, per plan behaviours.

## Self-Check: PASSED
