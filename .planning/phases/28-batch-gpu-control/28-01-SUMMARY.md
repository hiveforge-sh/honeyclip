# Phase 28 Plan 01: GPU-07 per-session CUDA VRAM, measured Summary

(Written incrementally; completed in Task 3.)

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
