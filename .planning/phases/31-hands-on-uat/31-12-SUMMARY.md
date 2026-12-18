---
phase: 31-hands-on-uat
plan: 12
subsystem: build
tags: [uat, gap-closure, build, svt-av1, lto, linux, F-08]
requires:
  - phase: 31-07
    provides: Ubuntu-24.04 test distro, cached source tarballs, original broken libSvtAv1Enc.a (/home/uat/libSvtAv1Enc.a.orig)
  - phase: 31-11
    provides: master at 942deb6f
provides:
  - SVT-AV1 built with -DSVT_AV1_LTO=OFF on Linux (F-08 fixed)
  - evidence/26-3-f08-linux-build.log (fresh Linux SVT-AV1 rebuild + nimble make, F08-FIX: PASS)
affects: [31-13, 31-14, 31-15]
tech-stack:
  added: []
  patterns:
    - "Platform-specific Package.buildArguments via `& (when defined(linux): @[...] else: newSeq[string]())`"
    - "Detect GCC LTO objects with readelf -S (.gnu.lto_ sections), not nm (its LTO plugin hides __gnu_lto_ markers)"
key-files:
  created:
    - .planning/phases/31-hands-on-uat/evidence/26-3-f08-linux-build.log
  modified:
    - honeyclip.nimble
    - .planning/phases/31-hands-on-uat/31-UAT.md
key-decisions:
  - "F-08 fixed by disabling SVT-AV1's LTO on Linux, not by a post-install gcc-ranlib: it doesn't depend on which ar/ranlib CMake picks, and it leaves no LTO objects for a non-LTO consumer"
  - "Linux-only: Windows MinGW and macOS AppleClang SVT-AV1 arguments stay as they were"
requirements-completed: [UAT-04, UAT-01]
duration: 25min
completed: 2026-12-18
---

# Phase 31 Plan 12: F-08 Linux SVT-AV1 LTO link failure fix Summary

On Linux, honeyclip.nimble now builds SVT-AV1 with `-DSVT_AV1_LTO=OFF`. In Ubuntu-24.04 (GCC 13.3), a fresh SVT-AV1 build followed by `nimble make` links honeyclip with no gcc-ranlib step, and an AV1 encode works. F-08 is `fixed in 31-12`.

## What changed

- `honeyclip.nimble`: the svtav1 Package's `buildArguments` gets `& (when defined(linux): @["-DSVT_AV1_LTO=OFF"] else: newSeq[string]())`, with a comment giving the F-08 cause and why the change is Linux-only. No other package changed. The Windows and cross-Windows paths are untouched, and so are honeyclip's own `--passC:-flto` flags.
- `31-UAT.md`: F-08 is now `fixed in 31-12`, with the fix note. Rows 24-13 and 26-3 say only the F-09 workaround was needed, and 26-3 lists the new evidence. Section 6 drops F-08 from open blockers and adds it under "Fixed in gap closure". Frontmatter `status` stays `gaps`, because F-07 is still open.

## Hard gates (Ubuntu-24.04, user uat, build 0e51e012)

| Gate | Result |
|------|--------|
| Before: armap `svt_av1_enc_init in` on the .orig archive | 0 |
| (a) Rebuild happened | ffmpeg_sources/libsvtav1 was recreated; the SVT-AV1 `RUN: cmake ... -DSVT_AV1_LTO=OFF ..` line is in the makeff log; archive mtime 1797608702 is later than T0 1797608622 |
| (b) CMakeCache | `SVT_AV1_LTO:BOOL=OFF` (count 1) |
| (c) armap after | `svt_av1_enc_init in enc_handle.c.o`, count 1; 4353 `svt_` index entries |
| (d) LTO objects | `nm -A \| grep -c __gnu_lto_` = 0. Also `readelf -S`: 0 of 247 members have `.gnu.lto_` sections now, against 233 of 247 in the .orig archive |
| nimble make, no ranlib | exit 0, `[SuccessX]`, 0 ranlib mentions; honeyclip mtime 1797608793 is later than T0; `--version` 29.5.0 |
| AV1 smoke | `./honeyclip build/test-media/face720_10s.mp4 --edit none -c:v libsvtav1 -o /tmp/f08_av1.mkv` exit 0; ffprobe codec_name: `av1` |

The cached SVT-AV1 tarball's sha256 was checked against the pinned value before the build (makeff only hashes files it downloads; T-31-12-01). A curl shim that refuses to run was first on PATH, and makeff made no download attempt.

## Windows check

With no other Nim process running, `nimble tasks` exited 0 and listed `make`, `makeff` and `test` (with test, bench, validateperf, coverage, cleanff, makeml, fetchort, makeffwin, makemlwin, windows and zshcomplete). The plan's automated grep checks returned 1 and 1.

## Commits

- 0e51e012 fix(31-12): build SVT-AV1 without LTO on Linux so libSvtAv1Enc.a links (F-08)
- 3081da92 docs(31-12): F-08 fixed, fresh Linux SVT-AV1 build evidence

## Deviations from Plan

1. **[Rule 2 - Evidence strength] Added a readelf section check.** As written, gate (d) (`nm -A | grep -c __gnu_lto_`) also gives 0 on the original, broken LTO archive, because binutils nm loads the LTO plugin and hides the marker symbols. On its own it would not show the change. Gate (d) was kept exactly as specified. I added `readelf -S` counts of `.gnu.lto_` sections for both archives: 10268 sections in 233 members before, 0 after. Recorded in the evidence log.
2. **[Rule 2 - Threat mitigation] sha256 check of the cached tarball, plus a curl shim.** The plan assumed makeff's checkHash would re-verify the cached tarball, but makeff calls checkHash only right after a download. The step script verifies the hash itself and blocks curl.
3. makeff took about 2 minutes, not about 14. The other packages' build trees were still in the distro, so they were reconfigured and built incrementally. Only SVT-AV1 built from scratch. This doesn't weaken the F-08 proof, which needs only a fresh SVT-AV1 build, and FFmpeg was reconfigured and reinstalled against it.
4. The encode printed `sh: 1: xdg-open: Permission denied`: honeyclip tries to open the output, and the distro has no desktop. Exit code 0, harmless, noted in the log.

## Distro state left behind

In /home/uat: build-f08.log, f08-makeff.log, f08-make.log, f08-encode.log, f08-steps.sh and f08-nocurl/ (the curl shim, only on PATH inside the script). Also /tmp/f08_av1.mkv. The checkout is at 0e51e012 with a freshly built honeyclip. `build/lib/libSvtAv1Enc.a` is now the non-LTO rebuild, and the .orig copy was kept. No background processes are left. The `Ubuntu` runner distro was never addressed.

## Self-Check: PASSED

- FOUND: honeyclip.nimble contains `-DSVT_AV1_LTO=OFF` inside `when defined(linux)`
- FOUND: .planning/phases/31-hands-on-uat/evidence/26-3-f08-linux-build.log (F08-FIX: PASS, SVT_AV1_LTO:BOOL=OFF; scrub clean)
- FOUND: commits 0e51e012, 3081da92
- check_uat.py --counts: 20 + 17 = 37 in 11 files; --findings --allow-open-blockers: open blockers F-07 only, FINDINGS: ok
