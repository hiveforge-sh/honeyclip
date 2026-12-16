---
phase: 30-brand-steps-off-external-ffmpeg
plan: 03
subsystem: analyze
tags: [faces, fps, filter-chain, regression, D-03]
requires: [30-01]
provides:
  - FaceFpsPrefilter compile-time gate (false)
  - pure faceFilterChain proc
  - tests/ml/t_face_fps_gate.nim
affects: [30-13]
tech-stack:
  added: []
  patterns: [compile-time gate instead of a filter-availability probe]
key-files:
  created:
    - tests/ml/t_face_fps_gate.nim
  modified:
    - src/analyze/faces.nim
decisions:
  - "The face fps prefilter is gated by const FaceFpsPrefilter = false and never by avfilter_get_by_name(\"fps\") (D-03)"
  - "The --disable-inline-asm swscale fix from 30-01 does not change face output: the face caches are byte-identical to the pre-Phase-30 exe"
metrics:
  duration: "about 45 min"
  completed: 2026-12-16
requirements: [BRAND-05]
---

# Phase 30 Plan 03: Face fps gate Summary

Face analysis now builds its filter chain with a pure `faceFilterChain`. The `fps=` prefilter is gated by `const FaceFpsPrefilter = false`, no longer by a probe for the filter. The rebuilt FFmpeg links `fps` (the test prints `INFO fps filter present: true`), but the face chain stays `scale=-1:H,format=bgr24[,scdet=t=X]`, exactly as before Phase 30.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 (RED) | Failing gate test | 0a54f823 |
| 1 (GREEN) | FaceFpsPrefilter + faceFilterChain; hasFpsFilter removed | a6188673 |
| 2 | Regression after the relink | no code change needed (evidence below) |

## Evidence

### Task 1
- RED: `Error: undeclared identifier: 'FaceFpsPrefilter'` (no binary).
- GREEN: `RUN_NIM_TEST: rc=0 ok=5 failed=0`, `INFO fps filter present: true`, and `gate-ok` printed.

### Task 2: library state
- `grep -c "ff_vf_fps," filter_list.c` returns 1, so the **rebuilt libraries** were used: those from 30-01, including `--disable-inline-asm`.
- honeyclip.exe was rebuilt at 10:56:12, after the GREEN commit at 10:44:04. Log: `build/make-30-03.log`.

### Task 2: regression suites
Offline YuNet model, CPU. Logs: `build/regress-30-03-pregate.log` and `build/regress-30-03-postgate.log`.

| Test | Phase 29 | Pre-gate (rebuilt libs, fps active) | Post-gate (rebuilt libs, gate off) |
|------|----------|--------------------------------------|------------------------------------|
| t_facecache | rc=0 (found==1, cutSamples==3) | rc=0 ok=19 | rc=0 ok=19 |
| t_reid_tracker | rc=0 | rc=0 ok=25 | rc=0 ok=25 |
| t_reframe_follow | rc=0 | rc=0 ok=10 | rc=0 ok=10 |
| t_reid_fixture (CPU, not skipped) | IoU 6 sw / ArcFace 0 sw, 6 re-IDs, 0 merges, obs 43, unassigned 5, embedCalls 8, cutSamples 3 | identical | identical |

The ok counts are higher than in the 29-05/29-03 SUMMARYs (15 and 20). Tests were added after Phase 29 closed. All of them pass in both states.

### Separating the two possible causes (fps gate vs the swscale fix)
The suite counters above are coarse, so I measured at the box level.

**1. fps prefilter effect** (same rebuilt libs, code before and after the gate)
- A temporary diagnostic (not committed) fingerprinted every `faces()` sample: frame index, timestamp, then x, y, w, h, confidence and trackId for each box.
- Clips: face720_10s, face2speakers_28s and face1080r_10s, each with tracking off and with IoU.
- Pre-gate was deterministic across two runs.
- **Pre-gate vs post-gate differ on all 6 runs.** Sample counts, face counts, frame indexes and timestamps are the same, but boxes move by 1-2 px and confidence by about 0.001-0.0015. Example from face720_10s at t=0: `[351,59,89,109,0.9419]` with fps against `[351,59,90,109,0.9417]` without.
- So, as Pitfall 6 predicted, the fps prefilter changed face sampling once the rebuild linked `fps`. The change was too small to move any test counter.
- Files: `build/facefp-{pregate,postgate}-*.txt`.

**2. Library rebuild and swscale effect** (old libs vs new libs, both without fps)
- I ran `honeyclip reframe <clip> --strategy largest-face --gpu cpu` on the three clips with two binaries:
  - the pre-Phase-30 honeyclip.exe (`honeyclip-backup-pre30`: old libs, no fps filter);
  - the new post-gate honeyclip.exe.
- Both binaries used the same DLLs.
- **The `.honeyclip/*faces.bin` caches are byte-identical** for all three clips (`cmp` shows no difference; sizes 286, 1150 and 286 bytes). Only the file names differ, because the cache key includes the copy's mtime.
- So the swscale fix (`--disable-inline-asm`) does not change face output on these fixtures. The face scale and format path does not hit the miscompiled MMXEXT path, or hits it identically.

**Conclusion.** With the gate, face analysis on the rebuilt libraries reproduces the pre-Phase-30 output bit for bit. Without the gate it would have drifted slightly, and the fps filter alone would have caused that drift. No thresholds were touched.

### Wave checks
- tests/unit.nim: `RUN_NIM_TEST: rc=0 ok=447 failed=0`.
- `python tests/test_batch.py -k brand`: 17 tests, OK (322 s).

## Deviations from Plan
- **Extra evidence (not in the plan):** the pre-gate baseline, the box-level fingerprint and the old-vs-new exe cache comparison, added to separate the fps-gate cause from the swscale-fix cause. The diagnostic `tests/ml/tmp_facefp.nim` was deleted and never committed.
- **Task 2 needed no code change,** so it has no task commit. Its evidence is in this SUMMARY.

## TDD Gate Compliance
The RED commit `test(30-03)` (0a54f823) comes before the GREEN commit `feat(30-03)` (a6188673).

## Known Stubs
None.

## Threat Flags
None. T-30-05 is mitigated: the compile-time gate plus an exact-chain unit test.

## Leftovers
- `build/facefp-*.txt`, `build/regress-30-03-*.log` and `build/make-30-03.log` (build/ is ignored).
- The scratchpad `oldnew/` dir holds the old/new exe comparison.

## Self-Check: PASSED
- Commits 0a54f823 and a6188673 exist.
- tests/ml/t_face_fps_gate.nim exists, and src/analyze/faces.nim contains `FaceFpsPrefilter` and `faceFilterChain(`.
