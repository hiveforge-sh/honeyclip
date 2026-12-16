---
phase: 30-brand-steps-off-external-ffmpeg
reviewed: 2026-12-16T20:37:59Z
depth: standard
files_reviewed: 22
files_reviewed_list:
  - src/util/exe.nim
  - src/batch/validate.nim
  - src/batch/runner.nim
  - src/batch/brandsteps.nim
  - src/cmds/batch.nim
  - src/cmds/caption.nim
  - src/render/captions.nim
  - src/render/bundledfont.nim
  - src/analyze/faces.nim
  - src/ffmpeg.nim
  - src/util/videocodec.nim
  - honeyclip.nimble
  - nim.cfg
  - patches/ffmpeg.patch
  - .github/workflows/build.yml
  - .gitattributes
  - tests/batch/t_brandffmpeg.nim
  - tests/batch/t_bundledfont.nim
  - tests/batch/t_runner.nim
  - tests/batch_e2e/harness.py
  - tests/batch_e2e/test_brand_noffmpeg.py
  - tests/ml/t_face_fps_gate.nim
findings:
  critical: 0
  warning: 6
  info: 9
  total: 15
status: issues_found
---

# Phase 30: Code Review Report

**Reviewed:** 2026-12-16T20:37:59Z
**Depth:** standard
**Files Reviewed:** 22
**Status:** issues_found

## Summary

The review covers the non-.planning changes in `bfc85a73..HEAD` (Phase 30, Path B: a curated `ffmpeg-hc` used only by brand steps and `caption burn`).

Things checked and found correct:

- **D-02 isolation holds.** `ffmpegBin()`, `besideApp("ffmpeg")` and `ffprobeBin()` are unchanged. `--progs-suffix=-hc` means no plain `ffmpeg` lands in `build/bin`, so no non-brand command's ffmpeg resolution changed. `bundledFfmpegBin()` is called only from `runner.nim:218`, `validate.nim:107` and `caption.nim:261`.
- **The filter-path quoting is correct.** I traced `quoteFilterValue` through both FFmpeg parse levels (graph-level `av_get_token`, then option-level `av_opt_set_from_string`):
  - `C:\Users\O'Brien\x.ass` becomes `'C\:\\Users\\O\'\''Brien\\x.ass'`. The graph level reduces that to `C\:\\Users\\O\'Brien\\x.ass`, and the option level to the original path.
  - Drive colons, backslashes, `,` `;` `[` `]` inside the quotes are all safe.
- **The `-filters` parser works on real output.** I checked it against the real FFmpeg 8 output of the built `ffmpeg-hc.exe`: 2-column flags (` TS overlay  VV->V`), legend lines rejected, `|->A` and `N->N` rows accepted.
- **Cross-build target and host are handled.** `assArgs` and `fixZlibInstall` use `crossWindows or defined(windows)`. Linux strip is skipped for the Windows target. The mingw `-posix` variant is used throughout, matching the CI DLL search path.
- **`ffmpeg-hc` has the filters the ffmpeg CLI selects.** It ships `transpose`, `hflip`, `vflip`, `rotate`, `crop` and `trim`, so autorotate on intro/outro clips works.
- **The face fps gate (D-03) is a constant, independent of filter availability.**

There are no Critical findings. The main concerns:

- validation says "filters OK" without ever running the `ffmpeg-hc` it will use;
- on POSIX the resolver prefers `ffmpeg-hc.exe`;
- the override probe only checks filters;
- on Linux, captions in non-Latin scripts silently lose their glyphs (the "silent blank burn" D-04 forbids).

## Warnings

### WR-01: `batch --check` reports "Brand: filters OK" without running `ffmpeg-hc`, so a broken or stale `ffmpeg-hc` is found only per file

