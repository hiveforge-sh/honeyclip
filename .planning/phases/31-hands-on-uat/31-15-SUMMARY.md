---
phase: 31-hands-on-uat
plan: 15
subsystem: uat
tags: [uat, gap-closure, F-07, reframe, stress, ffmpeg]
requires:
  - phase: 31-14
    provides: F-07 fix, route B2 (no sendcmd), evidence/26-3-f07-fix.log
provides:
  - evidence/26-3-f07-stress.log (Linux 60 cuda + 20 cpu, unwrapped, F07-STRESS: PASS)
  - evidence/26-3-f07-windows-cuda.log (Windows CUDA 10 runs, F07-WINDOWS: PASS)
  - 31-UAT.md final gap-closure state (F-07 fixed in 31-14, status partial)
affects: [phase-31 verification]
tech-stack:
  added: []
  patterns: []
key-files:
  created:
    - .planning/phases/31-hands-on-uat/evidence/26-3-f07-stress.log
    - .planning/phases/31-hands-on-uat/evidence/26-3-f07-windows-cuda.log
  modified:
    - .planning/phases/31-hands-on-uat/31-UAT.md
key-decisions:
  - "F-07 disposition is plain `fixed in 31-14`: route B2, no retry code (grep -rn renderWithRetry src empty), 0 retried and 0 failed on both hosts; check_uat.py not widened"
  - "F-07 notes state that the crash was not reproduced after 31-07, so the evidence is the removed sendcmd parse path plus 0/60, which bounds the rate below about 5% at 95%"
  - "31-UAT.md status gaps -> partial: no blocker open, strict --findings passes"
requirements-completed: [UAT-04, UAT-01]
duration: 40min
completed: 2026-12-18
---

# Phase 31 Plan 15: F-07 stress verification and gap-round close Summary

The F-07 fix from 31-14 (route B2, no sendcmd) ran clean everywhere, on the unwrapped product path: 60 of 60 CUDA and 20 of 20 CPU 4K reframes on Linux, and 10 of 10 CUDA reframes on Windows. No run retried or failed. F-07 is recorded as `fixed in 31-14`. The record says plainly that the crash was never reproduced after 31-07, so this measurement only bounds the rate. 31-UAT.md moves from `gaps` to `partial`.

## Results

F07-SPLIT (Linux): cuda 60 clean, 0 retried, 0 failed; cpu 20 clean, 0 retried, 0 failed
F07-SPLIT (Windows): cuda 10 clean, 0 retried, 0 failed

| Run | Build | Path | cuda failed | cpu failed |
|-----|-------|------|-------------|------------|
| 31-07 (finding) | 22ecbd7 | sendcmd | 2/27 combined (about 7%) | 0/20 |
| 31-13 F07-BASELINE | 0e51e012 | sendcmd | 0/120 (80 wrapped + 40 unwrapped) | 0/20 |
| 31-14 post-fix | 11a2fdbe | B2 | 0/20 | not run |
| **31-15 Linux** | 11a2fdbe | B2 | **0/60** | **0/20** |
| **31-15 Windows (FFmpeg 9.0)** | 11a2fdbe | B2 | **0/10** | n/a |

- Linux: across all 80 logs, rc 0 in 80 of 80. Backend line present in 60/60 (cuda) and 20/20 (cpu). `Parsed_crop` 0, `exit code 139` 0, `FFmpeg crashed` 0, `sendcmd` 0, `crop.cmd` 0. Elapsed: cuda 880 s, cpu 269 s. FFmpeg 6.1.1-3ubuntu5.
- Windows: every run printed `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)` and produced 600 video frames, in 13-21 s each.
- Confidence: 0 failures in 60 puts the true per-run rate below about 5% at 95% (rule of three). Pooled with 31-14 (0/80), the bound is about 3.75%. The old rate of about 7% is ruled out only roughly.
- What the result does and does not show: F-07 was not reproduced in 31-13 (0/120 on the old build), so a clean stress cannot prove the fix by itself. The fix rests on removing the runtime command-parsing path (sendcmd into vf_crop's process_command) that the two 31-07 core dumps show failing. This caveat is written into the F-07 Notes and Section 6 of 31-UAT.md.

## Checker output (final)

```
$ python check_uat.py --findings
COUNTS: 20 audit + 17 extra = 37 items in 11 files
FINDINGS: ok
$ python check_uat.py --counts
COUNTS: 20 audit + 17 extra = 37 items in 11 files
```

Totals line: `pass 22, fail 0, blocked 1, handed-off 11, deferred 3, n/a 0, pending 0` (unchanged; no row status changed). Frontmatter `status: partial`.

## Commits

- 6ac065c7 test(31-15): F-07 Linux stress on the fixed build
- 436d73bd test(31-15): F-07 Windows CUDA repeat runs
- becaea3d docs(31-15): F-07 fixed in 31-14; status partial

## Deviations from Plan

1. **[Rule 3 - Environment] Windows attempt 1 discarded.** With only CUDA_PATH set, all 10 runs exited 1 within 1-2 s: `LoadLibrary failed for cudnn64_9.dll with error 2`. ONNX Runtime face detection stopped before any FFmpeg process ran. This is the agent-shell cuDNN PATH gap already recorded in evidence/26-3-windows-cuda.log, not F-07. The rerun put `CUDA\v12.9\bin` and `CUDNN\v9.29\bin\12.9\x64` first on PATH, the same environment-only change the 31-07 stand-in used. Both attempts are in the Windows log, and only attempt 2 counts. The attempt-1 logs are kept in build/uat31/f07/attempt1-nocudnn/ (git-ignored).
2. **Evidence column for row 26-3** got all four F-07 logs (rootcause, fix, stress, windows-cuda). The plan says "the three F-07 logs", but there are four.
3. **check_uat.py unchanged.** The disposition is plain `fixed in 31-14`, which the checker already accepts, as the plan specifies for this case.
4. **State files not touched.** Per the orchestrator, STATE.md, ROADMAP.md and REQUIREMENTS.md are left to it.

## Left behind

- In the distro (Ubuntu-24.04, user uat): /home/uat/f07/fix1/ (80 run dirs with logs and rc.txt, 2.6 MB, no media), plus the step and keeper scripts s15.sh, keep15.sh and keep2.sh. No processes are left running. The `Ubuntu` runner distro was never touched, and `wsl --shutdown` was not used.
- On Windows: build/uat31/f07/win-log-1..10.txt and attempt1-nocudnn/ (git-ignored). The inputs and outputs were deleted. No honeyclip or ffmpeg processes are running.

## Self-Check: PASSED

- FOUND: evidence/26-3-f07-stress.log (F07-STRESS: PASS, STRESS cuda: 60 runs, STRESS cpu: 20 runs, F07-SPLIT; SCRUB clean)
- FOUND: evidence/26-3-f07-windows-cuda.log (F07-WINDOWS: PASS, F07-SPLIT; SCRUB clean)
- FOUND: commits 6ac065c7, 436d73bd, becaea3d
- Plan verify for Task 3: `--counts` ok, status partial, and strict `--findings` exit 0
