---
phase: 30-brand-steps-off-external-ffmpeg
plan: 02
subsystem: batch
tags: [brand, containers, validation, flv]
requires: []
provides:
  - BrandContainers without .flv
  - brandContainerList() for refusal messages
affects: [30-06, 30-13]
tech-stack:
  added: []
  patterns: [message text derived from the constant it describes]
key-files:
  created: []
  modified:
    - src/util/videocodec.nim
    - src/batch/validate.nim
    - tests/batch/t_brandsteps.nim
    - tests/batch/t_validate.nim
    - README.md
decisions:
  - ".flv dropped from BrandContainers (D-06); .flv stays a valid input (discover.nim untouched)"
  - "The refusal's container list is built from BrandContainers by brandContainerList()"
metrics:
  duration: "about 15 min"
  completed: 2026-12-16
requirements: [BRAND-08]
---

# Phase 30 Plan 02: Drop .flv from brand containers Summary

Brand steps no longer accept `.flv` output: the bundled FFmpeg has no flv muxer. The refusal message now gets its container list from `BrandContainers` through `brandContainerList()`, so the message and the constant can't drift. A `.flv` input can still be branded when `outputFormat` names a supported container.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 (RED) | Failing tests for the .flv refusal | 1ae5a417 |
| 1 (GREEN) | Remove .flv, add brandContainerList, use it in checkOutputs | 9e564f8f |
| 2 | README container line (ASCII only) | 5ab82798 |

## Evidence

- **RED:** t_brandsteps `rc=1 ok=10 failed=1` ("encoders fit the output container"), t_validate `rc=1 ok=25 failed=1` ("brand steps refuse .flv (D-06)").
- **GREEN:** t_brandsteps `RUN_NIM_TEST: rc=0 ok=11 failed=0`, t_validate `RUN_NIM_TEST: rc=0 ok=26 failed=0`, and `no-flv` printed.
- **README:** `readme-ok`. Lines 890-900 contain no non-ASCII bytes; I checked with Python because `grep -P` fails under this locale, so the plan's `! grep -qP` check passes vacuously here. The file was edited as bytes, so cp1252 is preserved.
- **honeyclip.exe rebuilt:** the mtime went from 09:57:15 to 10:32:59 (2026-12-16 -0700), after the GREEN commit at 10:30:15. Log: `build/make-30-02.log`.
- **CLI refusal.** The input was a .flv remux of resources/testsrc.mp4. The template had a watermark and no outputFormat.
  ```
  $ honeyclip batch <dir>/in --template t.toml -o <dir>/out --check
  Error! Template has 1 problem(s):
    outputFormat: brand steps cannot write '.flv' files (...\flvcheck\in\clip.flv); set outputFormat to mp4, mov, m4v, mkv, ts, avi or webm
  exit=2
  ```
  Control: the same input with `outputFormat = "mp4"` prints `Template OK` and plans `clip.flv -> clip_b.mp4` (exit 0).

## Deviations from Plan

- **Plan verify check:** `grep -qP` is a false pass on this machine (locale error). I replaced it with a Python byte check, and that check is clean.

Otherwise the plan was executed as written.

## TDD Gate Compliance
The RED commit `test(30-02)` (1ae5a417) comes before the GREEN commit `feat(30-02)` (9e564f8f).

## Known Stubs
None.

## Threat Flags
None. T-30-04 is mitigated: checkOutputs refuses .flv before any file is processed.

## Self-Check: PASSED
- Commits 1ae5a417, 9e564f8f and 5ab82798 exist.
- src/util/videocodec.nim contains `brandContainerList`, and src/batch/validate.nim calls `brandContainerList()`.
