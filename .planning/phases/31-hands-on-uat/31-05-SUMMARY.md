---
phase: 31-hands-on-uat
plan: 05
subsystem: uat
tags: [uat, brand, deepfilternet, cuda, windows]
requires: [31-04]
provides:
  - 19-2 pass, 22-1 pass (live re-run), 26-3 Windows CUDA stand-in recorded
key-files:
  created:
    - .planning/phases/31-hands-on-uat/uat_brand.py
    - .planning/phases/31-hands-on-uat/evidence/19-2-order.log
    - .planning/phases/31-hands-on-uat/evidence/22-1-local-dfn.log
    - .planning/phases/31-hands-on-uat/evidence/26-3-windows-cuda.log
  modified:
    - .planning/phases/31-hands-on-uat/31-UAT.md
metrics:
  completed: 2026-12-17
---

# Phase 31 Plan 05: Brand order, DeepFilterNet, Windows CUDA Summary

19-2 and 22-1 pass; the 26-3 Windows CUDA stand-in passes steps 2-5 and leaves the 26-3 Status for plan 07.

## Results

- **19-2 pass.** `uat_brand.py order` ran a branded batch with a tripwire ffmpeg/ffprobe as the only PATH entries. The tripwire was never called, and ffmpeg-hc sat beside the app copy. Frames: red (253,0,0) at 1.0 s, testsrc grey at 3.01 s, blue (0,0,254) at 5.06 s. The output is 6.060 s against a 6.020 s sum. `ORDER: PASS`.
- **22-1 pass (re-run, not carried).** Piper speech with pink noise, run through `enhance --backend=local` on the dfn-venv. Speech-to-noise gap: input 23.0 dB, FFmpeg-only 29.1 dB, DeepFilterNet 40.5 dB, at -16.0 LUFS. Mono and duration were kept. Measured, not listened to.
- **26-3 Windows CUDA (Status left pending for plan 07).** All five steps pass on the RTX 3090 Ti:
  - step 2: `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)`;
  - step 3: `BACKENDS: PASS`;
  - step 4: `PEAKMEM: PASS` (peak 1262 to 1360 MiB);
  - step 5a: engage with whisper base.en completes;
  - step 5b: the libfacedetection notice appears only on an exe copy without the ORT DLLs (see F-05).

## CUDA Error 127 classification

The first `--gpu cuda` run in the agent shell failed with Error 127. Classification: **environment gap, not a product bug, not a blocker.** Windows CUDA is supported and works.

- `onnxruntime_providers_cuda.dll` imports cudart64_12, cublas64_12 and cublasLt64_12. It does not import cuDNN at load time.
- `C:\Program Files\Pieces OS` (PATH entry 37) holds older CUDA 12.4-era DLLs (cudart 12040, cublas 1242). They come before CUDA 12.9 and 12.8 on PATH and lack procedures ORT 1.30.1 needs.
- `CUDA_PATH` is set in the Machine registry (CUDA 12.9) but empty in the agent shell's process environment. honeyclip's own prepend of `%CUDA_PATH%\bin` could not act.
- Each of these gives `[gpu] backend: cuda` with exit 0:
  - PATH without the Pieces entry;
  - `HONEYCLIP_CUDA_DIR` set;
  - `CUDA_PATH` set;
  - a fresh registry environment.
- CUDA 12.8 and 12.9 and cuDNN 9.29 (CUDA 12.9 build) are installed. Nothing needs installing. A new shell, or `HONEYCLIP_CUDA_DIR`, is enough. The README already documents the Pieces OS case.

## Findings added (31-UAT.md Section 5)

- F-04, cosmetic (deferred): the Error 127 environment gap above.
- F-05, cosmetic (deferred): the step-5 `HONEYCLIP_ORT_DIR` wording does not force the libfacedetection fallback on Windows, because onnxruntime.dll sits beside the exe. CUDA also showed no speedup over CPU (0.79x at 720p, 1.03x at 4K 20 s).

No blockers.

## Deviations

- Step 5b was run on an exe copy without the ORT DLLs, to make the fallback testable. The in-place run is also recorded.
- 22-1 first measured with noise too quiet or too loud, so the mix level was adjusted. Only the final run is logged.

## Commits

- 6bcd94ae: 19-2 and 22-1
- d78ee3db: 26-3 Windows CUDA and findings

## Self-Check: PASSED

Logs, `uat_brand.py` and both commits exist. `check_uat.py --counts` and `--scan` exit clean. STATE.md and ROADMAP.md were not touched.
