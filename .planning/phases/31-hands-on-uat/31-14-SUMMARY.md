---
phase: 31-hands-on-uat
plan: 14
subsystem: reframe
tags: [uat, gap-closure, F-07, ffmpeg, crop, sendcmd-removal]
requires:
  - phase: 31-13
    provides: F-07 root-cause log (F07-CAUSE C, core-dump evidence), f07_stress.sh
provides:
  - validateCropCommands, parseCropSteps, thresholdStr, planCropSegments, buildCropFilter (src/reframe/compositor.nim)
  - reframe without sendcmd (piecewise crop expression of t, segmented render above the cap, -nostdin)
  - tests/ml/t_reframe_cropcmd.nim (24 F-07 regression tests)
  - evidence/26-3-f07-fix.log
affects: [31-15]
tech-stack:
  added: []
  patterns:
    - "Crop motion as a balanced sum of d*gte(t,T-0.5us) terms: switches on the same frame sendcmd did (sendcmd rounds pts to the microsecond)"
    - "FFmpeg 9.0 rejects a flat +-chain of about 99+ terms; nest expression sums as a balanced tree"
key-files:
  created:
    - tests/ml/t_reframe_cropcmd.nim
    - .planning/phases/31-hands-on-uat/evidence/26-3-f07-fix.log
  modified:
    - src/reframe/compositor.nim
    - src/cmds/reframe.nim
key-decisions:
  - "F-07 fixed by Branch B route B2 per user decision DEC-8 (31-13 printed F07-CAUSE C; the user accepted the 31-07 core dumps in place of a replay crash)"
  - "Over the 24,000-character filter cap, reframe renders the clip in segments (each its own piecewise expression, cut with select on the same thresholds) and joins them with the concat demuxer; sendcmd is not kept as a fallback"
  - "No retry anywhere (B5 out, DEC-8); B1 not a prerequisite (0/30 replays crashed with or without -filter_threads 1)"
  - "F-07 disposition (closed/mitigated wording) is decided by 31-15, not here"
requirements-completed: []
duration: 95min
completed: 2026-12-18
---

# Phase 31 Plan 14: F-07 fix, route B2 (no sendcmd) Summary

reframe no longer uses FFmpeg's sendcmd. The crop motion is passed at launch as one piecewise crop expression of `t`: a balanced sum of `d*gte(t,T-0.5us)` terms. FFmpeg therefore never parses runtime command text, and that parse is the path whose corrupted, empty `crop y` argument segfaulted 6.1.1 in 31-07. The command lines are still generated and are now validated before use. `-nostdin` is set. Clips whose motion would exceed the 24,000-character cap are rendered in segments and joined. On both FFmpeg 6.1.1 and 9.0, framemd5 of the new render is identical to the old sendcmd render on all 600 frames of three clips. The post-fix 20-run CUDA stress on Linux had 20 clean runs, 0 retried and 0 failed.

## Why B2 (DEC-8)

31-13 classified F-07 as **C** because no replay crashed. Its core dumps of both 31-07 crashes show FFmpeg 6.1.1 reading honeyclip's complete, valid crop.cmd, after which two 8-byte words of its private heap copy were zeroed. That cut the last parsed command to `2.015 crop x 1173, crop y`, and vf_crop turned the empty argument into a NULL expression and a segfault. The user (DEC-8) accepted those dumps in place of the replay crash that Branch B normally requires and chose route B2, because it removes the failing path entirely: no sendcmd, no runtime parse, no NULL-expression path. B1 was not required first, since 0/30 replays crashed with or without `-filter_threads 1`. B5 (retry) was ruled out. A pre-write validator alone (Branch C) could not have caught F-07, because the corruption happens inside FFmpeg after a valid file is read.

## Branch B routes

| Route | Status | Reason |
|-------|--------|--------|
| B1 `-filter_threads 1` | not a prerequisite (DEC-8) | 31-13: 0/30 replays failed both with and without it; no evidence it changes anything |
| **B2 piecewise expression, no sendcmd** | **taken** | removes the runtime-command path the cores show failing; framemd5-identical to sendcmd; 20/20 clean |
| B3 static-crop segments | not used as the mechanism | a moving crop produces one step per 60 fps tick (1200 steps on the synthetic clip), so static segments would mean hundreds of renders. B2's fallback reuses only the *segmenting* idea, with a moving expression in each segment |
| B4 ffmpeg-hc for Linux | not taken | ffmpeg-hc lacks sendcmd, and B2 no longer needs it; would cost makeff on both hosts |
| B5 bounded retry | excluded (DEC-8) | no `renderWithRetry`; `grep -rn renderWithRetry src` is empty |

