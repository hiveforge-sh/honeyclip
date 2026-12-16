---
phase: 30-brand-steps-off-external-ffmpeg
plan: 12
subsystem: build
tags: [license, gpl, notices, ffmpeg, BRAND-05]
requires: [30-01, 30-03, 30-08, 30-11]
provides:
  - honest GPL FFmpeg build (license option L2)
  - THIRD_PARTY_NOTICES.md shipped as a release asset
affects: [30-13, 30-14]
tech-stack:
  added: []
  patterns: []
key-files:
  created:
    - THIRD_PARTY_NOTICES.md
  modified:
    - patches/ffmpeg.patch
    - honeyclip.nimble
    - .github/workflows/build.yml
decisions:
  - "L2 applied: x264/x265 relabel removed from patches/ffmpeg.patch; FFmpeg configured with --enable-version3 --enable-gpl, so FFMPEG_LICENSE is 'GPL version 3 or later'"
  - "THIRD_PARTY_NOTICES.md is uploaded by the same ubuntu-24.04 release step as the caption font (one job)"
metrics:
  duration: "about 55 min"
  completed: 2026-12-16
requirements: [BRAND-05]
---

# Phase 30 Plan 12: License option L2 and third-party notices Summary

The in-tree FFmpeg now says what it is: the x264/x265 version3 relabel is gone from `patches/ffmpeg.patch`, FFmpeg is configured with `--enable-gpl`, and `config.h` reports `CONFIG_GPL 1` and `FFMPEG_LICENSE "GPL version 3 or later"`. `THIRD_PARTY_NOTICES.md` lists every linked or shipped component, including the FreeType FTL citation and a GPL source note, and releases ship it.

## Branch check
All five 30-07..30-11 SUMMARYs exist. Exactly 30-09, 30-10 and 30-11 have `status: skipped`, with commits 8b4fa17d, 23cd889b and 917673ac (`docs(30-0X): skipped, Path B chosen`). 30-07 and 30-08 are not skipped. This matches Path B in 30-01 "Decisions".

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 | Apply license option L2 (patch, configure flag, rebuild) | 12b60587 |
| 2 | THIRD_PARTY_NOTICES.md and release upload | 519d86a6 |

## Task 1 evidence
- The patch kept only the af_whisper.c hunks; both configure hunks were removed.
- `setupCommonFlags` adds `--enable-gpl` after `--enable-version3`, with a comment citing the 30-01 checkpoint.
- The old patched tree `ffmpeg_sources/ffmpeg` was deleted (the tarball stayed cached), so `ffmpegSetup` re-extracted and re-patched it ("Applying patch" in the log).
- Rebuild: `nimble makeff`, log `build/makeff-30-gpl.log`, about 13 min wall time (19:35Z to about 19:48Z), no errors. The Windows configure line still has `--disable-inline-asm` (`HAVE_INLINE_ASM 0`).
- `config.h`: `#define FFMPEG_LICENSE "GPL version 3 or later"`, `#define CONFIG_GPL 1`, `#define CONFIG_GPLV3 1`.
- `filter_list.c`: `ff_a?vf_(overlay|colorchannelmixer|concat|fps|setsar|ass),` gives 6.
- `nimble make` (log `build/make-30-12.log`): honeyclip.exe went to 12:51 local (121,055,120 bytes), `--version` gives 29.5.0. `ffmpeg-hc.exe` beside it is byte-identical to `build/bin/ffmpeg-hc.exe` (37,528,590 bytes).
- `./ffmpeg-hc.exe -L` prints "GNU General Public License ... either version 3 of the License, or (at your option) any later version".
- `t_brand_filters`: `RUN_NIM_TEST: rc=0 ok=25 failed=0`.
- `python tests/test_batch.py -k noffmpeg`: 6/6 OK. `-k golden`: 4/4 OK. `-k "test_brand."`: 18/18 OK. Logs are `build/e2e-30-12-*.log`.

GOLDEN lines after the GPL rebuild (identical to 30-01, 30-07 and 30-08):
```
GOLDEN caption-burn ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000
GOLDEN join ssim=0.99994 psnr=69.55 dframes=0 ddur_v=0.0333 ddur_a=0.0230
GOLDEN watermark ssim=0.99912 psnr=51.51 dframes=0 ddur_v=0.0000 ddur_a=0.0000
GOLDEN batch-captions ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000
```

## Task 2 evidence
- THIRD_PARTY_NOTICES.md has 0 non-ASCII bytes (checked with Python) and contains "FreeType Project". The citation line is "Portions of this software are copyright (C) 2026 The FreeType Project (www.freetype.org). All rights reserved." The year 2026 is from FreeType 2.15.0's source headers (1996-2026).
- Each section lists the version, the license and its file, the upstream URL, and the copyright line taken from the source tree. Sections: FFmpeg, x264, x265, libass, FreeType, HarfBuzz, FriBidi, zlib, Liberation Sans Bold, plus a table for libvpx, SVT-AV1, dav1d, Opus, LAME, whisper.cpp, nv-codec-headers, libfacedetection and ONNX Runtime.
- The "GPL components and source" section names x264/x265 and the `--enable-gpl` FFmpeg in honeyclip and ffmpeg-hc. It points to the pinned tarballs in honeyclip.nimble plus `patches/` at the release tag. It draws no further legal conclusions.
- build.yml: the ubuntu-24.04 font upload step (now "Upload caption font and notices to Release") also uploads THIRD_PARTY_NOTICES.md. The YAML parses.

## Deviations from Plan
1. **[Note] The makeff watcher false-triggered once.** nimble's spurious "Error: Failed to execute task" line matched my first failure pattern while the detached build was still running. A process-idle watcher replaced it. There was no effect on the build.
2. **[Note] The notices also cover the MinGW runtime DLLs** that 30-08 ships beside `ffmpeg-hc.exe` on Windows, and ONNX Runtime (loaded at run time, not linked).

## Known Stubs
None.

## Threat Flags
None. T-30-25 is mitigated: the recorded option L2 is applied, and the notices list each component.

## Self-Check: PASSED
- THIRD_PARTY_NOTICES.md exists, and commits 12b60587 and 519d86a6 exist.
- config.h shows CONFIG_GPL 1.
