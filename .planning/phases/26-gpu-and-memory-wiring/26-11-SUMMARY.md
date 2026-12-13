---
phase: 26-gpu-and-memory-wiring
plan: 11
subsystem: cli
tags: [cli, gpu-option]
requires: [26-10]
provides:
  - "--gpu auto|cuda|coreml|cpu on engage, reframe, analyze, chapters, clips, broll"
  - "GpuHelpLine const in src/ml/backend.nim"
  - "tests/ml/cli_gpu_smoke.sh"
key-files:
  modified: [src/ml/backend.nim, src/cmds/engagement.nim, src/cmds/reframe.nim, src/cmds/analyze.nim, src/cmds/chapters.nim, src/cmds/clips.nim, src/cmds/broll.nim]
  created: [tests/ml/cli_gpu_smoke.sh]
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 11: --gpu CLI option Summary

`--gpu auto|cuda|coreml|cpu` is parsed with `parseGpuChoice` in all six face-pipeline commands and passed to `analyzeEngagement(gpu = gpu)` (reframe: `FaceAnalysisParams.gpu`). The CLI smoke matrix passes on the fresh honeyclip.exe.

## Commits
- 009fdf11 feat(26-11): --gpu option in six commands
- 62247f9b test(26-11): cli_gpu_smoke.sh

## Results
- `nim check` clean; `nimble make` built honeyclip.exe (115 MB, fresh).
- `bash tests/ml/cli_gpu_smoke.sh`: 12 PASS, 0 FAIL (bogus value, coreml, cpu, auto, reframe cpu, reframe cuda-unavailable, six --help checks). EXPECT_CUDA unset.

## Deviations
- Help text in each command is a literal line identical to `GpuHelpLine` (triple-quoted help strings cannot interpolate the const), so `grep -l GpuHelpLine src/cmds/*.nim` is 0, not 6. The const exists in backend.nim for future use. Behaviour and the `--help` checks are unaffected.
- broll help adds a second line clarifying that `--backend` picks the B-roll provider.

## Notes for next plans
- `reframe --gpu cuda` here exits non-zero with "--gpu cuda requested but CUDA is unavailable"; at 26-16 run the script with `EXPECT_CUDA=1`.
- The smoke script uses `engage --no-transcript` and copies the clip into a temp dir, so no cache or engage.json files are left in the repo.
- No Known Stubs; no new threat surface beyond the plan's threat model.

## Self-Check: PASSED
