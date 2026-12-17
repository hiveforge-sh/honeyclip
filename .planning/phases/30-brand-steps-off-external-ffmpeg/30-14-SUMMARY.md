---
phase: 30-brand-steps-off-external-ffmpeg
plan: 14
subsystem: ci
tags: [BRAND-06, ci, smoke, cross-os]
requires: [30-13]
provides:
  - "Phase 30 brand" smoke step in the main and windows-native jobs, run even when `nimble test` fails
  - Per-OS smoke results for Phase 30, with pre-existing failures split out
  - A runCaptured timeout that works on Linux and macOS
affects: [31]
tech-stack:
  added: []
  patterns:
    - "Timeout loops on POSIX poll the pipe with poll(2) and read with read(2); osproc.hasData and Stream.readData both block there"
key-files:
  created:
    - .planning/phases/30-brand-steps-off-external-ffmpeg/30-14-SUMMARY.md
  modified:
    - .github/workflows/smoke.yml
    - nim.cfg
    - honeyclip.nimble
    - src/batch/exec.nim
    - tests/batch/t_exec.nim
    - tests/batch/t_brandsteps.nim
decisions:
  - "Push decision: user answered \"Push + add libpcre3 (Recommended)\""
  - "After master was pushed directly instead of a phase-30 branch: user answered \"Keep master, close PR\"; PR 14 had already auto-merged"
  - "Each later fix push was approved separately with \"Yes, push\" (60e06ff1, 1ce66565, cb965285, e4215e65)"
  - "t_brandsteps brand passes run on ffmpeg-hc, the binary real brand runs use, not the system ffmpeg"
  - "Golden thresholds unchanged; the Windows watermark miss against gyan 9.1 is a gap"
metrics:
  completed: 2026-12-17
requirements: [BRAND-06]
---

# Phase 30 Plan 14: Cross-OS smoke for the brand steps Summary

The "Phase 30 brand" smoke step now runs on every OS even when `nimble test` fails for old reasons. On Linux x64 and Linux arm every Phase 30 check passes (`PHASE30 failed=0`), goldens included. On windows-native every Phase 30 check passes except the watermark golden, which scores 0.98713 against the CI reference ffmpeg (gyan 9.1) below its 0.9891 threshold; that is a gap and the threshold is unchanged. macOS (rerun job 154536414157) matches windows-native: every Phase 30 check passes except the watermark golden, 0.98734 against Homebrew's FFmpeg 9.1. Both 9.1 references miss by the same amount, while apt 6.1 (Linux) scores 1.00000 and gyan 9.0 scored 0.99912 at calibration, so the reference changed in FFmpeg 9.1, not honeyclip's output.

Getting there took six smoke runs. Along the way the runs found two real bugs in `runCaptured`'s timeout on POSIX (it could never fire there), a macOS link error, and a hang in FFmpeg 9.1 on the intro/outro join graph.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 | Pre-existing failures; brand step that always runs | b6cd2061 |
| 2 | Ask before pushing | no file change (answers below) |
| 3 | Push, smoke results, fixes | 37a00018, 79a3d0e2, 60e06ff1, 1ce66565, cb965285, e4215e65 |

## Task 1: pre-existing failures (2026-12-15 run 49557257028, sha 0a8c0193)

| # | Job / step | Failure | Cause | Status |
|---|-----------|---------|-------|--------|
| 1 | main (ubuntu-24.04) / Test | `tests/unit` stops at start-up: `could not load: libpcre.so(.3\|.1\|)` | `std/re` (src/analyze/hooks.nim, hook_schema.nim) needs PCRE1, which the runner image no longer has | Fixed in this plan by 37a00018 (smoke.yml installs libpcre3), with the user's approval |
| 2 | main (ubuntu-24.04-arm) / Test | Same libpcre failure | Same as #1 | Fixed by 37a00018 |
| 3 | main (macos-latest) | Job cancelled, no steps run | GitHub could not get a hosted macOS arm64 runner | Infrastructure, not code |
| 4 | windows-native / Test | `tests/social/t_tokens.nim` "windows icacls owner only" | The test expects the account name in icacls output; CI shows only the short path `c:\users\runner~1\...`. Added in Phase 24 and has never passed on CI | Not fixed (out of scope, D-05); still fails |

With libpcre installed, `nimble test` on Linux and macOS now gets further and stops at a failure that #1 was hiding:

