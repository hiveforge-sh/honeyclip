---
phase: 26-gpu-and-memory-wiring
plan: 14
subsystem: testing
tags: [4k, peak-memory, parity-tooling]
requires: [26-11, 26-12]
provides:
  - tests/ml/peakmem_4k.sh (4K peak-memory measurement + growth assertion)
  - tests/ml/compare_faces.nim (per-frame facesMatch comparison of two harness JSONs)
  - tests/ml/compare_backends.sh (A-vs-B backend comparison with timings)
key-files:
  created: [tests/ml/peakmem_4k.sh, tests/ml/compare_faces.nim, tests/ml/compare_backends.sh]
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 14: 4K peak memory and backend comparison tooling Summary

4K peak memory for engage and reframe is flat (about 580 MiB) between 20 s and 60 s clips, and a CPU-vs-CPU-self-tested backend comparison tool is ready for the 26-16 CUDA checkpoint.

## Peak memory (D-18, success criterion 4)

Run: `bash tests/ml/peakmem_4k.sh`, CPU (`--gpu auto`, no CUDA on this PC), honeyclip.exe rebuilt after 26-13, committed YuNet fixture, scratch copy per run.

| command | clip | peak MiB | queue bound | pool MiB | max in flight | seconds |
|---|---|---|---|---|---|---|
| engage | face4k_20s | 578.4 | 30 | 35.1 | 1 | 6 |
| engage | face4k_60s | 584.5 | 30 | 35.1 | 1 | 17 |
| reframe | face4k_20s | 578.7 | 30 | 35.1 | 1 | 11 |
| reframe | face4k_60s | 585.2 | 30 | 35.1 | 1 | 33 |

`PEAKMEM: PASS`. Growth 60 s vs 20 s: engage +1.1%, reframe +1.1% (limit 15%). Max in flight (1) is far below the queue bound (30 frames). Report: build/test-media/peakmem_report.md (gitignored). The peak is dominated by the process baseline (ORT/ffmpeg), not the frame queue (pool is 35 MiB at 4K).

Engage was run with `--no-transcript` (faces and motion only) to avoid whisper.

## Backend comparison

- compare_faces: aligns by frameIndex, uses facesMatch with DefaultParity; a mismatching frame is tolerated only if every face lacking an in-tolerance partner has confidence < YuNetScoreThreshold + 0.05 and tolerated frames are <= 1%. Exit 0/1, 2 on malformed input (T-26-47).
- `A=cpu B=cpu bash tests/ml/compare_backends.sh`: `BACKENDS: PASS` (face720_10s: frames=10 exact=10; face4k_20s: frames=20 exact=20; mismatched=0 both).
- `A=cpu B=cuda`: `BACKENDS: FAIL ... --gpu cuda requested but CUDA is unavailable: ... onnxruntime_providers_cuda.dll (Error 127)` as expected before the CUDA install.

## Commits
- bad0b0af test(26-14): 4K peak-memory script for engage and reframe
- c07d27ff test(26-14): compare_faces and compare_backends tooling

## Deviations from Plan
- [Rule 3] Rebuilt honeyclip.exe (stale vs 26-13 faces.nim change) and build/faces_harness.exe before measuring; neither is tracked.
- compare_backends.sh writes `<clip>.A.<backend>.json` / `.B.<backend>.json` (side-tagged) so A=B self-tests do not overwrite the same file.
- Windows harness progress output pads stderr with spaces; the failure reason is taken from the last non-blank line.

## Notes for 26-15 / 26-16
- For CUDA: `A=cpu B=cuda bash tests/ml/compare_backends.sh` (needs working onnxruntime_providers_cuda.dll plus CUDA/cuDNN on PATH; currently Error 127 on this PC). Output JSON under build/test-media/parity/. Tolerances in DefaultParity may be tuned after the first run.
- `GPU=cuda bash tests/ml/peakmem_4k.sh` re-measures memory on CUDA.
- Unit tests were not changed; no src changes in this plan.

## Self-Check: PASSED
Files exist; commits bad0b0af and the compare-tooling commit are in git log.
