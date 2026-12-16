---
phase: 30-brand-steps-off-external-ffmpeg
fixed_at: 2026-12-16T21:30:00Z
review_path: .planning/phases/30-brand-steps-off-external-ffmpeg/30-REVIEW.md
iteration: 1
findings_in_scope: 12
fixed: 12
skipped: 0
status: all_fixed
---

# Phase 30: Code Review Fix Report

**Fixed at:** 2026-12-16T21:30:00Z
**Source review:** .planning/phases/30-brand-steps-off-external-ffmpeg/30-REVIEW.md
**Iteration:** 1

**Summary:**
- Findings in scope: 12. That is all 6 Warnings plus the 6 Info items the caller picked: IN-01, IN-02, IN-04, IN-06, IN-07 and IN-09.
- Fixed: 12. WR-06 is only mitigated: it is detected and documented, and the root cause is still open (see below).
- Skipped: 0
- Left open on purpose, out of scope: IN-03, IN-05 and IN-08 (reasons at the end).

## Fixed Issues

### WR-01: `batch --check` reports "Brand: filters OK" without running `ffmpeg-hc`

**Files modified:** `src/batch/validate.nim`, `src/cmds/batch.nim`, `tests/batch/t_validate.nim`
**Commit:** 634a8cdc
**Applied fix:**
- `defaultValidateCtx(tmpl)` now runs whichever binary `bundledFfmpegBin()` returns: ffmpeg-hc beside honeyclip, under `build/bin`, or `HONEYCLIP_BRAND_FFMPEG`.
- It runs once per validation, with a 15 s timeout, and only when the template has brand steps and a video output.
- The new `ValidateCtx` fields are `brandProbed`, `brandBinCaps` and `brandBinErr`. They replace `brandOverrideFilters` and `brandOverrideErr`.
- A binary that cannot start gives one `brand` problem before any file is edited.
- Filter needs are judged against the binary's own `-filters` list. The message names the binary, for example `ffmpeg-hc (<path>) lacks the 'overlay' filter (rebuild with nimble makeff, then nimble make)`.
- `--check` now prints `Brand: <path> runs, filters OK (...)`.
- The `build/bin` fallback is kept. A copy there that cannot load its DLLs is now caught by the probe.
- CLI check: an `ffmpeg-hc.exe` copied to a folder without DLLs, run from another cwd with a minimal PATH, gives:
  `brand: HONEYCLIP_BRAND_FFMPEG (...\nodll\ffmpeg-hc.exe): could not run -filters: exited with exit code 0xC0000135 and no output; a DLL it needs is missing (...)`, exit 2.

### WR-02: `bundledFfmpegBin()` prefers `ffmpeg-hc.exe` on Linux and macOS

**Files modified:** `src/util/exe.nim`, `tests/batch/t_brandffmpeg.nim`
**Commit:** 3efcb18f
**Applied fix:**
- The new `BrandFfmpegName` is `ffmpeg-hc.exe` on Windows and `ffmpeg-hc` elsewhere. It is the only name the resolver accepts.
- A new test checks that the other OS's name is ignored, both beside the binary and in `build/bin`.

### WR-03: `HONEYCLIP_BRAND_FFMPEG` checked only for filters

**Files modified:** `src/batch/validate.nim`, `src/cmds/batch.nim`, `tests/batch/t_validate.nim`
**Commit:** df1582bb
**Applied fix:**
- The probe also runs `-encoders` and `-decoders`. The new `parseCodecList` reads the rows with the 6-character flag column.
- Once the binary has been run, all brand needs are judged against its lists rather than the in-process libraries: libx264/aac, libvpx-vp9/libopus, and the png/mjpeg logo decoders.
- `brandCaps(ctx)` returns the caps that apply. `checkOutputs` uses it too, for inputs kept as .webm.

### WR-04: On Linux, non-Latin captions burn with missing glyphs and no error

**Files modified:** `src/render/fontname.nim`, `src/render/captions.nim`, `tests/batch/t_bundledfont.nim`, `tests/unit.nim`, `README.md`, `TROUBLESHOOTING.md`
**Commit:** 0dcb39e5
**Applied fix:**
- **Coverage from the real cmap.** `readFontCmap` and `glyphIndex` are a small pure-Nim reader for cmap format 4 and format 12, placed next to `fontFamilyName`. No FreeType binding was needed.
- **When it checks.** When no `--font` / `fontPath` is given, `prepareCaptionFilter` checks every visible code point of the caption text (line text and each word) against Liberation Sans Bold.
- **Choice: error on Linux, loud warning on Windows/macOS.** On Linux, libass in ffmpeg-hc has no system font provider, so those characters would burn blank. That is the "silent blank burn" D-04 forbids, so it is an error (ValueError, then one `Error!` line). The message names up to 8 code points as U+XXXX and points at `--font` / `brand.captionStyle.fontPath`.
  - On Windows (DirectWrite) and macOS (Core Text), the system font fills in the missing characters. Making it an error there would break captions that work today, so it is a `Warning!` line instead.
  - A font the user chose is not checked.