**File:** `src/batch/validate.nim:103-122`, `src/batch/validate.nim:316-329`, `src/cmds/batch.nim:213-216`
**Issue:** Capabilities come from the in-process libraries (`probeBrandCaps`). The real `ffmpeg-hc` is only checked for existence (`ctx.brandBin == ""`); only the `HONEYCLIP_BRAND_FFMPEG` override is executed. Three real cases pass validation, then fail on every file after the edit has already run:
- **Windows `build/bin` fallback.** `bundledFfmpegBin()` falls back to `<app>/build/bin/ffmpeg-hc.exe`, but the MinGW runtime DLLs are copied only beside `honeyclip.exe`. The Windows loader searches the exe's own directory (`build/bin`), not honeyclip's, so this copy exits 127 / 0xC0000135 unless the MinGW bin is on PATH. The doc comment in `exe.nim:52` acknowledges the DLL location, but the fallback is still offered.
- **Stale binary.** An `ffmpeg-hc` left from an older build (e.g. before libass) passes, because the in-process libraries are new.
- **Missing release DLLs.** A release user who did not download the `hc-dlls/*.dll` assets passes too.

Also, `batch --check` prints `[batch] Brand: filters OK (...)`, which claims more than was verified.
**Fix:** Probe whichever binary `bundledFfmpegBin()` returns, not just the override, reusing the existing code path:
```nim
let brandExe = result.brandBin
if brandExe != "":
  let (output, code) = runCaptured(brandExe, @["-hide_banner", "-filters"],
                                   timeoutMs = OverrideProbeTimeoutMs)
  if code != 0:
    result.brandBinErr = "could not run " & brandExe & " -filters (exit " & $code & ")"
  else:
    result.brandBinFilters = parseFilterList(output)
```
Do this only when `hasBrandSteps` (or lazily from `validateBrand`), then check `neededFilters` against the result, as is already done for the override. Consider dropping the `build/bin` fallback on Windows, or copying the DLLs there too.

### WR-02: `bundledFfmpegBin()` prefers `ffmpeg-hc.exe` on Linux and macOS

**File:** `src/util/exe.nim:58-61`
**Issue:** The candidate order is `["ffmpeg-hc.exe", "ffmpeg-hc"]` on every OS. On a Linux dev machine that ran both `nimble make` and the cross `nimble windows` task, both files sit in the repo root: the cross task copies `ffmpeg-hc.exe` there via `copyBrandFfmpeg(windowsTarget = true)`, and `.gitignore` lists both. The resolver then returns the PE binary, and every watermark, join and caption burn fails with an exec-format error (exit 127). Validation does not run it (WR-01), so `--check` says OK. On Windows the reverse can happen: an extensionless `ffmpeg-hc` (a non-executable) is accepted and passed to `CreateProcess`.
**Fix:**
```nim
const HcName = when defined(windows): "ffmpeg-hc.exe" else: "ffmpeg-hc"
for dir in [appDir, appDir / "build" / "bin"]:
  if fileExists(dir / HcName): return dir / HcName
```

### WR-03: `HONEYCLIP_BRAND_FFMPEG` is checked only for filters; decoders and encoders are still taken from the in-process build

**File:** `src/batch/validate.nim:319-329`
**Issue:** When the override is set, the encoder needs (`libx264`, `aac`, `libvpx-vp9`, `libopus`) and decoder needs (`png`, `mjpeg`) from `brandNeeds` are still judged against `ctx.caps`, which comes from the in-process libraries. The override "may be any ffmpeg", as the comment at line 109 says. An override without libx264 (e.g. an LGPL distro build) or without libvpx therefore validates cleanly, then fails on every file after the edit.
**Fix:** Also probe `-encoders` and `-decoders` on the override (same `runCaptured` pattern; the rows have the same shape as `-filters`, with a 6-char flag column). When the override is in use, judge the encoder and decoder `brandNeeds` against those lists, not `ctx.caps`.

### WR-04: On Linux, non-Latin captions now burn with missing glyphs and no error

