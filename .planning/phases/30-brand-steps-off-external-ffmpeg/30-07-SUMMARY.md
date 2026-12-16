---
phase: 30-brand-steps-off-external-ffmpeg
plan: 07
branch: B
chosen_path: B
subsystem: batch
tags: [brand, ffmpeg-hc, resolver, caption-burn, D-02, BRAND-05]
requires: [30-01, 30-06]
provides:
  - bundledFfmpegBin() and NoBrandFfmpegMsg in src/util/exe.nim
  - brand steps (watermark, join) and `caption burn` run through ffmpeg-hc
  - tests/batch/t_brandffmpeg.nim (resolver + ffmpegBin isolation)
affects: [30-08, 30-13]
tech-stack:
  added: []
  patterns: [brand-only resolver with no PATH fallback]
key-files:
  created:
    - tests/batch/t_brandffmpeg.nim
  modified:
    - tests/batch/t_runner.nim
    - src/util/exe.nim
    - src/batch/runner.nim
    - src/batch/brandsteps.nim
    - src/cmds/caption.nim
decisions:
  - "burnCaptionsCaptured/burnCaptions keep their ffmpegBin() default (tests/unit.nim WR-11 calls them with the default); caption burn passes bundledFfmpegBin() explicitly"
  - "The missing-ffmpeg-hc message lives in util/exe.nim as NoBrandFfmpegMsg, shared by brandsteps and caption burn"
metrics:
  duration: "about 30 min"
  completed: 2026-12-16
requirements: [BRAND-05]
---

# Phase 30 Plan 07: ffmpeg-hc for brand steps and caption burn Summary

Path B was chosen at the 30-01 checkpoint, so this plan ran. `bundledFfmpegBin()` resolves HONEYCLIP_BRAND_FFMPEG, then `<appDir>/ffmpeg-hc(.exe)`, then `<appDir>/build/bin/ffmpeg-hc(.exe)`, and never PATH or HONEYCLIP_FFMPEG. The batch runner's BrandCtx and `caption burn` use it; ffmpegBin, ffprobeBin and besideApp are untouched (D-02). With no ffmpeg-hc, watermark/join fail and `caption burn` exits 1 with "brand steps need ffmpeg-hc beside honeyclip (run nimble make) or HONEYCLIP_BRAND_FFMPEG". The argv of every pass is unchanged.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 (RED) | Failing resolver tests | 90085b1c |
| 1 (GREEN) | bundledFfmpegBin | 3192a2d2 |
| 2 | Wire runner, brandsteps, caption burn | 03d5f273 |
| fix | t_runner in-process brand pass uses ffmpeg-hc | 4d35af2e |

## Evidence

- RED: t_brandffmpeg failed to compile (undeclared `bundledFfmpegBin`).
- GREEN: `RUN_NIM_TEST: rc=0 ok=6 failed=0`; the diff removes no line of ffmpegBin/ffprobeBin/besideApp (count 0).
- t_brandsteps rc=0 ok=11; t_brandffmpeg rc=0 ok=6 after the wiring.
- `nimble make`: honeyclip.exe 11:49:13 -> 11:59:27 (spurious task failure as usual). Log `build/make-30-07.log`.
- `build/bin/ffmpeg-hc.exe` copied by hand to the repo root beside honeyclip.exe (30-08 automates this; the copy is untracked and not committed).
- `python tests/test_batch.py -k noffmpeg`: **6/6 OK** (watermark_png, introoutro, caption_burn, check, batch_captions_full, check_captions), no tripwire call.
- `python tests/test_batch.py -k golden`: **4/4 OK**:
  ```
  GOLDEN caption-burn   ssim=1.00000 psnr=inf   dframes=0 ddur_v=0.0000 ddur_a=0.0000
  GOLDEN join           ssim=0.99994 psnr=69.55 dframes=0 ddur_v=0.0333 ddur_a=0.0230
  GOLDEN watermark      ssim=0.99912 psnr=51.51 dframes=0 ddur_v=0.0000 ddur_a=0.0000
  GOLDEN batch-captions ssim=1.00000 psnr=inf   dframes=0 ddur_v=0.0000 ddur_a=0.0000
  ```
  Identical to the 30-01 calibration numbers. Join still sits at the duration limits noted in 30-01.
- t_runner: rc=1 ok=18 failed=1 after the wiring (see deviation 3), rc=0 ok=19 after the fix.
- `python tests/test_batch.py -k "test_brand."`: 18/18 OK, now through ffmpeg-hc.
- Missing ffmpeg-hc: an app copy (harness.copy_app) with ffmpeg-hc removed and a tripwire-only PATH: `caption burn` rc=1, `Error! brand steps need ffmpeg-hc beside honeyclip (run nimble make) or HONEYCLIP_BRAND_FFMPEG`, no output file, tripwire not called.

## Deviations from Plan

1. **captions.nim defaults kept.** The only src caller of burnCaptionsCaptured is caption burn, but tests/unit.nim (WR-11) calls it with the default and relies on a real ffmpeg reporting "No such file". Changing the default would make that test pass vacuously (an empty exe path also says "cannot find"). caption burn passes bundledFfmpegBin() explicitly, which the plan allows.
2. **Message constant in util/exe.nim** (`NoBrandFfmpegMsg`) instead of duplicated literals, so caption.nim does not import batch/brandsteps.

3. **[Rule 1 - Bug] t_runner "pipeline against built honeyclip.exe" failed** with "watermark: brand steps need ffmpeg-hc ...". processOneFile runs inside t_runner.exe, so bundledFfmpegBin() looks beside tests/batch. In production the runner lives in honeyclip.exe and finds its own ffmpeg-hc. The test now sets HONEYCLIP_BRAND_FFMPEG to the repo's ffmpeg-hc (repo root, else build/bin) when unset. Commit 4d35af2e.

## Leftovers
- `ffmpeg-hc.exe` at the repo root (hand copy of build/bin/ffmpeg-hc.exe), untracked. 30-08 should make `nimble make` copy it and gitignore it.

## Known Stubs
None.

## Threat Flags
None. T-30-13: the resolver checks only appDir and appDir/build/bin. T-30-15: ffmpegBin isolation asserted by t_brandffmpeg.

## Self-Check: PASSED
- Commits 90085b1c, 3192a2d2, 03d5f273, 4d35af2e exist.
- src/util/exe.nim contains `ffmpeg-hc`; runner.nim contains `ffmpeg: bundledFfmpegBin()`; caption.nim contains `bundledFfmpegBin()`; tests/batch/t_brandffmpeg.nim exists.
