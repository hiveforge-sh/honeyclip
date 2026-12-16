---
phase: 30-brand-steps-off-external-ffmpeg
plan: 01
subsystem: build
tags: [ffmpeg, libass, zlib, freetype, harfbuzz, fribidi, swscale, golden-tests]
requires: []
provides:
  - in-tree FFmpeg with overlay, colorchannelmixer, concat, fps, setsar, ass filters, PNG decoder (zlib), libass over FreeType + HarfBuzz + FriBidi (no fontconfig)
  - build/bin/ffmpeg-hc(.exe) via --progs-suffix=-hc
  - tests/batch/t_brand_filters.nim (Wave 0, green)
  - tests/batch_e2e/golden.py with calibrated THRESHOLDS; calibrate_goldens.py
  - user decisions: Path B, license L2
affects: [30-07, 30-08, 30-09, 30-10, 30-11, 30-12, 30-13, 30-14, 30-03]
tech-stack:
  added: [zlib 1.3.2, FreeType 2.15.0, FriBidi 1.0.18, HarfBuzz 15.2.0, libass 0.17.5]
  patterns: [per-package meson args, HONEYCLIP_FF_DEPS_ONLY stop switch, quoteFilterValue for filtergraph values]
key-files:
  created:
    - tests/batch/t_brand_filters.nim
    - tests/batch_e2e/golden.py
    - tests/batch_e2e/calibrate_goldens.py
  modified:
    - honeyclip.nimble
    - nim.cfg
    - src/ffmpeg.nim
    - src/render/captions.nim
decisions:
  - "Brand path: path-b (curated ffmpeg-hc CLI)"
  - "License: L2 (remove the x264/x265 relabel, --enable-gpl; rebuild in 30-12)"
  - "Path A reference switch: n/a (Path B chosen)"
  - "Windows native FFmpeg is configured with --disable-inline-asm (swscale MMXEXT inline asm produced garbage under MinGW GCC 11.1)"
metrics:
  duration: "about 1 h 20 min (2026-12-16 15:48Z to about 17:08Z), plus checkpoint wait"
  completed: 2026-12-16
---

# Phase 30 Plan 01: Brand build spike Summary

The in-tree FFmpeg 8.0.1 now carries every brand component: the overlay, colorchannelmixer, concat, fps, setsar and ass filters, the PNG decoder through zlib, and libass 0.17.5 over FreeType, HarfBuzz and FriBidi with no fontconfig. honeyclip.exe links them, and the build also emits `ffmpeg-hc.exe`. Two bugs found on the way were fixed: apostrophe quoting in filter paths, and a Windows swscale miscompile. Golden SSIM thresholds were calibrated from measured runs. The user chose Path B and license L2.

## Decisions

Answers from the user at the Task 4 checkpoint (2026-12-16), recorded word for word:

- **Brand path:** `path-b` ("Path B: ffmpeg-hc")
- **License option:** `L2` ("L2: honest GPL build")
- **Path A reference switch:** n/a (Path B). The user answered "Keep switch", but that question applies to Path A only.

Consequences:
- 30-07 and 30-08 run. 30-09, 30-10 and 30-11 are skipped and get `status: skipped` SUMMARYs.
- 30-12 removes the x264/x265 relabel from `patches/ffmpeg.patch` and rebuilds with `--enable-gpl`. That rebuild was not done here.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 | Wave 0 test, golden helpers, calibration CLI | 0b28e18f |
| fix | Quote filter path values that contain an apostrophe | 00f561a3 |
| 2 | Build recipe, FFmpeg rebuild, link line | aa306037 |
| fix | `--disable-inline-asm` in the Windows-native FFmpeg configure | 05297632 |
| 3 | Calibrated golden thresholds | 0c3d1936 |
| 4 | Decision checkpoint (answers above) | this SUMMARY commit |

## Evidence

### Wave 0 red state (before the rebuild)
`RUN_NIM_TEST: rc=1 ok=15 failed=10`:
- Missing filters: overlay, colorchannelmixer, concat, fps, setsar, ass.
- Missing png decoder.
- All three graphs failed. Watermark and join returned -22; the ASS graph failed with "No such filter: 'ass'".

