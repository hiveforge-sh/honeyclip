---
phase: 26-gpu-and-memory-wiring
plan: 16
subsystem: ml
tags: [cuda, verification, onnxruntime]
requires: [26-15]
provides:
  - CUDA proof on RTX 3090 Ti (parity, timings, memory, fallback, ArcFace)
key-files:
  modified: [PERFORMANCE.md, tests/ml/t_embedder.nim]
decisions:
  - DefaultParity unchanged (maxEdgePx 2, maxScoreDiff 0.02, minIou 0.80); no mismatches on real CUDA
  - ArcFaceRawInput stays true
metrics:
  completed: 2026-12-14
---

# Phase 26 Plan 16: CUDA verification Summary

CUDA 12.9 + cuDNN 9.29.0.40 verified on the RTX 3090 Ti (driver 621.47, ORT 1.30.1): faces match the CPU run, `[gpu] backend: cuda` is logged, and auto falls back to CPU with a reason when CUDA is hidden.

Task 1 (human install) was completed by the user and the orchestrator. Task 2 results:

## Results

- `t_cuda_parity` (HONEYCLIP_TEST_CUDA=1): `parity: 5/5 inputs matched`; `timing: cpu 12.34 ms/frame, cuda 9.56 ms/frame, speedup 1.29x`.
- `compare_backends.sh` A=cpu B=cuda: `BACKENDS: PASS`.
  - 720p: frames=10 exact=7 within_tolerance=3 mismatched=0; cpu 735 ms vs cuda 988 ms (0.74x).
  - 4K: frames=20 exact=12 within_tolerance=8 mismatched=0; cpu 5668 ms vs cuda 5404 ms (1.05x).
- End to end on 4K 20 s (scratch copies): reframe cpu 9814 ms vs cuda 9946 ms; engage cpu 21422 ms vs cuda 21417 ms. GPU gives no real whole-command speedup (YuNet is tiny; decode dominates).
- CUDA 4K peak memory (`peakmem_4k.sh GPU=cuda`, PEAKMEM: PASS): engage 1262.2 MiB (20 s) / 1269.5 MiB (60 s); reframe 1353.7 / 1360.7 MiB; queue bound 30, pool 35.1 MiB. CPU for comparison: about 578 MiB.
- `cli_gpu_smoke.sh` EXPECT_CUDA=1: failures: 0 (`PASS: reframe --gpu cuda (CUDA expected)`).
- `--gpu auto` on 4K logs `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)` for both engage and reframe, each followed by a `Face detection: peak memory` line.
- Fallback: with HONEYCLIP_CUDA_DIR and CUDA_PATH unset and PATH holding only Pieces OS (CUDA 12.4, no cuDNN 9), `--gpu auto` logs `[gpu] backend: cpu (CUDA unavailable: ... Error loading ...onnxruntime_providers_cuda.dll ... Error 127 ...)`. Harness on that run vs CUDA: exact=7 within_tolerance=3 mismatched=0.
- ArcFace (real model, user approved): `reframe --gpu cuda --arcface auto` logs `ArcFace: loaded on cuda`. Same crop CPU vs CUDA cosine similarity 0.9999998654 (expect > 0.99).

## Tolerance and preprocessing

No change to DefaultParity (actual is maxEdgePx 2, maxScoreDiff 0.02, minIou 0.80, from commit 821decf5, not 0.95 as the plan text says). Real CUDA run had zero mismatches. ArcFaceRawInput stays true (settled earlier on CPU: raw input discriminates, (x-127.5)/128 collapses to ~0.96).

## Deviations

- [Rule 2] `tests/ml/t_embedder.nim`: added an opt-in CUDA step (HONEYCLIP_TEST_CUDA=1) to the real ArcFace test that records and checks CPU vs CUDA similarity. Not in the plan's file list but needed to produce the number.
- Commit trailer uses "Claude Opus 5.5" as instructed by the orchestrator.

## Commits

See git log for `docs(26-16)` / `test(26-16)`.

## Self-Check: PASSED
