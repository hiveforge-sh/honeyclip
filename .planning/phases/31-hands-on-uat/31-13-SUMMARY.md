---
phase: 31-hands-on-uat
plan: 13
subsystem: reframe
tags: [uat, gap-closure, F-07, ffmpeg, sendcmd, crop, investigation]
requires:
  - phase: 31-12
    provides: Ubuntu-24.04 distro with a freshly built honeyclip at 0e51e012
provides:
  - .planning/phases/31-hands-on-uat/f07_stress.sh (run/replay/check; reused by 31-15)
  - evidence/26-3-f07-rootcause.log (F07-BASELINE, F07-CAUSE: C, F07-REPRO: none)
affects: [31-14, 31-15]
tech-stack:
  added: []
  patterns:
    - "WSL keeps Linux segfault cores at %TEMP%\\wsl-crashes (core_pattern |/wsl-capture-crash); a stdlib Python ELF-core reader recovers registers, argv and filter state without gdb"
key-files:
  created:
    - .planning/phases/31-hands-on-uat/f07_stress.sh
    - .planning/phases/31-hands-on-uat/evidence/26-3-f07-rootcause.log
  modified: []
key-decisions:
  - "F-07 classified C: no failure was reproduced, and the core-dump evidence points to the FFmpeg side, but the plan only allows B with a replay crash, and there was none"
  - "Not a honeyclip bug: in both 31-07 crash cores FFmpeg had read the full, valid 530-byte crop.cmd; its own heap copy was corrupted afterwards"
requirements-completed: []
duration: 50min
completed: 2026-12-18
---

# Phase 31 Plan 13: F-07 root-cause investigation Summary

F-07 was not reproduced: 0 failures in 120 cuda and 20 cpu reframe runs, and 0 in 110 FFmpeg-only replays. The two crashes from 31-07 were analysed from WSL crash dumps that were still on disk. In both, honeyclip's crop.cmd was complete and valid, and FFmpeg 6.1.1 had read all of it. Then two 8-byte words of FFmpeg's private heap copy were zeroed, which cut the last parsed command to an empty `crop y`. vf_crop turns an empty runtime argument into a NULL expression and segfaults. That evidence is FFmpeg-side, but B requires a replay crash and there was none, so the classification is **C**.

## Classification lines (evidence/26-3-f07-rootcause.log)

```
F07-BASELINE: cuda 0/80, cpu 0/20 (wrapped); also cuda 0/40 unwrapped; 31-07 reference cuda 2/27, cpu 0/20
F07-CAUSE: C crop.cmd was valid and FFmpeg read it whole, but in both 31-07 crash dumps FFmpeg 6.1.1's own heap copy of it had two zeroed words that truncated the last parsed command to an empty `crop y`, which vf_crop turns into a NULL expression and a segfault; FFmpeg-side corruption shown by the cores but not reproduced by replay (0/90 on 6.1.1, 0/20 on Windows 9.0), so it fits neither A nor the replay-proven B
F07-REPRO: none 0 failures in 120 cuda + 20 cpu reframe runs and 110 ffmpeg-only replays on 2026-12-18; only the crash mechanism is deterministic (a crop.cmd whose last command has an empty argument segfaults 6.1.1 3/3, section 7)
```

## Results

| Run | Result |
|-----|--------|
| Wrapped reframe cuda (2 x 40) | 0/80 failed |
| Wrapped reframe cpu | 0/20 failed |
| Unwrapped reframe cuda (extra) | 0/40 failed |
| crop.cmd, cuda against cpu | all 100 byte-identical (md5 9d3e30ad..., 18 lines, 530 bytes), strict check clean |
| Replay, Ubuntu 6.1.1 | 0/30 |
| Replay, 6.1.1 with `-filter_threads 1` | 0/30 (the `-threads 1` variant was not needed) |
| Replay with the exact 31-07 argv and paths (from core 559) | 0/30 |
| Replay with ffmpeg-hc 8.0.1 | skipped: ffmpeg-hc has crop but not sendcmd; enabling it needs an FFmpeg rebuild on every platform |
| Replay with Windows ffmpeg 9.0 (gyan.dev) | 0/20 |
| Mechanism reproducer (the truncated string from core 559) on 6.1.1 | 3/3 crash, exit 139 |

The quoted crash text comes from the reproducer replay. No replay of the valid file ever crashed:
`[replay run 1] rc=139: [Parsed_crop_1 @ 0x5b76f95f78c0] [Eval @ 0x7ffefeae35a0] Undefined constant or missing '(' in ''`