### Build
- **GATE A.** The diff showed the five Packages, the mesonBuild refactor (dav1d's `-Denable_*` options moved into its Package, `--wrap-mode=nodownload`), the filters line, and the swap from `--disable-programs` to `--disable-ffplay --disable-ffprobe --progs-suffix=-hc`.
- **Deps-only stage** (`HONEYCLIP_FF_DEPS_ONLY=1`) passed in about 9 min:
  - zlib's `libzs.a` was renamed to `libz.a`, and no shared zlib is present.
  - libass installed through libtool without the Pitfall 11 fallback, with `CONFIG_DIRECTWRITE 1` and `CONFIG_ASM 1`.
  - HarfBuzz needs no libstdc++. Checked with nm: its undefined symbols are only C runtime and libm. A7 holds.
- **GATE B.** `pkg-config --static --libs libass zlib` returned `-LC:/Users/Preston/git/honeyclip/build/lib -lass -lgdi32 -lharfbuzz -lm -lfribidi -lfreetype -lz`.
- **FreeType provenance.**
  - `gpg --verify` reported "Good signature from Werner Lemberg <wl@gnu.org>", key fingerprint E306 7470 7856 409F F194 8010 BE6C 3AAC 63AD 8E3F.
  - keys.openpgp.org returned no data, so the key came from keyserver.ubuntu.com. The key is not web-of-trust certified.
  - The tarball sha256 matches the pin.
- **nim.cfg** now has `--passL:"-lass -lharfbuzz -lfribidi -lfreetype -lz"`, plus `-lgdi32` on Windows and `-framework CoreText` on macOS.
- **GATE C.** Signature recorded, nim.cfg edited.
- **Full rebuild 1:** 1085 s (about 18 min). The library-archive fallback fired as usual. The ffmpeg-hc program linked without any Pitfall 10 fix.
- **Full rebuild 2** (inline-asm fix): 643 s.
- **GATE D greps:**
  - filter_list.c holds all 6 brand filters.
  - config.h has LIBASS and ZLIB on (2 matches), and config_components.h has the PNG decoder on (1).
  - **The plan's verify grep has a bug.** `ff_vf_(overlay|...|ass),` counts only 5, because concat is registered as `ff_avf_concat`. Use `ff_a?vf_(...)`, which counts 6.
- **GATE E.** `nimble make` took 150-240 s. honeyclip.exe has a new mtime, and `--version` prints 29.5.0.
- **Wave 0 green:** `RUN_NIM_TEST: rc=0 ok=25 failed=0`. tests/unit.nim also passed: rc=0, 447 OK.

### Sizes and DLL imports
- **honeyclip.exe:** 116,007,943 bytes before, 121,022,984 after (+5.0 MB).
- **build/bin/ffmpeg-hc.exe:** 37,527,054 bytes.
- **DLL imports of ffmpeg-hc.exe:** libgcc_s_seh-1.dll, libgomp-1.dll, libstdc++-6.dll and libwinpthread-1.dll, plus Windows system DLLs (ADVAPI32, bcrypt, GDI32, KERNEL32, msvcrt, PSAPI, SHELL32, USER32).
- **libgomp-1.dll also imports libdl.dll.** Pitfall 8's list misses it.
- **Startup:**
  - From build/bin alone, with a neutral working directory and PATH set to System32 only, it fails with rc=127.
  - Copied together with the 5 MinGW DLLs (2.88 MB, all already beside honeyclip.exe), it starts with rc=0.
  - 30-08's copy step must ship all 5 DLLs, or place ffmpeg-hc beside honeyclip.exe.
- **`-filters`** lists overlay, ass, concat, colorchannelmixer, fps and setsar.
- **`-L`** prints "GNU Lesser General Public License ... either version 3". config.h has `CONFIG_GPL 0` and `FFMPEG_LICENSE "LGPL version 3 or later"`. L2 in 30-12 fixes this.

### Calibration
Reference: gyan.dev 9.0 full. Candidate: ffmpeg-hc 8.0.1 after the swscale fix. Run with `--repeat 2`; the log is at `build/calibrate-30.log`.

```
CAL watermark       ref-new  ssim=0.99912 psnr=51.51 dframes=0 ddur_v=0.0000 ddur_a=0.0000
CAL join            ref-new  ssim=0.99994 psnr=69.55 dframes=0 ddur_v=0.0333 ddur_a=0.0230
CAL caption-font    ref-new  ssim=1.00000 psnr=inf   dframes=0 ddur_v=0.0000 ddur_a=0.0000
CAL caption-default ref-new  ssim=1.00000 psnr=inf   dframes=0 ddur_v=0.0000 ddur_a=0.0000
CAL <all scenarios> ref-ref1 ssim=1.00000 psnr=inf   dframes=0 ddur_v=0.0000 ddur_a=0.0000
CAL <all scenarios> ref-ref2 ssim=1.00000 psnr=inf   dframes=0 ddur_v=0.0000 ddur_a=0.0000
```

- **THRESHOLDS:** watermark 0.9891, join 0.9899, caption 0.99. Each is the minimum measured ref-vs-new SSIM minus 0.01, inside the 0.95 floor and 0.995 cap.
- **The captions really burn.** SSIM against the unbranded source is 0.87, and the explicit-font output differs from the default-font output. Both builds render the same pixels.
- **The caption-default scenario is informational only (D-04).**
- **Join durations sit at the rule limits.**
  - ffmpeg-hc's video is 4.0333 s against 4.0000 s for the reference, exactly 1/fps.
  - Its audio has one extra AAC frame: 0.0230 s against a 0.0232 s limit.
  - The rules hold and were not widened, but they have no margin left. A different reference ffmpeg on CI may cross them.
- **Banner line:** brand passes currently honour HONEYCLIP_FFMPEG; the 30-04 contract is not live yet (`batch --check` rc=2).
- **First calibration run, before the swscale fix (discarded):** watermark SSIM 0.674 and join 0.895, with green, striped frames. That is what exposed deviation 2 below.

## Deviations from Plan

### Auto-fixed Issues

**1. [Rule 1 - Bug] Apostrophe in an ASS or font path broke the filter string** (commit 00f561a3)
- **Found during:** Task 2, when t_brand_filters' ASS test failed after the rebuild with "fopen failed".
- **Issue:** `escapeFilterPath` put `\'` inside a single-quoted value. At the filtergraph level a quote cannot appear inside `'...'`, so the quote closed early and `:fontsdir=...` became part of the file name. The external ffmpeg CLI uses the same parser, so `caption burn` on such paths was already broken before Phase 30.
- **Fix:** the new `quoteFilterValue` writes each quote in the escaped value as `'\''`. `buildASSFilter` and `buildDrawtextFilter` use it. The output shape and `escapeFilterPath` are unchanged, and unit.nim stays green.
- **Files:** src/render/captions.nim

**2. [Rule 1 - Bug] Windows-native libswscale produced garbage for every scaled or chroma-resampled frame** (commit 05297632)
- **Found during:** Task 3, in the first calibration run.
- **Issue:** with `--disable-x86asm`, inline asm stayed on. swscale's MMXEXT inline path then broke under MinGW GCC 11.1 for scale=320:180, rgb24 to yuv420p and yuv444p to yuv420p: luma and chroma differed from the reference by up to 253. `-cpuflags mmx` gave correct output; `mmx+mmxext` did not.
- **Fix:** `--disable-inline-asm` in the Windows-native makeff configure only. The same conversions now match the reference within 1-2 levels. Linux, macOS and makeffwin are unchanged.
- **Impact beyond Phase 30:** honeyclip.exe links this libswscale. `render/video.nim` (sws_getCachedContext) and the scale filters in `analyze/faces.nim`, `analyze/motion.nim` and `render/proxy.nim` likely produced wrong scaled frames on Windows before this fix; that was not tested directly. Windows face and motion results may shift, and 30-03's regression tests should show it.
- **Files:** honeyclip.nimble

**3. [Plan bug] Verify grep pattern.** The plan's `ff_vf_` pattern undercounts by one, because concat is `ff_avf_concat`. Use `ff_a?vf_`. No code changed.

**4. [Note] Single mesonBuild call site.** The plan expected a native and a crossWindows call site, but `ffmpegSetup` serves both through one call. That call was updated.

## Known Stubs
None.

## Threat Flags
None beyond the plan's threat register.
- T-30-01: every pin was checked by checkHash, the FreeType signature was verified, and meson runs with `--wrap-mode=nodownload`.
- T-30-03: the build emits `ffmpeg-hc` only, never a plain `ffmpeg`.

## Leftovers
- **`C:\Users\Preston\git\honeyclip-backup-pre30\` (645 MB):** the pre-rebuild `build/lib`, `build/include`, honeyclip.exe, and the old config.h, config_components.h and filter_list.c. To restore, copy `lib` and `include` back into `build\`, then run `nimble make`. Kept on purpose.
- **`C:\Users\Preston\hc-ffhc-cal\`:**
  - `bin\` holds ffmpeg-hc.exe with its 5 DLLs, used for calibration.
  - `out2\` holds the calibration outputs that were used.
  - `out\` and the loose .png, .yuv, .rgb and t_*.mp4 files are from the broken first run. They can be deleted; a safety check blocked the automated cleanup.
- **Logs:** `build\makeff-30-deps.log`, `build\makeff-30.log`, `build\makeff-30b.log`, `build\make-30.log`, `build\make-30b.log`, `build\make-30c.log` and `build\calibrate-30.log`.
- **`~/.gnupg`** was created, with Werner Lemberg's FreeType key imported.

## Self-Check: PASSED
- All five task commits exist (0b28e18f, 00f561a3, aa306037, 05297632, 0c3d1936).
- These files exist: tests/batch/t_brand_filters.nim, tests/batch_e2e/golden.py, tests/batch_e2e/calibrate_goldens.py, build/bin/ffmpeg-hc.exe, build/lib/libz.a and build/lib/libass.a.
