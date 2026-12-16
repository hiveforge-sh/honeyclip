---
phase: 30-brand-steps-off-external-ffmpeg
plan: 04
subsystem: tests
tags: [e2e, golden, no-ffmpeg, tripwire, brand]
requires: [30-01]
provides:
  - tests/batch_e2e/harness.py copy_app, make_tripwire, noffmpeg_env, reference_env, full_ffmpeg_has_filter
  - tests/batch_e2e/test_brand_noffmpeg.py (BRAND-05, BRAND-07 E2E acceptance)
  - tests/batch_e2e/test_brand_golden.py (BRAND-06 A/B acceptance)
  - golden.golden_line (GOLDEN record line)
affects: [30-05, 30-06, 30-07, 30-08, 30-13, 30-14]
tech-stack:
  added: []
  patterns: [app copy + tripwire-only PATH, reference_env env contract]
key-files:
  created:
    - tests/batch_e2e/test_brand_noffmpeg.py
    - tests/batch_e2e/test_brand_golden.py
  modified:
    - tests/batch_e2e/harness.py
    - tests/batch_e2e/golden.py
decisions:
  - "Whisper-gated no-ffmpeg and golden tests live in their own classes (NoFfmpegCaptionTests, GoldenCaptionBatchTests) so requires() works as the class decorator it is"
metrics:
  duration: "about 25 min"
  completed: 2026-12-16
---

# Phase 30 Plan 04: No-ffmpeg harness and golden A/B tests Summary

The acceptance tests for BRAND-05, BRAND-06 and the E2E half of BRAND-07 now exist. They run a copy of the honeyclip app folder with a PATH that holds only a tripwire ffmpeg/ffprobe (plus System32 and %WINDIR%) and with HONEYCLIP_FFMPEG / HONEYCLIP_BRAND_FFMPEG unset. The golden suite compares each brand scenario against the old external-ffmpeg path with `golden.compare()`. As expected, everything is red until 30-07/30-08 land.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 | No-ffmpeg harness helpers and BRAND-05/07 E2E | f2813c28 |
| 2 | Golden A/B test against the external-ffmpeg path | ed407c1e |

## What was built

- **harness.py**
  - `copy_app(dst)` copies the binary plus the sibling `*.dll`, `*.so*`, `*.dylib`, `*.ttf`, `*OFL*.txt`, `cacert.pem` and `ffmpeg-hc*` files. It skips `onnxruntime_providers_cuda.dll` and never copies a plain ffmpeg/ffprobe. On Windows it adds pcre64.dll from choosenim or from beside `nim`, and fails with a clear message if it can't find it.
  - `make_tripwire(dir)` writes `ffmpeg.cmd`/`ffprobe.cmd` on Windows and sh scripts on POSIX. Each appends its argv to `tripwire-called.txt` and exits 1.
  - `noffmpeg_env`, `reference_env` and `full_ffmpeg_has_filter` (cached parse of `-filters`).
- **test_brand_noffmpeg.py:** `NoFfmpegBase` copies the app once per class into `.../app dir` (with a space) and makes a fresh tripwire per test. Every test asserts the marker is absent, both right after the run and in a cleanup hook, reported once.
  - Tests: `test_noffmpeg_watermark_png`, `_introoutro`, `_caption_burn` (caption_diff > 8, centre band), `_check` (watermark at opacity 0.8 + intro/outro, no captions), `_batch_captions_full` and `_check_captions`. The last two are whisper-gated.
- **test_brand_golden.py:**
  - Tests: `test_golden_watermark` (testsrc + PNG at opacity 0.8), `_join`, `_caption_burn` (skipped when the reference ffmpeg has no `ass` filter) and `_batch_captions` (whisper-gated).
  - Reference side: repo binary with `reference_env()`. New side: the no-ffmpeg app copy.
  - Each test prints a `GOLDEN <scenario> ssim=.. psnr=.. dframes=.. ddur_v=.. ddur_a=..` line and fails with compare()'s failures list.

## Pre-branch baseline (2026-12-16, Windows 11, honeyclip.exe from 30-03)

`python tests/test_batch.py -k noffmpeg`: Ran 6, FAILED (failures=6)

| Test | State | Reason |
|------|-------|--------|
| test_noffmpeg_watermark_png | red | tripwire: `ffmpeg ... -filter_complex [1:v]scale=64:-1,format=rgba[wm];[0:v][wm]overlay=W-w-10:H-h-10...` |
| test_noffmpeg_introoutro | red | tripwire: `ffmpeg ... -filter_complex [0:v:0]scale=...concat=n=3:v=1:a=1[v][a]` |
| test_noffmpeg_caption_burn | red | tripwire: `ffmpeg ... -vf ass=filename=...` |
| test_noffmpeg_batch_captions_full | red | tripwire: the captions pass `-vf ass=...` (first brand pass) |
| test_noffmpeg_check | red | rc 0 with no ffmpeg reachable and no tripwire call, but no "Brand:" line in stdout (added by 30-06) |
| test_noffmpeg_check_captions | red | same as test_noffmpeg_check |

`batch --check` already passes validation without any ffmpeg; only the positive "Brand:" line is missing. That is a different reason from the plan's guess ("validation still demands an external ffmpeg"); 30-06 turns these two green.

`python tests/test_batch.py -k golden`: Ran 4, FAILED (failures=4). In all four, the reference run (external gyan.dev ffmpeg via HONEYCLIP_FFMPEG/HONEYCLIP_BRAND_FFMPEG) succeeded: its rc assertion comes first and passed. The new side then hit the tripwire ("ffmpeg called"). The `ass` filter exists in the reference ffmpeg, so the caption golden is not skipped.

Plumbing check (not committed): the same golden tests with the new side pointed at the reference path printed `GOLDEN join ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000` and `GOLDEN caption-burn ssim=1.00000 ...`, and all three passed. compare() and the GOLDEN line work end to end.

## Deviations from Plan

1. **[Rule 1 - Bug] requires() on methods.** `requires()` is a class decorator. Under HONEYCLIP_REQUIRE_WHISPER=1 it sets `setUp` on the decorated object, which does nothing on a method. The whisper-gated tests are therefore in their own classes (`NoFfmpegCaptionTests`, `GoldenCaptionBatchTests`) rather than decorated methods. Test names are unchanged.
2. **Baseline reason for the check tests differs from the plan's expectation.** See above. No assertion was weakened.

## Known Stubs
None.

## Threat Flags
None. T-30-06 is mitigated: tripwire first on PATH, overrides removed, marker asserted in every test. The harness's own failing runs prove the tripwire catches real calls.

## Self-Check: PASSED
- Files exist: tests/batch_e2e/test_brand_noffmpeg.py, tests/batch_e2e/test_brand_golden.py
- Commits exist: f2813c28, ed407c1e
