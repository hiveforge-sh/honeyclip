# Phase 28 Plan 01: GPU-07 per-session CUDA VRAM, measured Summary

**Result: no measurable change: options not shipped (noise band 796 MiB).** Production appendCuda keeps no extra memory options; the option set is now selectable in code (`CudaMemOptions`, `ProductionCudaMem = NoCudaMemOptions`) so it can be revisited on a quiet GPU.

## Environment

RTX 3090 Ti, driver 621.47, CUDA 12.9, cuDNN 9.29, ONNX Runtime 1.30.1, native Windows 11. Env: CUDA_PATH=`C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v12.9`, HONEYCLIP_CUDA_DIR=`C:\Users\Preston\cudnn9\nvidia\cudnn\bin`, HONEYCLIP_ORT_DIR=`build/lib/ort`, HONEYCLIP_FACE_MODEL=`tests/fixtures/yunet/face_detection_yunet_2026may.onnx`.

## Method

Whole-GPU `nvidia-smi --query-gpu=memory.used` (per-process VRAM is [N/A] under WDDM). Per run: base = median of 5 samples
before launch, peak = max of samples taken in the background during the run (about one every 0.4 s, since each nvidia-smi
call takes about 0.35 s), delta = peak - base, 3 s pause between runs. The GPU was the normal desktop GPU (other apps were
not closed), so noise is large. Script: `tests/ml/vram_before_after.sh`; raw rows in `build/test-media/vram_report.md`.

## Before (unchanged appendCuda, `build/faces_harness.exe --gpu cuda`)

Idle band (nothing launched, 15 s, 41 samples): min 5736, max 6095, band 359 MiB.

| clip | run | base | peak | delta MiB |
|---|---|---|---|---|
| face720_10s | 1 | 6101 | 6457 | 356 |
| face720_10s | 2 | 6081 | 6483 | 402 |
| face720_10s | 3 | 6109 | 6401 | 292 |
| face720_10s | 4 | 6013 | 6372 | 359 |
| face720_10s | 5 | 6057 | 6359 | 302 |
| face4k_20s | 1 | 6084 | 6372 | 288 |
| face4k_20s | 2 | 6059 | 6352 | 293 |
| face4k_20s | 3 | 6061 | 6351 | 290 |
| face4k_20s | 4 | 6005 | 6386 | 381 |
| face4k_20s | 5 | 6042 | 6402 | 360 |

| clip | n | min | median | max |
|---|---|---|---|---|
| face720_10s | 5 | 292 | 356 | 402 |
| face4k_20s | 5 | 288 | 293 | 381 |

## Variants (`build/vram_probe.exe --variant <v>`, separate process per run)

Idle band during this block: min 7027, max 7087, band 60 MiB (25 samples). Baseline `none` drifted (base 6.9 to 8.1 GB) because other GPU programs were running.

| variant | clip | n | min | median | max | rc failures |
|---|---|---|---|---|---|---|
| none | 720p | 5 | 261 | 294 | 1057 | 0 |
| none | 4k | 3 | 320 | 756 | 817 | 0 |
| arena | 720p | 5 | 128 | 341 | 448 | 0 |
| arena | 4k | 3 | 318 | 403 | 704 | 0 |
| workspace | 720p | 5 | 263 | 313 | 565 | 0 |
| workspace | 4k | 3 | 296 | 388 | 412 | 0 |
| both | 720p | 5 | 215 | 299 | 521 | 0 |
| both | 4k | 3 | 227 | 341 | 400 | 0 |
| both-limit (512 MiB) | 720p | 5 | 88 | 306 | 384 | 0 |
| both-limit (512 MiB) | 4k | 3 | 147 | 305 | 456 | 0 |

