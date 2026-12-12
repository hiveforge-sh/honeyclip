# Phase 26: GPU and Memory Wiring - Discussion Log

> **Audit trail only.** Do not use as input to planning, research, or execution agents.
> Decisions are captured in 26-CONTEXT.md — this log preserves the alternatives considered.

**Date:** 2026-12-12
**Phase:** 26-gpu-and-memory-wiring
**Areas discussed:** GPU for face detection, Windows ML support, Memory: queue and buffer pool, How GPU paths get proven

Context presented before questions: face detection is libfacedetection (CPU-only C library, not ONNX); the only ONNX model is ArcFace, loaded without providers; there is no decode queue; ML is stubbed on Windows and not built on this machine; this PC has an RTX 3090 Ti.

---

## GPU for face detection

| Option | Description | Selected |
|--------|-------------|----------|
| Add ONNX detector | ONNX face detector (YuNet/SCRFD) via GPU loader, libfacedetection as fallback | ✓ |
| GPU for speaker model only | Only ArcFace on GPU; reword GPU-01/02 | |

| Option (missing model) | Description | Selected |
|--------|-------------|----------|
| Download on first use | Pinned URL, SHA-256 verified, cached | ✓ |
| Manual download only | Print where to get it, fall back to CPU detector | |

| Option (CPU fallback) | Description | Selected |
|--------|-------------|----------|
| Same ONNX model on CPU | Identical results; libfacedetection only if ONNX can't load | ✓ |
| libfacedetection on CPU | Faster on CPU, results can differ | |

| Option (backend choice) | Description | Selected |
|--------|-------------|----------|
| Add --gpu auto\|cuda\|coreml\|cpu | Auto default, explicit choice errors if unavailable | ✓ |
| Automatic only | No user control | |

## Windows ML support

| Option | Description | Selected |
|--------|-------------|----------|
| Turn ML on for Windows | Prebuilt ORT DLLs beside exe, libfacedetection via MinGW | ✓ |
| Keep Windows stubbed | Document it | |

| Option (Windows GPU) | Description | Selected |
|--------|-------------|----------|
| CUDA, CPU fallback | Same provider as Linux; needs CUDA/cuDNN | ✓ |
| DirectML, CPU fallback | Any DX12 GPU, slower on NVIDIA | |
| CPU only on Windows | No GPU speed-up | |

| Option (CUDA DLLs) | Description | Selected |
|--------|-------------|----------|
| Use installed CUDA | Ship only ORT DLLs; fall back to CPU if CUDA missing | ✓ |
| Bundle them | +1-2 GB beside exe | |

| Option (ORT source) | Description | Selected |
|--------|-------------|----------|
| Pinned official release | nimble task downloads zip, SHA-256 checked | ✓ |
| Build from source | Slow, fragile on Windows | |

## Memory: queue and buffer pool

| Option | Description | Selected |
|--------|-------------|----------|
| Decode thread + bounded queue | Capped at maxQueueFrames, frames from buffer pool | ✓ |
| Keep one-at-a-time | Pool for scaled copy, prove bound by measurement | |

## How GPU paths get proven (multi-select)

| Option | Description | Selected |
|--------|-------------|----------|
| CUDA tested on this PC | RTX 3090 Ti, backend logged, faces match CPU, timings | ✓ |
| Linux tested in Docker | CPU-only container: wiring, fallback, queue bound | ✓ |
| macOS as manual check | CoreML code-reviewed, on manual test list | ✓ |
| 4K peak memory reported | Measured against the bound | ✓ |

## Claude's Discretion

- Detector choice and thresholds; GPU-vs-CPU result tolerance; model cache location and override env var; decode-thread implementation; Windows CUDA detection method.

## Deferred Ideas

- DirectML for AMD/Intel GPUs; bundled CUDA/cuDNN; GPU decode (NVDEC) and other GPU stages.
