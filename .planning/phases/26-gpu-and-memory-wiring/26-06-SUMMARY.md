---
phase: 26-gpu-and-memory-wiring
plan: 06
subsystem: build
tags: [build, onnxruntime, windows, libfacedetection, dll-shipping]
requires: [26-01]
provides:
  - "nimble fetchort (pinned ORT 1.30.1, SHA-256 verified)"
  - "copyOrtDlls in nimble make; -d:enable_ort flag"
  - "libfacedetection on Windows (MinGW), linked on all platforms under enable_ml"
affects: [26-07]
key-files:
  modified: [honeyclip.nimble, nim.cfg, src/ml/facedetect.nim]
  created: [tests/ml/t_libfd.nim]
decisions:
  - "ORT never linked: nim.cfg has no onnxruntime/absl libs; loaded at run time (plan 26-07)"
  - "DLL copy skip uses build/ort-dlls.stamp (name, size, mtime of source via stat), not readFile"
requirements: [GPU-01, GPU-03]
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 06: ORT fetch, DLL shipping, Windows libfacedetection Summary

`nimble fetchort` pulls the pinned official ONNX Runtime 1.30.1 for the host, `nimble make` ships its DLLs beside honeyclip.exe, the ORT source build is gone, and libfacedetection now builds with MinGW and links on Windows.

## Commits
- 12e87155 feat(26-06): fetchort, enable_ort flag, copyOrtDlls, remove ORT source build and static link flags (Tasks 1 and 2 landed together)
- 1b572338 feat(26-06): libfacedetection on Windows, facedetect.nim fix, tests/ml/t_libfd.nim (Task 3)

## Verification
- `nimble fetchort`: downloaded the 362 MB gpu_cuda12 zip, hash verified; build/lib/ort holds onnxruntime.dll, onnxruntime_providers_shared.dll, onnxruntime_providers_cuda.dll plus VERSION `1.30.1 ...`; `ORT_API_VERSION` is 30; second run uses the cached archive.
- `nimble make`: honeyclip.exe rebuilt (enable_ml and enable_ort on), three DLLs copied beside it, gitignored; second run prints "ONNX Runtime DLLs are up to date". `./honeyclip.exe --help` and `info resources/SAR-2by3.mp4` work.
- tests/ml/t_libfd.nim with -d:enable_ml: `[OK]`. tests/unit.nim: 0 FAILED. nm shows `_Z14facedetect_cnnPhS_iii` (same mangling as Linux).
- Five SHA pins present; no `-lonnxruntime`/`-labsl` in nim.cfg; no onnxBuild/copyOnnxDependencies/v1.20.1.

## Deviations
1. [Rule 1 - Bug] `src/ml/facedetect.nim` parsing was wrong and never worked: `facedetect_cnn` returns a pointer (not a count), the buffer must be 0x20000 bytes (it allocated 0x9000, an overflow risk), and the records are 142 int16 per face (score*score*100, x, y, w, h, landmarks), not 6 int32. Rewrote parseResults and the return type; confidence is now score^2 (0..1). The t_libfd test caught it (box coordinates of 15 million).
2. [Rule 3] `checkMLDependencies` used `command -v`, which fails under NimScript on Windows; it now uses `where cmake` on Windows and skips pkg-config/python there.
3. [Rule 3] NimScript cannot import std/times (VM cast error), so the DLL stamp uses `stat -c '%s %Y'` through gorgeEx.
4. A stale `ml_sources/libfacedetection/build_cmake` from the old auto-editor checkout (wrong CMakeCache path, gitignored) was deleted so cmake could configure.
5. Tasks 1 and 2 share one commit (both edit honeyclip.nimble heavily and were written together).

## Notes for later plans
- `grep -c 'cudart' honeyclip.nimble` is 1: it is the pre-existing whisper pkg-config line for ENABLE_CUDA, not ORT bundling. No CUDA/cuDNN is downloaded or copied.
- `nimble fetchort` and `nimble makeml` print a spurious "Failed to execute task" error at the top of the output; the tasks succeed.
- ORT header is at build/include/onnxruntime/onnxruntime_c_api.h (ORT_API_VERSION 30); `-d:enable_ort` is set automatically when it exists. Env: HONEYCLIP_ORT_CPU=1 selects the CPU archive, HONEYCLIP_ORT_DIR overrides the DLL source dir.
- Windows build now has enable_ml on, so faces.nim gets real libfacedetection results on Windows.
- Intel macOS / non-x86_64 Linux: fetchort prints that ONNX is unsupported and exits 0 (not exercised here).

## Self-Check: PASSED