Per-run deltas (MiB): none-720p 294/283/1057/680/261; none-4k 817/320/756; arena-720p 378/128/341/323/448; arena-4k 704/403/318; workspace-720p 313/315/565/272/263; workspace-4k 388/412/296; both-720p 299/312/255/215/521; both-4k 227/400/341; both-limit-720p 330/306/384/253/88; both-limit-4k 147/456/305.
ORT 1.30.1 accepted all three keys (no variant rejected). `gpu_mem_limit` was measured only, never a shipping candidate.

## Decision

Noise band N = max(idle-before 359, idle-variants 60, max-min of none-720p runs = 1057 - 261 = 796) = **796 MiB**.
A candidate qualifies if its 720p median is below the none-720p median (294) by more than N AND its 4k median is not above none-4k median (756) + N AND all runs exit 0. No candidate comes near: arena 341, workspace 313, both 299 are all at or above 294 on 720p (a reduction of more than 796 MiB is impossible given a 294 MiB median). Only the 4k medians are lower, but that is within the noise (none-4k has n=3 and a 320..817 spread). **None qualifies; production stays NoCudaMemOptions.** The measurable per-session CUDA delta is about 280-360 MiB, which is the CUDA context plus cuDNN/cuBLAS handles; the arena and workspace options do not reduce it for this small YuNet model.

## Parity (production = NoCudaMemOptions, harness rebuilt after the onnx.nim change)

- `HONEYCLIP_TEST_CUDA=1 bash tests/run_nim_test.sh tests/ml/t_cuda_parity.nim`: `parity: 5/5 inputs matched`, `RUN_NIM_TEST: rc=0` (the test prints no [OK] tokens, so ok=0; no SKIP line).
- `A=cpu B=cuda bash tests/ml/compare_backends.sh`: face720_10s frames=10 exact=7 within_tolerance=3 mismatched=0; face4k_20s frames=20 exact=12 within_tolerance=8 mismatched=0; `BACKENDS: PASS`.
- `EXPECT_CUDA=1 bash tests/ml/cli_gpu_smoke.sh` on the rebuilt `honeyclip.exe`: `failures: 0`.
- `bash tests/run_nim_test.sh tests/ml/t_cudamem.nim`: `RUN_NIM_TEST: rc=0 ok=6 failed=0`.

## After (production = unchanged, `build/faces_harness.exe --gpu cuda`)

Idle band: min 6251, max 6294, band 43 MiB (33 samples). The GPU was quieter during this run than in Before.

| clip | run | base | peak | delta MiB |
|---|---|---|---|---|
| face720_10s | 1 | 6263 | 6539 | 276 |
| face720_10s | 2 | 6278 | 6563 | 285 |
| face720_10s | 3 | 6254 | 6546 | 292 |
| face720_10s | 4 | 6255 | 6536 | 281 |
| face720_10s | 5 | 6231 | 6553 | 322 |
| face4k_20s | 1 | 6278 | 6561 | 283 |
| face4k_20s | 2 | 6262 | 6564 | 302 |
| face4k_20s | 3 | 6265 | 6605 | 340 |
| face4k_20s | 4 | 6260 | 6531 | 271 |
| face4k_20s | 5 | 6245 | 6530 | 285 |

| clip | n | min | median | max |
|---|---|---|---|---|
| face720_10s | 5 | 276 | 285 | 322 |
| face4k_20s | 5 | 271 | 285 | 340 |

Before vs after medians (356 -> 285 and 293 -> 285) differ only because production code is identical; the spread is measurement noise (the earlier idle band was 359 MiB).

## Deviations from Plan

- [Rule 3 - Blocking] `tests/run_nim_test.sh` is matched by the `tests/*` ignore rule in `.gitignore`, so it was added with `git add -f`.
- [Rule 1 - Bug] `vram_probe` first used `getopt`, which does not accept `--variant <value>` (space form); replaced by manual argument parsing before measuring.
- `nimble make` returned early again; waited for nim.exe/honeyclip.exe before running the smoke test (known machine behaviour).
- Other GPU programs were not closed (instructed), so Before and Variants blocks have a large noise band; stated above.

## Known Stubs

None.

## Self-Check: PASSED