**File:** `src/render/captions.nim:463-467`, `honeyclip.nimble` `assArgs` (`--disable-require-system-font-provider` on Linux)
**Issue:** On Linux, libass in `ffmpeg-hc` has no font provider (no fontconfig). The only font it can use is the staged Liberation Sans Bold, which covers Latin, Greek and Cyrillic only. Whisper transcripts in Japanese, Chinese, Korean, Arabic, Hebrew, Hindi or Thai now burn with blank or missing glyphs, exit 0 and give no warning. The old external path used the system ffmpeg's fontconfig fallback. On Windows and macOS, DirectWrite and Core Text still give fallback, so the behaviour now differs by OS. D-04 says "never a silent blank burn".
**Fix:** At minimum, detect it. Before the burn, check the caption text's code points against the font's cmap (FreeType is already linked, `FT_Get_Char_Index`), and fail or warn naming the unsupported script and suggesting `--font` / `brand.captionStyle.fontPath`. Document the limitation in README and TROUBLESHOOTING either way.

### WR-05: `caption burn` lets an `OSError` or `IOError` from staging the bundled font escape as a traceback

**File:** `src/cmds/caption.nim:266-269`, `src/render/captions.nim:463-477`
**Issue:** `prepareCaptionFilter` now stages a font on every burn (before Phase 30, only with `--font`). `stageCaptionFont` calls `createDir` and `copyFile`, and `writeFile` follows. Any of them can raise `OSError` or `IOError`: temp dir full or unwritable, antivirus lock on Windows. `runCaptionBurn` catches only `ValueError`, so the batch caption step reports an unhandled-exception traceback instead of one `Error!` line (contrast WR-10/WR-11 conventions).
**Fix:**
```nim
try:
  burned = burnCaptionsCaptured(inputPath, outputPath, captions, config, brandFfmpeg)
except ValueError, OSError, IOError:
  error getCurrentExceptionMsg()
```

### WR-06: Release `ffmpeg-hc` bundles whisper.cpp, including the CUDA runtime link on Linux

**File:** `honeyclip.nimble:1326-1330` (filter list includes `whisper` when enabled), `.github/workflows/build.yml` Linux jobs (`ENABLE_CUDA=1`)
**Issue:** `ffmpeg-hc` is built from the same configure as the libraries, so it includes the `whisper` filter and, on the Linux CI jobs, links `-lcudart -lcublas -lcublasLt -lcuda` through `whisper.pc`. Brand steps never use whisper; transcription runs in-process in honeyclip. The brand-only binary therefore picks up a hard dependency on the CUDA runtime `.so` files and libgomp, and fails to start (exit 127, "error while loading shared libraries") on any Linux machine without CUDA 12 libraries. The comparison point is `caption burn`, which needs nothing GPU-related.
- This matches the honeyclip binary's existing dependency, but it makes the release's brand path fail for the same users.
- WR-01 means validation would not catch it.

**Fix:** Configure `ffmpeg-hc` without the whisper filter and its `--enable-whisper` external, for example with a second `--disable-filter=whisper` in a dedicated program build. If that is too costly, at least add a CI step that runs `ldd ffmpeg-hc` and fails on `libcu*`.

## Info

### IN-01: The `.webm` outputFormat with a leading dot gives wrong brand needs and a `..webm` message

**File:** `src/batch/validate.nim:229-236`, `src/batch/validate.nim:381-382`
**Issue:** `outputFormat = ".webm"` is valid (`normContainer` strips the dot, and `validate.nim:186-191` accepts it). But `brandNeeds` compares the raw lowered string to `"webm"`, so it asks for `libx264`/`aac` with ext `"." & ".webm"` = `"..webm"`. `checkOutputs` makes the same raw comparison. VP9 and Opus are still checked through the `checkOutputs` branch, so the effect is a wrong need list and odd text.
**Fix:** Normalise first: `let fmt = tmpl.outputFormat.strip().toLowerAscii().strip(chars = {'.'}, trailing = false)` (or export `normContainer`) in both places.

### IN-02: A timed-out override probe is reported as "exit 124"

**File:** `src/batch/validate.nim:115-117`
**Issue:** On timeout, `runCaptured` returns `TimedOutCode` (124) and appends a "timed out" line. The message drops that line and says only `(exit 124)`. The probe also runs on every `batch` invocation when the env var is set, even for templates with no brand steps, whose result is then ignored.
**Fix:** Use `failureText(output, code)` / `errorTail(output)` in the message, and probe only when `hasBrandSteps`.