## What the 31-07 cores show

There are two cores, `wsl-crash-1797564461-2619-_usr_bin_ffmpeg-11.dmp` and `...-559-...dmp`, in `%TEMP%\wsl-crashes`; both were kept. Their signatures are identical:
- SIGSEGV at address 0x38 in `av_expr_eval+0x26`, with a NULL `AVExpr*`.
- The crop context is `Parsed_crop_1`. In core 559 it sits at the exact address printed in the 31-07 log.
- The crop state is `y_expr=''`, `y_pexpr=NULL`, at frame n=61, t=2.033.
- sendcmd holds only 4 intervals, and the last one is `crop y ''`.
- sendcmd's `commands_str` contains the full 530-byte file, except for zeroed bytes 112-119 and 128-135.

f_sendcmd.c init() does memcpy and then parse back-to-back (`:431-448`), so another thread in the ffmpeg process wrote those zeros. A pointer scan didn't identify the writer. Doing that would need gdb plus the dbgsym packages, which is listed in the log as a proposal needing user approval. The classification does not depend on it.

## Next: 31-14 Branch C

Per the plan, 31-14 takes **Branch C**: the validator and hardening only, with no retry. Notes for the planner and orchestrator:
- The validator guards honeyclip's own output. Unit-test line from the log: `2.015 crop x 1173, crop y`. It cannot catch F-07 as observed, because the corruption happens inside ffmpeg after a valid file is read.
- The evidence is FFmpeg-side, so Branch B's route B2 is the change that would actually remove the failing path: a piecewise crop expression with no sendcmd, which means no runtime parse and no NULL-expression path. Choosing it needs a decision to accept core-dump evidence in place of a replay crash. That decision belongs to the user or orchestrator, not to this plan.
- Cheap hardening worth adding in C: pass `-nostdin` to the reframe ffmpeg. The child inherits stdin through poParentStreams, and the 31-07 note "honeyclip consumed the script's stdin" was this ffmpeg reading keyboard commands. It is not the F-07 cause, since core 559's honeyclip had stdin from /dev/null.

## Commits

- a4d8e602 test(31-13): reframe stress driver with crop.cmd capture for F-07
- f97bd256 docs(31-13): F-07 root-cause investigation

## Deviations from Plan

1. **[Rule 2 - Evidence] Core-dump analysis added.** WSL had kept cores of both 31-07 segfaults. A stdlib Python ELF-core reader recovered the registers, argv, crop and sendcmd state, and FFmpeg's in-memory crop.cmd, with no gdb and no download. This turned out to be the decisive evidence.
2. **[Rule 2 - Evidence] Extra runs.** These were 40 unwrapped cuda runs, which is the product path as 31-15 will run it, and 30 replays with the exact 31-07 argv and paths. Both were added to rule out the wrapper and path length as factors.
3. **Mechanism reproducer.** I replayed the truncated string FFmpeg actually parsed, 3 runs, all of which crashed. That created three new WSL crash dumps, about 5.4 GB in total. I confirmed one matched the 31-07 signature and then deleted all three. The two original 31-07 dumps were left untouched.
4. **No failing run in this plan.** The step-(2) diff and the step-(3) replay of a failing crop.cmd therefore use the 31-07 cores: the recovered argv, and the file FFmpeg read. Replays used a passing run's crop.cmd, which is byte-identical to the one the failing runs had on disk.
5. **State tracking not updated.** Per the orchestrator's instructions, STATE.md, ROADMAP.md and REQUIREMENTS.md were not touched, and UAT-04 was not marked complete (F-07 stays `open: gap closure` until 31-15). 31-UAT.md is unchanged.

## Left behind

- In the distro: `/home/uat/f07/`, 6.1 MB. It holds f07_stress.sh, the core*.py readers, rc1/ (all run dirs with crop.cmd, ffargs.txt and logs; the 4K copies were deleted), stress.txt, replay.txt and the core559 reproducer dir.
- On Windows: `build/uat31/f07/crop.cmd`, which is git-ignored.
- No processes are running, and the `Ubuntu` runner distro was never addressed.

## Self-Check: PASSED

- FOUND: .planning/phases/31-hands-on-uat/f07_stress.sh (bash -n OK, 2 STRESS mentions)
- FOUND: .planning/phases/31-hands-on-uat/evidence/26-3-f07-rootcause.log (one each of F07-BASELINE, F07-CAUSE, F07-REPRO; SCAN clean)
- FOUND: commits a4d8e602, f97bd256
- `git diff --stat HEAD~2 -- src` is empty