## Design

- `validateCropCommands(text, srcW, srcH, w, h)` checks every line. Each must match `T crop x X, crop y Y;`, with T a non-negative decimal that strictly increases, and integers X in 0..srcW-w and Y in 0..srcH-h. The crop size must fit the source. The first bad line is reported by 1-based number and content. reframe calls it on `cropCmds.commands` before building the filter, and on failure stops with `internal error: generated crop commands are invalid (line N: [...] ...); please report this`. The static crop x/y are clamped into range.
- `thresholdStr(us)` returns `us - 0.5 us` as a decimal string, e.g. 2.015 s gives `2.0149995`. sendcmd fired on the first frame whose pts, rounded to the nearest microsecond, is at or after the command time. `gte(t, T-0.5us)` selects exactly those frames.
- The expression is a balanced tree. The first builder emitted a flat sum, and FFmpeg 9.0 rejected it on the synthetic clips (`Failed to configure input pad on Parsed_crop_0`, exit 127, no crash). A probe found that 98 terms work and 99 fail. FFmpeg 8.0.1's eval.c has no such limit. Nesting gives depth log2(n) and avoids it.
- Fallback above the cap: `planCropSegments` splits at command times into segments whose crop filter each fits. Segment k covers startUs <= t < endUs and is rendered with `trim=end=<end+2s>,select='gte(t,..)*lt(t,..)',<crop>,scale,setpts=PTS-STARTPTS` as video only. The segments are then joined with `-f concat` and the input's first audio stream is copied in. Each segment decodes from the start of the clip up to its end, a cost paid only on this rare path. `HONEYCLIP_REFRAME_FILTER_CAP` can only lower the cap, never raise it; it exists to exercise this path in tests. If even a static segment cannot fit, reframe stops with an internal error. In practice: face4k_20s needs 424 characters, while the 20 s synthetic clip with constant large motion needs about 26,700, so long, busy clips will reach this path.

## Equivalence gate (hard gate): PASS

framemd5 of `sendcmd=f=crop.cmd,crop=...` against the new expression chain on face4k_20s. All 600 frames have distinct hashes, so every frame is checked.

| Clip | Commands | Windows FFmpeg 9.0 | Ubuntu FFmpeg 6.1.1 | Segmented (both) |
|------|----------|--------------------|---------------------|------------------|
| face4k (31-13 crop.cmd) | 18 | IDENTICAL 600/600 | IDENTICAL 600/600 | IDENTICAL (2 seg) |
| synthx (x 0..2626) | 1200 | IDENTICAL 600/600 | IDENTICAL 600/600 | IDENTICAL (4 seg) |
| synthxy (x and y) | 360 | IDENTICAL 600/600 | IDENTICAL 600/600 | IDENTICAL (4 seg) |

Expression value at each command timestamp, and 1 us before it: 0 mismatches for all three clips, and the same check is in the unit tests.

## Failure rates

| Run | cuda | cpu |
|-----|------|-----|
| 31-07 (sendcmd, Linux 6.1.1) | 2/27 failed (combined) | 0/20 |
| 31-13 baseline, F07-BASELINE (sendcmd) | 0/80 wrapped + 0/40 unwrapped = 0/120 | 0/20 |
| **31-14 post-fix (B2, unwrapped, Linux 6.1.1)** | **20 clean, 0 retried, 0 failed** | not run |

The post-fix runs contain no sendcmd and no crop.cmd in any log, and no retry lines. Because 31-13 could not reproduce F-07 at all (0/120), 20 clean runs cannot by themselves prove the fix statistically. What supports the fix is that the code path the cores implicate is gone. **The F-07 disposition (fixed or mitigated wording, per DEC-7) belongs to 31-15** and its 60-run stress.

## Tests