| # | Job / step | Failure | Status |
|---|-----------|---------|--------|
| 5 | main (Linux x64, arm; macOS) / Test | `tests/social/t_post_cli` "openssl dll" | Pre-existing (not a Phase 30 file); not fixed |

`nimble test` stops at the first failing file, so files after #4 and #5 still have not run in the Test step on CI. The Phase 30 brand step runs its own files regardless.

## Task 2: push decision

- The user answered **"Push + add libpcre3 (Recommended)"**.
- Deviation: the executor pushed `master` directly rather than a `phase-30` branch. PR 14 ("Phase 30: brand steps off external ffmpeg (ffmpeg-hc, Path B)") had already been merged automatically by then. Asked what to do, the user answered **"Keep master, close PR"**. Every later fix was pushed to master, each after its own **"Yes, push"**.

## Task 3: smoke runs and fixes

| Run | Commit | What it showed | Fix |
|-----|--------|----------------|-----|
| 49925972746 | 37a00018 | libpcre fixed. macOS: ffmpeg-hc not executable after restore, and FreeType's HVF code broke the macOS build. windows-native brand step hung for hours | 79a3d0e2: chmod 755 ffmpeg-hc, FreeType HVF off on macOS |
| 49932139498 | 79a3d0e2 | macOS link failed: libass needs `_iconv`. windows-native hung again, no log kept | 60e06ff1: `-liconv` on macOS; brand step bounded (`timeout-minutes: 60`, per-command `timeout`, stdin from /dev/null, timestamps) |
| 49978531106 | 60e06ff1 | macOS has no `timeout(1)`: every brand command rc=127. windows-native `t_brandsteps` rc=124 with no output | 1ce66565: `timeout` only where it exists; every t_brandsteps subprocess bounded at 2 min |
| 49990315700 | 1ce66565 | Linux green. windows-native: join step "timed out after 2 min", then a file still in use. macOS: hung 60 min with the 2-min timeout never firing | cb965285: read(2) instead of fread in the timeout loop; t_brandsteps brand passes run on ffmpeg-hc; t_exec added to the brand step |
| 50102656347 | cb965285 | Linux: the timeout still never fired (29.5 s, exit 0). `t_exec` and the WR-13 webm test failed on first CI run. macOS: no runner | e4215e65: poll(2) before reading; test fixes below |
| 50114021772 | e4215e65 | Linux x64 and arm: PHASE30 failed=0. windows-native: only the watermark golden fails. macOS: no runner again | none needed |
| 50114021772 (macOS job rerun 154536414157) | e4215e65 | macOS ran for the first time in this phase: only the watermark golden fails | none needed |

### Root causes worth keeping

- **POSIX timeout, part 1:** `Stream.readData` on POSIX is `fread`, which waits for a full 4 KB or EOF. A child that printed one short line and then stalled blocked the loop. Fixed with `read(2)` (cb965285).
- **POSIX timeout, part 2:** `osproc.hasData` on POSIX calls `select()` with no timeout, so it waits until the child writes. A silent child blocked the loop until it exited; the deadline was never checked. The Linux/macOS timeout had never worked. Fixed with `poll(2)` and a zero timeout (e4215e65). Windows keeps `hasData` (PeekNamedPipe, which never blocks).
- **FFmpeg 9.1 join hang:** Homebrew's and gyan's FFmpeg 9.1 hang on the intro/outro graph from `buildJoinGraph`. FFmpeg 6.1, 8.0.1 (ffmpeg-hc) and 9.0 do not. Real brand runs only use ffmpeg-hc 8.0.1, so users are not affected today; t_brandsteps now uses ffmpeg-hc too.
- **Tests run on CI for the first time (e4215e65):**
  - t_exec "spaces in exe and args": the copied ffmpeg lost its exec bit on POSIX; on Windows the copy was Chocolatey's shim, which cannot run outside its folder. The copy keeps its exec bit, and the test skips with a message when the copy cannot run on its own (it skips on windows-native).
  - t_brandsteps WR-13 webm part: it checked only the test ffmpeg for libvpx-vp9/libopus, but CI builds ffmpeg-hc with DISABLE_VPX. It now checks both and skips on CI.

### Final per-OS results (run 50114021772, e4215e65)

