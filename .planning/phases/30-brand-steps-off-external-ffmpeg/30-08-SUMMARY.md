---
phase: 30-brand-steps-off-external-ffmpeg
plan: 08
branch: B
chosen_path: B
subsystem: build
tags: [brand, ffmpeg-hc, release, validation, D-02, BRAND-05, BRAND-06, BRAND-07]
requires: [30-01, 30-05, 30-06, 30-07]
provides:
  - copyBrandFfmpeg(windowsTarget) in honeyclip.nimble (task make on every OS, task windows)
  - native Windows nimble make copies the 5 MinGW runtime DLLs ffmpeg-hc.exe needs
  - release assets ffmpeg-hc-<os>-<arch> and, for Windows, ffmpeg-hc-windows-amd64.exe plus its MinGW runtime DLLs
  - ValidateCtx.brandBin / brandOverride / brandOverrideFilters / brandOverrideErr and parseFilterList()
affects: [30-12, 30-13, 30-14]
tech-stack:
  added: []
  patterns: [recursive PE import walk to collect runtime DLLs in CI, one-time -filters probe of a user-named override]
key-files:
  created: []
  modified:
    - honeyclip.nimble
    - .gitignore
    - .github/workflows/build.yml
    - src/batch/validate.nim
    - tests/batch/t_validate.nim
decisions:
  - "Windows release ships the MinGW runtime DLLs beside ffmpeg-hc.exe (no -static rebuild): no FFmpeg configure change before the 30-12 L2 rebuild"
  - "Native Windows nimble make copies libgcc_s_seh-1, libgomp-1, libstdc++-6, libwinpthread-1 and libdl from the gcc that built it, skipping identical copies"
  - "macOS ffmpeg-hc is not stripped again (FFmpeg's install already strips it); Linux gets strip -s"
  - "A missing ffmpeg-hc is reported under field 'brand'; override filter gaps under the step's field (brand.watermark, brand.introOutro, brand.captionStyle)"
metrics:
  duration: "about 40 min"
  completed: 2026-12-16
requirements: [BRAND-05, BRAND-06, BRAND-07]
---

# Phase 30 Plan 08: Ship ffmpeg-hc Summary

`nimble make` now puts `ffmpeg-hc(.exe)` beside honeyclip on every OS, and on native Windows also the five MinGW runtime DLLs it needs. Releases ship it as a per-OS asset; the Windows job walks its DLL imports and ships every MinGW runtime DLL. `batch` validation reports a missing ffmpeg-hc up front, and with HONEYCLIP_BRAND_FFMPEG set it runs that binary once with `-filters` and names every needed filter it lacks. The no-ffmpeg, golden, brand and Font suites pass on Windows.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 | Copy ffmpeg-hc beside the binary; release assets | bd7edb40 |
| 2 (RED) | Failing validation tests | 7c2455c9 |
| 2 (GREEN) | brandBin presence + override filter check | 94555670 |

## Task 1 evidence

- The hand copy `ffmpeg-hc.exe` at the repo root was deleted first. `nimble make` (log `build/make-30-08.log`) then printed `Copied ffmpeg-hc.exe next to honeyclip`. The copy is byte-identical to `build/bin/ffmpeg-hc.exe` (`cmp`). honeyclip.exe mtime went to 12:14:15.
- `./ffmpeg-hc.exe -hide_banner -version` prints `ffmpeg version 8.0.1`. `-filters | grep -cE " (overlay|ass|concat|colorchannelmixer|setsar|fps) "` = **6**.
- `build.yml` parses (`yaml-ok`).
- `git status` no longer shows `ffmpeg-hc.exe` (gitignored as `/ffmpeg-hc.exe`, `/ffmpeg-hc`).
- setupCommonFlags still has `--disable-ffplay --disable-ffprobe --progs-suffix=-hc`, now with a D-02 / Pitfall 7 comment.

### DLL imports (native Windows build, `objdump -p | grep "DLL Name"`)

| File | Imports |
|------|---------|
| ffmpeg-hc.exe | ADVAPI32, GDI32, KERNEL32, PSAPI, SHELL32, USER32, bcrypt, msvcrt (system); **libgcc_s_seh-1, libgomp-1, libstdc++-6, libwinpthread-1** |
| libgomp-1.dll | KERNEL32, msvcrt; **libdl.dll**, libgcc_s_seh-1, libwinpthread-1 |
| libstdc++-6.dll | KERNEL32, msvcrt; libgcc_s_seh-1, libwinpthread-1 |
| libgcc_s_seh-1.dll | KERNEL32, msvcrt; libwinpthread-1 |
| libdl.dll, libwinpthread-1.dll | KERNEL32, msvcrt |

All five root copies are byte-identical to `~/.choosenim/toolchains/mingw64/bin`, the gcc `findWindowsGcc()` returns, so `copyBrandFfmpeg` copies from there (identical copies skipped, since a running process may hold them open). Before this plan nothing in the nimble file copied them; they were hand copies from May 2026.

### Cross-built Windows release: ship the DLLs (choice recorded)

The plan offered two options. I picked **shipping the runtime DLLs**, not `--extra-ldexeflags=-static`:
- `-static` changes the FFmpeg configure and needs an FFmpeg rebuild. The caller asked that this wait for the 30-12 L2 rebuild.
- The DLL route needs no configure change, and the CI step fails loudly if an import can't be resolved.

The step "Collect ffmpeg-hc runtime DLLs" in the `windows` job:
- walks `x86_64-w64-mingw32-objdump -p` imports recursively, starting from ffmpeg-hc.exe;
- searches the gcc `-posix` lib dir and `/usr/x86_64-w64-mingw32/{lib,bin}`;
- copies every hit into `hc-dlls/`;
- accepts a known Windows system DLL list;
- fails with `::error::` on anything else.

