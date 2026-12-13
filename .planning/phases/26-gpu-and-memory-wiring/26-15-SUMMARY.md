---
phase: 26-gpu-and-memory-wiring
plan: 15
subsystem: docs
tags: [docs, windows, uat]
requires: [26-13, 26-14]
key-files:
  modified: [README.md, PERFORMANCE.md, TROUBLESHOOTING.md]
  created: [.planning/phases/26-gpu-and-memory-wiring/26-HUMAN-UAT.md]
requirements: [GPU-01, GPU-02, GPU-03, MEM-01, MEM-02]
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 15: Documentation and human UAT Summary

README, PERFORMANCE and TROUBLESHOOTING now describe the shipped ML/GPU behaviour (Windows ML on via ONNX Runtime, `--gpu`, fallback chain, models, env vars, memory bound with the measured 4K numbers), and 26-HUMAN-UAT.md lists the CoreML, Intel Mac and optional Linux CUDA checks.

## Commits
- docs(26-15): Windows ML decision, --gpu, fallbacks, models, memory (README.md, PERFORMANCE.md, TROUBLESHOOTING.md)
- docs(26-15): human UAT list (CoreML, Intel Mac, Linux CUDA)

## What changed
- README.md: `nimble fetchort` / `nimble makeml` added to the build steps (macOS/Linux and Windows); stale "not available on Windows" note replaced; new `## Face detection and GPU` section (backends table, fallback chain with exact log strings, build, CUDA setup, macOS, models, env vars, memory, known limits). ArcFace documented as loaded via the GPU loader only with `reframe --arcface auto|PATH` (261 MB), embeddings not yet used by tracking.
- PERFORMANCE.md: Windows decision, GPU section rewritten to shipped state, new "Memory bound (4K)" table (peak 578-585 MiB, queue bound 30, pool 35.1 MiB), CPU/CUDA timing row left as a placeholder for 26-16.
- TROUBLESHOOTING.md: replaced both stale Windows ML entries; added CUDA unavailable (cudnn64_9.dll, Error 126/127, older CUDA on PATH), `--gpu cuda requested but CUDA is unavailable`, ONNX Runtime not found (HONEYCLIP_ORT_DIR, stray DLLs ignored), model download/checksum, Linux distro-FFmpeg engage audio issue; TOC updated.
- 26-HUMAN-UAT.md: 13 Expected lines across CoreML, Intel Mac, Linux CUDA.

Quoted log strings were checked against src/ml/backend.nim, src/ml/detector.nim, src/ml/framequeue.nim, src/analyze/faces.nim.

## Acceptance
- grep checks pass: `--gpu` in README, `nimble fetchort` in README and TROUBLESHOOTING, `CUDA unavailable` in TROUBLESHOOTING; zero stale "not available on Windows" matches in PERFORMANCE/TROUBLESHOOTING.
- No source changes, so no rebuild.

## Deviations
- README.md is not valid UTF-8 (legacy bytes); edited with line-number `sed` to preserve bytes. PERFORMANCE/TROUBLESHOOTING kept CRLF. TROUBLESHOOTING lost three emoji bullets in the replaced Windows entry.
- The README says the GPU timing and CUDA parity are pending (26-16).

## For the user: stale CLAUDE.md text (not edited)
The "Windows Native Build > Known limitations on Windows" section in CLAUDE.md is stale: ML is on (YuNet via ONNX Runtime 1.30.1 DLLs from `nimble fetchort`, libfacedetection fallback built with MinGW), LTO claim and "ML features are stubbed out" no longer apply, and the build steps should include `nimble fetchort` and `nimble makeml`. Also "Build Commands" should mention `nimble fetchort`.

## Notes for 26-16
- Fill the CPU vs CUDA timing row in PERFORMANCE.md "GPU Acceleration" table.
- Commands: `A=cpu B=cuda bash tests/ml/compare_backends.sh`, `GPU=cuda bash tests/ml/peakmem_4k.sh`.
- CUDA on this PC currently fails with Error 127 until CUDA 12.8+/cuDNN 9 precede the older CUDA 12.0 on PATH.

## Self-Check: PASSED