- **Correction to the review.** Liberation Sans Bold also covers Hebrew (U+0591-U+05F4). This was checked by parsing the cmap independently in Python. CJK, Arabic, Thai, Devanagari and emoji are not covered.
- **Tests.**
  - Format 4 is tested on the bundled font.
  - Format 12 is tested on Segoe UI Emoji, when that font is present.
  - The error or warning path is tested per OS in tests/unit.nim.
- README and TROUBLESHOOTING document the limit (ASCII only).
- The batch caption step learns about this per file, because the transcript exists only after transcription. Validation cannot know the script in advance.

### WR-05: `caption burn` lets an `OSError` or `IOError` from font staging escape

**Files modified:** `src/cmds/caption.nim`
**Commit:** 92b2bcee
**Applied fix:** `runCaptionBurn` now catches `ValueError, OSError, IOError` and prints one `Error!` line.

### WR-06: Release `ffmpeg-hc` bundles whisper.cpp, including the CUDA runtime link on Linux

**Files modified:** `README.md`, `TROUBLESHOOTING.md`
**Commit:** ec59f422
**Applied fix: mitigated only; the root cause is still OPEN.**
- Removing whisper and CUDA from ffmpeg-hc needs a second FFmpeg configure for the CLI. The caller ruled that structural change out.
- Validation now catches the symptom. The WR-01 probe runs the binary, and the IN-02 hint turns the Linux loader error ("error while loading shared libraries: libcudart.so.12 ...") into one `brand` problem before any file is edited.
- README (release files) and TROUBLESHOOTING (new problem "ffmpeg-hc (<path>): could not run -filters") document the dependency and three workarounds:
  - install the CUDA 12 runtime and libgomp;
  - build from source without `ENABLE_CUDA`;
  - set `HONEYCLIP_BRAND_FFMPEG`.
- The reviewer's fallback, a CI `ldd ffmpeg-hc` step that fails on `libcu*`, was not added. It would make every Linux release job fail until the configure split lands.
- Not verified on Linux: this machine has no Linux build. The docs describe the review's analysis of `whisper.pc` and the CI `ENABLE_CUDA=1`.

### IN-01: The `.webm` outputFormat with a leading dot gives wrong brand needs

**Files modified:** `src/exportkinds.nim`, `src/batch/validate.nim`, `tests/batch/t_validate.nim`
**Commit:** 464e84c9
**Applied fix:**
- `normContainer` is now exported, and `brandNeeds` and `checkOutputs` use it.
- `.webm`, ` .WEBM ` and `webm` all ask for VP9/Opus with ext `.webm`.
- A missing VP9 encoder is reported once, not again per file.

### IN-02: A timed-out override probe is reported as "exit 124"

**Files modified:** `src/batch/exec.nim`, `src/batch/validate.nim`, `tests/batch/t_exec.nim`, `tests/batch/t_validate.nim`
**Commit:** 57eb227c (the "only probe with brand steps" half landed in 634a8cdc)
**Applied fix:**
- A timeout now reads `-filters timed out after 15s and was stopped`.
- Other failures use `failureText()`.
- `failureText()` now ends with a likely start-up cause from the new `startFailureHint()`:
  - 0xC0000135: missing DLL;
  - 0xC0000139: wrong-version DLL;
  - 0xC000007B: wrong-platform image;
  - Linux: "error while loading shared libraries", or exec format error.
- The hint also reaches the per-file brand step and `caption burn` errors.

### IN-04: `burnCaptionsCaptured` and `burnCaptions` still default to `ffmpegBin()`

**Files modified:** `src/render/captions.nim`, `tests/unit.nim`
**Commit:** 2980b12a
**Applied fix:**
- `ffmpegPath` is now a required parameter on both procs.
- The only test caller passes `ffmpegBin()` explicitly. `caption burn` already passed `bundledFfmpegBin()`.

### IN-06: `t_brandffmpeg` runs `removeDir(appDir / "build")` unguarded

**Files modified:** `tests/batch/t_brandffmpeg.nim`
**Commit:** 8fa1373a
**Applied fix:**
- The test deletes only the files it created, and removes `build/bin` and `build` only when they are empty.
- It also refuses to run (quit 1) unless its binary sits in `tests/batch`.

### IN-07: The no-binary message says "brand steps" when it comes from `caption burn`