I tested it locally with the native objdump and the choosenim bin dir as the search path. It found all five DLLs, including libdl.dll through libgomp-1.dll, and exited 0. With an empty search path it failed at libgcc_s_seh-1.dll with rc=1. The real cross-built import list will be known only after the first CI run, because the cross toolchain (Ubuntu mingw-w64 posix) may not link libgomp or libdl.

### Release asset names (for the 30-13 README edit)

| Job | Asset | User saves it as |
|-----|-------|------------------|
| ubuntu-24.04 | `ffmpeg-hc-linux-x86_64` | `ffmpeg-hc` beside `honeyclip` |
| ubuntu-24.04-arm | `ffmpeg-hc-linux-aarch64` | `ffmpeg-hc` |
| macos-15-intel | `ffmpeg-hc-macos-x86_64` | `ffmpeg-hc` |
| macos-latest | `ffmpeg-hc-macos-arm64` | `ffmpeg-hc` |
| windows (cross) | `ffmpeg-hc-windows-amd64.exe` | `ffmpeg-hc.exe` beside `honeyclip.exe` |
| windows (cross) | the MinGW runtime DLLs under their own names (expected `libgcc_s_seh-1.dll`, `libstdc++-6.dll`, `libwinpthread-1.dll`, possibly `libgomp-1.dll`) | unchanged names, beside `ffmpeg-hc.exe` |

POSIX users must also `chmod +x ffmpeg-hc`. Each main-matrix job checks `test -x ffmpeg-hc` and runs `-version` before renaming, so a release can't ship without it.

## Task 2 evidence

- RED: t_validate failed to compile (`undeclared field: 'brandBin'`).
- GREEN: `bash tests/run_nim_test.sh tests/batch/t_validate.nim` gives `RUN_NIM_TEST: rc=0 ok=44 failed=0`. New tests:
  - no ffmpeg-hc with brand steps on gives a problem;
  - brand steps off gives no problem;
  - an override missing overlay gives one problem naming HONEYCLIP_BRAND_FFMPEG, its path and 'overlay';
  - an override with every filter is clean;
  - an override that can't run gives a problem;
  - parseFilterList;
  - defaultValidateCtx probes a real ffmpeg-hc through the env var, and a nonexistent one gives an error.
- t_batch_cli: rc=0 ok=8.
- `nimble make` rebuilt honeyclip.exe at 12:22:45 (log `build/make-30-08b.log`).
- CLI (an app copy without ffmpeg-hc, a watermark template, `--check`):
  ```
  Error! Template has 1 problem(s):
    brand: brand steps need ffmpeg-hc beside honeyclip (run nimble make) or HONEYCLIP_BRAND_FFMPEG
  exit=2
  ```
  With `HONEYCLIP_BRAND_FFMPEG='C:\nope\ffmpeg.exe'`: `brand: HONEYCLIP_BRAND_FFMPEG: could not run C:\nope\ffmpeg.exe -filters (exit 127)`, exit 2.

### Windows acceptance (logs `build/e2e-30-08-*.log`)

| Suite | Result |
|-------|--------|
| `python tests/test_batch.py -k noffmpeg` | 6/6 OK |
| `-k golden` | 4/4 OK |
| `-k "test_brand."` | 18/18 OK |
| `-k brand` | 29/29 OK |
| `-k Font` | 4/4 OK |

GOLDEN lines (BRAND-06 Windows evidence):
```
GOLDEN caption-burn ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000
GOLDEN join ssim=0.99994 psnr=69.55 dframes=0 ddur_v=0.0333 ddur_a=0.0230
GOLDEN watermark ssim=0.99912 psnr=51.51 dframes=0 ddur_v=0.0000 ddur_a=0.0000
GOLDEN batch-captions ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000
```
These are identical to 30-01 and 30-07. The golden reference side sets HONEYCLIP_BRAND_FFMPEG to the gyan.dev ffmpeg, so the new override probe ran there and passed.

## Deviations from Plan

1. **[Rule 1 - Bug] FFmpeg 8 prints two flag columns in `-filters`** (` TS overlay ...`, not ` TSC overlay ...`), with CRLF line ends on Windows. The first parseFilterList accepted only 3-character flags, and the real-binary test got an empty list. It now accepts 2 or 3 flag characters. The unit test covers both forms and a CRLF row. Fixed before the GREEN commit (94555670).
2. **[Rule 2 - Correctness] The native Windows copy step also copies the MinGW runtime DLLs.** The plan asked only for ffmpeg-hc.exe. Without the DLLs, a fresh checkout's ffmpeg-hc.exe exits 127 (30-01 evidence), and nothing else in the build produced them.
3. **Extra ValidateCtx fields.** Besides `brandBin` and `brandOverrideFilters`, I added `brandOverride` (the env path) and `brandOverrideErr`. Without them, "override not in use" and "override listed nothing or failed" look the same.
4. **No static link.** I recorded the DLL-shipping choice above, as the plan and the caller asked.

## Known Stubs
None.

## Threat Flags
None beyond the register:
- T-30-16 (accept): the override runs once as an argv list, with no shell and a 15 s timeout.
- T-30-17 (mitigate): ffmpeg-hc is uploaded by the same job that builds honeyclip from the same pinned tree, and the Windows DLLs come from that job's own mingw-w64 sysroot.

## Self-Check: PASSED
- Commits bd7edb40, 7c2455c9 and 94555670 exist.
- honeyclip.nimble contains `copyBrandFfmpeg`, validate.nim contains `brandBin` and `bundledFfmpegBin()`, and ffmpeg-hc.exe sits beside honeyclip.exe.