| OS | Build | Test (`nimble test`) | Phase 30 brand | GOLDEN | Failures |
|----|-------|----------------------|----------------|--------|----------|
| ubuntu-24.04 (apt ffmpeg 6.1) | ok | fail | **failed=0** | caption-burn 1.00000, join 0.99994, watermark 1.00000 | t_post_cli "openssl dll" (pre-existing #5) |
| ubuntu-24.04-arm (apt ffmpeg 6.1) | ok | fail | **failed=0** | caption-burn 1.00000, join 0.99991, watermark 1.00000 | t_post_cli "openssl dll" (pre-existing #5) |
| windows-native (choco gyan 9.1) | ok | fail | failed=1 (`-k golden`) | caption-burn 1.00000, join 0.99994 (ddur_v 0.0333, ddur_a 0.0230), **watermark 0.98713** | t_tokens icacls (pre-existing #4); watermark golden (gap 1) |
| windows (cross) | ok | n/a | n/a | n/a | none |
| macos-latest (Homebrew ffmpeg 9.1; ffmpeg-hc 8.0.1) | ok | fail | failed=1 (`-k golden`) | caption-burn skipped (Homebrew ffmpeg has no `ass` filter), join 0.99991 (ddur_v 0.0333, ddur_a 0.0230), **watermark 0.98734** | t_post_cli "openssl dll" (pre-existing #5); watermark golden (gap 1) |

Every Phase 30 Nim test passed on Linux, macOS and windows-native: t_brand_filters, t_brand_graphs, t_brandsteps, t_validate, t_bundledfont, t_batch_cli, t_brandffmpeg, t_exec, t_face_fps_gate; plus `test_batch.py -k noffmpeg` and `-k Font`.

## Final run after recalibration (50143101120, dbf2449c)

| OS | Phase 30 brand | GOLDEN | Other failures |
|----|----------------|--------|----------------|
| ubuntu-24.04 | failed=0 | caption-burn 1.00000, join 0.99994, watermark 1.00000 | t_post_cli "openssl dll" (pre-existing #5) |
| ubuntu-24.04-arm | failed=0 | caption-burn 1.00000, join 0.99991, watermark 1.00000 | t_post_cli "openssl dll" (pre-existing #5) |
| macos-latest | failed=0 | caption-burn skipped (no `ass` in Homebrew ffmpeg), join 0.99991, watermark 0.98734 | t_post_cli "openssl dll" (pre-existing #5) |
| windows-native | failed=0 | caption-burn 1.00000, join 0.99994, watermark 0.98713 | t_tokens icacls (pre-existing #4) |
| windows (cross) | n/a | n/a | none |

## Gaps (for /gsd:verify-work)

1. **Watermark golden vs FFmpeg 9.1 references: closed.** The user chose "Recalibrate to 9.1" and approved downloading gyan's 9.1 essentials build ("Yes, download"). calibrate_goldens.py against 9.1 reproduced CI's 0.98713 exactly, with ref-vs-ref 1.00000. The 9.1 reference itself differs from the 9.0 one by SSIM 0.98731, at colour edges across the whole frame and not at the logo. The watermark threshold went from 0.9891 to 0.9771 by the 30-01 rule (dbf2449c). Smoke run 50143101120 then passed on every OS (below).
2. **FFmpeg 9.1 hangs on the intro/outro join graph.** Not reproduced locally (no 9.1 here). It matters if ffmpeg-hc moves to 9.1. Follow-up.
3. **No-VP9 builds give a cryptic webm error:** with ffmpeg-hc built under DISABLE_VPX, a webm brand pass fails with "Unrecognized option 'row-mt'" instead of a clear refusal. Release builds include VP9.
4. **macOS caption-burn golden is skipped:** Homebrew's ffmpeg has no `ass` filter, so there is no reference render on macOS. caption burn itself is covered there by t_brandsteps and `-k Font`.

## Deviations from Plan

1. **[Process] Pushed master instead of a `phase-30` branch.** Recorded above with the user's answer.
2. **[Rule 1 - Bug] Fixed bugs CI found** (79a3d0e2, 60e06ff1, 1ce66565, cb965285, e4215e65), each pushed with its own approval.
3. **[Scope] libpcre3 install (37a00018)** fixes pre-existing failure #1/#2, with the user's explicit approval despite D-05.

## Self-Check
- Commits b6cd2061, 37a00018, 79a3d0e2, 60e06ff1, 1ce66565, cb965285, e4215e65 exist on origin/master.
- smoke.yml has two "Phase 30 brand" steps with `if: ${{ !cancelled() }}`.