**Files modified:** `src/util/exe.nim`, `src/cmds/caption.nim`, `TROUBLESHOOTING.md`
**Commit:** 71d909f0
**Applied fix:**
- New `NoCaptionBurnFfmpegMsg`: "caption burn needs ffmpeg-hc beside honeyclip (run nimble make) or HONEYCLIP_BRAND_FFMPEG".
- Batch keeps `NoBrandFfmpegMsg`.

### IN-09: `buildDrawtextFilter`'s escaping is broken, and the function looks dead

**Files modified:** `src/render/captions.nim`, `tests/unit.nim`
**Commit:** e37d4c67
**Applied fix:**
- Removed rather than fixed. `captions.buildDrawtextFilter` and `escapeDrawtextText` had no src callers, and drawtext is not in the filter whitelist.
- Their 3 unit tests are gone too, so unit.nim went from 448 to 445 tests.
- `previews.nim` has its own, separate `buildDrawtextFilter(rank, ...)`, which is unaffected.

## Left Open (not in the caller's scope)

### IN-03: The override is returned unchecked, so on Windows a bare or relative name searches the CWD

**File:** `src/util/exe.nim:56-57`
**Reason:** Not in the caller's selection. The value is user-set, so the risk is low.
- The new probe does make a bad value visible at validation time.
- Requiring `isAbsolute` would change documented `HONEYCLIP_BRAND_FFMPEG` behaviour. That is a decision for the user.

### IN-05: The font hash check is cached per path and done before the copy (TOCTOU)

**File:** `src/render/bundledfont.nim:14`, `:39-46`, `src/render/captions.nim:378`
**Reason:** Not in the caller's selection. Exploiting it needs local write access beside the binary.
- The fix means restructuring staging to hash the bytes it writes.

### IN-08: A batch timeout orphans the caption burn's `ffmpeg-hc` grandchild

**File:** `src/batch/brandsteps.nim:157-163`, `src/render/captions.nim`
**Reason:** Not in the caller's selection, and it predates Phase 30.
- A real fix needs process-tree kill (a Job Object on Windows, a process group on POSIX) or a `caption burn --timeout` plumbed through.
- That is a design change, not a review fix.

## Observation (not a finding)

When honeyclip runs `ffmpeg-hc.exe` with the repo root as cwd, Windows finds the MinGW DLLs through the current directory.
- That is why the `build/bin` copy appeared to work in local runs.
- The same search order means a DLL planted in the user's cwd could be loaded by ffmpeg-hc.
- honeyclip's own `hardenDllSearch` covers only its own process.
- Worth a look in a later phase.

## Verification

Each fix was checked when it was committed, by compiling and running the affected suite with `bash tests/run_nim_test.sh`, or with `nim check` for caption.nim. After all the fixes, on Windows:

- **`nimble make`:** printed the usual spurious "Failed to execute task" line. honeyclip.exe mtime went from 12:51:04 to 14:13:18, and the log ends with "Copied ffmpeg-hc.exe next to honeyclip". Log: `build/make-30-review-fix.log`.
- **t_validate:** `RUN_NIM_TEST: rc=0 ok=49 failed=0`
- **t_brandffmpeg:** `rc=0 ok=7 failed=0`
- **t_bundledfont:** `rc=0 ok=9 failed=0`
- **tests/unit.nim:** `rc=0 ok=445 failed=0`. That is 448 minus the 3 drawtext tests removed in IN-09, and includes the new WR-04 test.
- **t_exec** (run for IN-02): `rc=0 ok=13 failed=0`
- **`python tests/test_batch.py`, full:** `Ran 88 tests in 283.047s, OK`, with no skips. Log: `build/e2e-30-review-fix-full.log`. The GOLDEN lines are identical to 30-08 and 30-12:
  ```
  GOLDEN caption-burn ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000
  GOLDEN join ssim=0.99994 psnr=69.55 dframes=0 ddur_v=0.0333 ddur_a=0.0230
  GOLDEN watermark ssim=0.99912 psnr=51.51 dframes=0 ddur_v=0.0000 ddur_a=0.0000
  GOLDEN batch-captions ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000
  ```
- **CLI with the new binary:**
  - a watermark `--check` prints `Brand: ...\ffmpeg-hc.exe runs, filters OK (...)` and exits 0;
  - a junk override, a missing override and a DLL-less copy each give one `brand:` problem and exit 2.

Needs human verification:
- **WR-04 on Linux and macOS** (the error and warning paths). Only Windows was run here, which takes the warning path.
- **WR-06 on a Linux release machine.** The docs describe a loader failure that was not reproduced here.

---

_Fixed: 2026-12-16T21:30:00Z_
_Fixer: Claude (gsd-code-fixer)_
_Iteration: 1_