- RED (352a9806): with stubs, t_reframe_cropcmd had 7 ok and 16 failed.
- A second RED, added during GREEN: the flat-sum nesting test failed with a longest chain of 1001.
- GREEN: t_reframe_cropcmd has 24 ok, 0 failed on Windows and 24/0 on Linux. tests/unit.nim has 445 ok, 0 failed and is unchanged, including the existing generateCropCommands and renderReframe tests.
- The cases include the 31-13 line `2.015 crop x 1173, crop y`, rejected as line 4 of the core 559 string, along with empty, missing, non-numeric and out-of-range arguments, a missing `;`, bad or non-increasing timestamps, the generator's edge cases (equal timestamps, zero-length span, single keyframe), expression values per command, the cap refusal, the segment partition, and nesting depth.

## Smokes

- Windows: `honeyclip.exe reframe face4k_20s --strategy largest-face --gpu cuda` exits 0 with `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)`, 600 video and 938 audio frames, output at build/uat31/f07/win-smoke.mp4. The forced-segment run (cap 200) also exits 0: 3 segments joined, 600 frames plus audio.
- Linux: `nimble make` linked cleanly with 0 ranlib mentions, so F-08 stays fixed. The smoke exits 0 with `[gpu] backend: cuda` and 600/938 frames. The forced-segment run exits 0 with 3 segments and 600/938 frames.

## Commits

- 352a9806 test(31-14): F-07 crop command regression tests
- 11a2fdbe fix(31-14): validate reframe crop commands and handle F-07 (Branch B, route B2: no sendcmd)
- 659a264d docs(31-14): F-07 fix evidence (B2 equivalence gate, smokes, 20-run stress)

## Deviations from Plan

1. **[DEC-8 override] Route B2 instead of Branch C.** This follows the user decision; the plan's branch selection would have chosen C. B1 was skipped as a prerequisite and B5 excluded, both per DEC-8.
2. **[Rule 1 - Bug] Flat expression rejected by FFmpeg 9.0.** This was found by the gate's synthetic clips before the fix was committed. The terms are now a balanced tree, with a RED-first regression test.
3. **[Rule 2 - Correctness] Fallback above the cap is a segmented render, not sendcmd.** The plan allows sendcmd as a fallback only if B2 cannot cover the stress clip, and B2 covers face4k_20s with 424 of 24,000 characters. Long, busy clips would otherwise fail outright, which would be a functional regression. The segmented path is frame-hash identical on both FFmpeg versions and has a smoke on both hosts.
4. **[Rule 2] Validator stricter than the plan.** It also requires strictly increasing timestamps (the expression sums deltas in text order, and sendcmd sorted unstably) and rejects any target, command or argument count other than `crop x`, `crop y`.
5. **Test-only env knob `HONEYCLIP_REFRAME_FILTER_CAP`.** It can only lower the cap and is used to smoke the segment path.
6. **Two fixture fixes in my own RED tests before GREEN.** y motion was moved to a 1920x1200 source, because a full-height crop has y range 0..0. The generator's last 60 fps step lands at x=296, not 300. These were mistakes in the test fixtures, not weakened checks.
7. **First Linux run discarded.** nimble was not on the non-login PATH (make rc=127), so that run's smoke and stress used the old binary. They were rerun with PATH set and only the rerun is reported. That run's 6.1.1 equivalence results are valid, since they do not depend on honeyclip.
8. **State files not touched.** Per the orchestrator, STATE.md, ROADMAP.md, REQUIREMENTS.md and 31-UAT.md are unchanged.

## Left behind

- In the distro: `/home/uat/f07/b2eq/` (gate inputs and framemd5 files) and `/home/uat/f07/fix0/` (make.log, smoke and seg logs, stress/ run dirs without media, stress.txt). The stress driver deletes in/out media for passing runs, and /tmp outputs were removed.
- On Windows: build/uat31/f07/win-smoke.mp4, win-seg.mp4 and their logs (git-ignored). The equivalence helper is in the session scratchpad.
- No processes left running. The `Ubuntu` runner distro was never addressed, and `wsl --shutdown` was not used.

## Self-Check: PASSED

- FOUND: tests/ml/t_reframe_cropcmd.nim, evidence/26-3-f07-fix.log (SCRUB clean), validateCropCommands in compositor.nim, `validateCropCommands(` in reframe.nim
- FOUND: commits 352a9806, 11a2fdbe, 659a264d
- `grep -rn renderWithRetry src`: empty
- honeyclip.exe (10:15:20) is newer than compositor.nim (10:12:24); build/uat31/f07/win-smoke.mp4 exists