### IN-03: The override is returned unchecked, so on Windows a bare or relative name searches the CWD

**File:** `src/util/exe.nim:56-57`
**Issue:** `HONEYCLIP_BRAND_FFMPEG=ffmpeg` is passed to `startProcess`, which on Windows calls `CreateProcess` with a NULL application name. That searches the current directory first, which is exactly what this module's header comment exists to prevent. The value is user-set, so the risk is low, but the protection `findExeOnPath` gives elsewhere is lost.
**Fix:** Require `isAbsolute(envBin)`, or resolve relative values with `absolutePath` and refuse bare names, with a clear message.

### IN-04: `burnCaptionsCaptured` and `burnCaptions` still default to `ffmpegBin()`

**File:** `src/render/captions.nim:499-500`, `src/render/captions.nim:520`
**Issue:** 30-07 kept the default for a unit test. Any future caller that omits the argument silently burns with the PATH ffmpeg, against D-02.
**Fix:** Make `ffmpegPath` a required parameter and pass `ffmpegBin()` explicitly in `tests/unit.nim`.

### IN-05: The font hash check is cached per path and done before the copy (TOCTOU)

**File:** `src/render/bundledfont.nim:14`, `src/render/bundledfont.nim:39-46`, `src/render/captions.nim:378`
**Issue:** The hash is verified, then `stageCaptionFont` copies the file later; `verified[p]` also skips re-hashing for the life of the process. A file swapped between check and copy is fed to libass unchecked. The risk is low (local attacker with write access beside the binary).
**Fix:** Hash the staged copy in `fontsDir` (or read the bytes once, hash them, and write those same bytes).

### IN-06: `t_brandffmpeg` runs `removeDir(appDir / "build")` unguarded

**File:** `tests/batch/t_brandffmpeg.nim:18-21`
**Issue:** `removeFakes` deletes the whole `build/` beside the test binary in setup and teardown. That is harmless today, because the binary lands in `tests/batch/`. If the test is ever compiled with `--outdir:.` or `-o:` into the repo root, it would delete the FFmpeg build tree (1-2 h to rebuild) and the real `ffmpeg-hc.exe`.
**Fix:** Delete only the files the test created (`buildBinPath`, and `buildBinDir` when empty), or assert `appDir.lastPathPart == "batch"` before deleting.

### IN-07: The no-binary message says "brand steps" when it comes from `caption burn`

**File:** `src/util/exe.nim:44-45`, `src/cmds/caption.nim:262-263`
**Issue:** `honeyclip caption burn` without `ffmpeg-hc` prints "brand steps need ffmpeg-hc ...", which is confusing outside batch.
**Fix:** Use "brand steps and caption burn need ffmpeg-hc ..." or a separate constant.

### IN-08: A batch timeout orphans the caption burn's `ffmpeg-hc` grandchild (pre-existing, now on the brand path)

**File:** `src/batch/brandsteps.nim:157-163`, `src/render/captions.nim:514`
**Issue:** The batch caption step times out the `honeyclip caption burn` child. `p.kill()` does not reach that child's own `ffmpeg-hc` (started with no timeout), which keeps encoding into `tmp`, holding the file open on Windows so `cleanTmp` fails silently. The ASS temp file and its `.fonts` dir also leak.
**Fix:** Pass the remaining timeout down (`caption burn --timeout`), or kill the process tree (Job Object on Windows, process group on POSIX).

### IN-09: `buildDrawtextFilter`'s `text='...'` escaping is still broken for apostrophes, and the function looks dead

**File:** `src/render/captions.nim:384-390`, `src/render/captions.nim:432`
**Issue:** `escapeDrawtextText` writes `\'` inside a single-quoted graph value. At the graph level a backslash is not special inside quotes, so `don't` ends the quote early: the same bug `quoteFilterValue` fixed for paths. `drawtext` is not in the filter whitelist, and `captions.buildDrawtextFilter` has no src callers.
**Fix:** Delete it, or build the value with the same `'\''` scheme as `quoteFilterValue`.

---

_Reviewed: 2026-12-16T20:37:59Z_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
