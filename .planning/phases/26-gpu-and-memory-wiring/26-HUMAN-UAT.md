---
phase: 26-gpu-and-memory-wiring
status: pending
created: 2026-12-12
---

# Phase 26 Human UAT

Checks this Windows PC cannot run. Record the result under each step.

## 1. CoreML on Apple Silicon (GPU-02, D-17)

Needs an Apple Silicon Mac.

1. Build: `nimble fetchort` (downloads onnxruntime-osx-arm64-1.30.1), then `nimble makeml`, then `nimble make`.
   Expected: `nimble fetchort` finishes with no "no official build" message; `honeyclip` builds.
   Result: ____

2. Run on a fresh copy of a clip with a visible face: `honeyclip reframe clip.mp4 --gpu coreml --strategy largest-face`.
   Expected: the log shows `[gpu] backend: coreml (Apple Neural Engine/GPU)`, exit code 0, and a 9:16 output that follows the face.
   Result: ____

3. Run the same on another fresh copy with `--gpu cpu`, then compare: `A=cpu B=coreml bash tests/ml/compare_backends.sh`.
   Expected: `BACKENDS: PASS` (face counts and boxes within the tolerances in `tests/ml/compare_faces.nim`). If it fails, note the frames and tune `DefaultParity` only if the differences are tiny box shifts.
   Result: ____

4. Compare timings from step 3.
   Expected: CoreML is not slower than CPU. If it is, record it: the dynamic-shape model may fall back to the CPU inside CoreML (RESEARCH Pitfall 14). That is acceptable but must be written down.
   Result: ____

5. `--gpu auto` on the same machine.
   Expected: logs `[gpu] backend: coreml (...)`.
   Result: ____

## 2. Intel Mac notice (D-22)

Needs an Intel Mac.

1. `nimble fetchort`.
   Expected: prints `ONNX Runtime has no official build for this platform (Intel macOS or non-x86_64 Linux); honeyclip will use the libfacedetection CPU fallback` and does not fail.
   Result: ____

2. `nimble makeml`, `nimble make`, then `honeyclip engage clip.mp4 --no-transcript` (or `reframe clip.mp4 --strategy largest-face`).
   Expected: the log shows `[gpu] backend: none (ONNX Runtime unavailable: ...)` and a notice `ONNX face detector unavailable (...); using libfacedetection (CPU)`; the command finishes and faces are found.
   Result: ____

3. `honeyclip reframe clip.mp4 --gpu coreml`.
   Expected: exits non-zero with `--gpu coreml requested but CoreML is unavailable: CoreML is only available on macOS (Apple Silicon)`.
   Result: ____

## 3. Optional: Linux with an NVIDIA GPU (GPU-01)

Needs a Linux machine with an NVIDIA GPU, driver, CUDA 12.8+ and cuDNN 9. (The Docker proof ran on the CPU only.)

1. Leave `HONEYCLIP_ORT_CPU` unset, run `nimble fetchort` (the gpu_cuda12 tgz), `nimble makeml`, `nimble make`.
   Expected: build succeeds.
   Result: ____

2. `honeyclip reframe clip.mp4 --gpu cuda --strategy largest-face` on a fresh copy.
   Expected: logs `[gpu] backend: cuda (<device name>)`, exit code 0.
   Result: ____

3. `A=cpu B=cuda bash tests/ml/compare_backends.sh`.
   Expected: `BACKENDS: PASS`.
   Result: ____

4. `GPU=cuda bash tests/ml/peakmem_4k.sh`.
   Expected: `PEAKMEM: PASS`; peak is about the CPU figure (580 MiB at 4K) plus CUDA runtime overhead, flat between 20 s and 60 s.
   Result: ____

5. Optional: libfacedetection on Linux and `engage` with a whisper model were also not exercised in Docker; run `honeyclip engage clip.mp4` with a whisper model and `HONEYCLIP_ORT_DIR=/nonexistent honeyclip reframe clip.mp4 --strategy largest-face`.
   Expected: engage completes; the second run logs the libfacedetection notice and finds faces.
   Result: ____
