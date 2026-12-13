# Phase 26: GPU and Memory Wiring - Context

**Gathered:** 2026-12-12
**Status:** Ready for planning

<domain>
## Phase Boundary

Make the Phase 15 GPU and memory work real and used. Face detection gains an ONNX detector that runs through `loadModelWithProviders` (CUDA on Linux and Windows, CoreML on macOS) with an automatic CPU fallback that gives the same results; the ArcFace speaker-embedding model uses the same loader. ML (ONNX Runtime + face detection) is turned on for Windows builds instead of being stubbed. The face pipeline decodes on its own thread into a queue bounded by `maxQueueFrames`, using frames from the buffer pool, and a 4K run reports measured peak memory.

Closes v2.0 audit gap B3 (GPU-01, GPU-02, GPU-03, MEM-01, MEM-02).

**What the code shows today (scouted 2026-12-12):**
- Face detection is libfacedetection (`src/ml/facedetect.nim`), a CPU-only C/C++ CNN. It does not use ONNX, so Phase 15's GPU loader could never accelerate it.
- The only ONNX model is ArcFace (`src/tracking/embeddings.nim:40-41`), loaded with plain `loadModel` (no providers).
- `loadModelWithProviders` (`src/ml/onnx.nim:151`) and `newBufferPool` (`src/ml/buffer_pool.nim:33`) have no callers. `detectGpu` is used only by the proxy encoder (`src/render/proxy.nim:238`).
- There is no decode queue: `src/analyze/faces.nim` decodes and detects one frame at a time; `maxQueueFrames` (`faces.nim:491,561,616-622`) only logs an estimate; the buffer pool is a commented-out sketch (`faces.nim:624-637`).
- On Windows, `src/ml/onnx.nim:30`, `src/ml/facedetect.nim:17` and `src/ml/gpu_runtime.nim:20` are stubs; `-d:enable_ml` is set only when `build/lib/libfacedetection.a` exists (`honeyclip.nimble:46-47`), and no ML libraries are built on this machine.
- This dev machine has an NVIDIA GeForce RTX 3090 Ti and Docker installed.

</domain>

<decisions>
## Implementation Decisions

### GPU face detection
- **D-01:** Add an ONNX face detector (a small, well-known model such as YuNet or SCRFD — researcher picks, with licence suitable for redistribution-by-download) run through `loadModelWithProviders`. libfacedetection stays in the tree as the last-resort fallback.
- **D-02:** ArcFace embeddings also load through `loadModelWithProviders` with the same backend choice.
- **D-03:** With no GPU, run the **same ONNX detector on the CPU provider** so results match the GPU run (success criterion 2). libfacedetection is used only if the ONNX model or ONNX Runtime cannot be loaded, with a logged notice saying so.
- **D-04:** New option `--gpu auto|cuda|coreml|cpu` on the commands that run face analysis (at least `engage` and `reframe`; any other command that runs the face pipeline). `auto` (default) picks the best available backend and logs it (success criterion 1). An explicitly requested backend that is unavailable is a clear error (exit non-zero), not a silent fallback.

### Models
- **D-05:** Missing ONNX models (detector and ArcFace) are **downloaded on first use** from a pinned URL into the user cache, verified by SHA-256 before use; a hash mismatch deletes the file and fails clearly. If the download fails, fall back per D-03 and say why.
- **D-06:** Automated tests never hit the network: they use a local model fixture / pre-seeded cache, or skip with a clear reason.

### Windows ML
- **D-07:** Turn ML on for Windows. The Windows stubs in `onnx.nim`, `facedetect.nim` and `gpu_runtime.nim` are replaced with real implementations (or kept only as the fallback when the libraries are absent).
- **D-08:** ONNX Runtime for Windows comes from a **pinned official Microsoft ONNX Runtime GPU release** zip, downloaded by a nimble task, SHA-256 checked, with DLLs and headers placed under `build/`. No source build of ONNX Runtime.
- **D-09:** The ONNX Runtime DLLs are copied beside `honeyclip.exe` by `nimble make`, the same way the OpenSSL DLLs are (`copyOpenSslDlls` pattern in `honeyclip.nimble`).
- **D-10:** Windows GPU path is the **CUDA execution provider** (same as Linux), CPU fallback.
- **D-11:** CUDA/cuDNN are **not bundled**. honeyclip uses them if installed (PATH / `CUDA_PATH`); otherwise it logs why CUDA is unavailable and falls back to CPU (or errors if `--gpu cuda` was explicit).
- **D-12:** libfacedetection (the fallback detector) should build for Windows with MinGW if practical; if it can't without LTO problems, the Windows fallback when ONNX can't load is "no face detection" with a clear notice, and that is documented.

### Memory
- **D-13:** Add a **decode thread feeding a bounded queue** capped at `maxQueueFrames`; the detection side consumes from it. Frames come from the buffer pool (`acquire`/`release`), so the hot loop doesn't allocate per frame. Back-pressure: the decoder blocks when the queue is full.
- **D-14:** `maxQueueFrames` becomes a real limit (not just a log line); the logged estimate must match what is actually held.

### Proof
- **D-15:** CUDA is tested on this PC (RTX 3090 Ti): `engage`/`reframe` log the CUDA backend, faces match the CPU-provider run within a defined tolerance, and GPU vs CPU timings are reported.
- **D-16:** Linux is tested in a Docker container (CPU only, no GPU passthrough): ML wiring, `--gpu auto` → CPU fallback, and the bounded queue work on Linux. Use Docker only through its CLI with a throwaway container; don't touch the WSL runner distro.
- **D-17:** macOS/CoreML can't be tested here: code-reviewed only, and added to the manual (human UAT) test list.
- **D-18:** A 4K clip runs through `engage`/`reframe` and the measured peak memory is reported against the configured bound (success criterion 4).

### Decisions added after research (2026-12-12)
- **D-19:** The CUDA run on this PC (D-15) waits behind a human checkpoint. The user installs CUDA 12.8+ and cuDNN 9 themselves. Everything else is built and tested before that checkpoint.
- **D-20:** Only the YuNet detector (about 230 KB) downloads automatically. The ArcFace model (261 MB) downloads only when the user asks for it explicitly, for example with `--arcface auto`; it is never fetched by default.
- **D-21:** ONNX Runtime is pinned to **1.30.1**, using the official release assets for Windows x64 GPU, Linux x64 GPU and macOS arm64, each checked by SHA-256.
- **D-22:** Intel Macs are documented as unsupported for ONNX, because no official ORT build exists for them. They use the libfacedetection CPU fallback and show a notice.

### Claude's Discretion
- Which ONNX detector (YuNet vs SCRFD vs similar), input size, and score/NMS thresholds — chosen for accuracy close to or better than libfacedetection.
- Tolerance for "identical results" between CUDA and CPU providers (e.g. same face count per sampled frame, boxes within a few pixels / IoU threshold).
- Cache location for models, and the env var for overriding model paths (follow existing honeyclip conventions, e.g. `HONEYCLIP_*`).
- How the decode thread is implemented (std threads/channels vs malebolgia), as long as the bound and clean shutdown/error propagation are guaranteed.
- How CUDA availability is detected on Windows (attempt provider append and catch, DLL probe, etc.).

</decisions>

<canonical_refs>
## Canonical References

**Downstream agents MUST read these before planning or implementing.**

### Phase scope and gap evidence
- `.planning/ROADMAP.md` § Phase 26 — goal and 5 success criteria
- `.planning/REQUIREMENTS.md` — GPU-01, GPU-02, GPU-03, MEM-01, MEM-02
- `.planning/v2.0-MILESTONE-AUDIT.md` — gap B3 (Phase 15 unwired)

### Phase 15 (the work being wired in)
- `.planning/phases/15-performance-foundation/15-RESEARCH.md`
- `.planning/phases/15-performance-foundation/15-01-SUMMARY.md`, `15-02-SUMMARY.md`, `15-03-SUMMARY.md`
- `.planning/phases/15-performance-foundation/15-VERIFICATION.md`

### Code
- `src/ml/onnx.nim` — ORT FFI, Windows/no-ML stubs, `loadModelWithProviders`
- `src/ml/gpu_runtime.nim` — `detectGpu`, backend enum (Windows always CPU today)
- `src/ml/buffer_pool.nim` — the unused pool
- `src/ml/facedetect.nim` — libfacedetection binding (CPU)
- `src/analyze/faces.nim` — face pipeline, `maxQueueFrames`, buffer-pool sketch
- `src/tracking/embeddings.nim`, `src/tracking/tracker.nim` — ArcFace loading
- `src/render/proxy.nim` — current `detectGpu` user
- `honeyclip.nimble` — `enable_ml` flag, `makeml`/`makemlwin` tasks, `copyOpenSslDlls` pattern for shipping DLLs
- `./CLAUDE.md` — build notes (Windows ML stubbed, LTO limits)

</canonical_refs>

<code_context>
## Existing Code Insights

### Reusable Assets
- `loadModelWithProviders(env, modelPath, backend)` already appends CUDA_V2 / CoreML providers with CPU fallback on Linux/macOS.
- `BufferPool` with `acquire`/`release`/`available`/`resize` is implemented and unit-tested but unused.
- `detectGpu`/`logBackend` exist; Windows branch needs real detection.
- DLL shipping beside the exe already exists for OpenSSL (`copyOpenSslDlls`, skip-if-identical copy).
- Download-with-hash patterns: check Phase 21-23 (ComfyUI/ElevenLabs/Piper model handling) for an existing model download/cache helper before writing a new one.

### Integration Points
- `src/analyze/faces.nim` frame loop is where the decode thread, queue and pool plug in, and where the detector is called (`facedetect.detect` at `faces.nim:174`).
- `src/reframe/crop.nim` and `src/tracking/*` import `facedetect` types (`FaceRect`) — the ONNX detector should produce the same type.
- CLI options for `--gpu` go in the engage/reframe command parsers (`src/cmds/`).

</code_context>

<specifics>
## Specific Ideas

- The user's main machine is Windows with an RTX 3090 Ti, so Windows GPU support is the most valuable outcome of this phase, not an afterthought.
- Keep the download small: ship only ONNX Runtime DLLs, rely on an installed CUDA.

</specifics>

<deferred>
## Deferred Ideas

- DirectML provider for non-NVIDIA Windows GPUs (AMD/Intel) — possible later phase.
- Bundling CUDA/cuDNN for zero-install GPU use.
- GPU acceleration for other stages (decode via NVDEC, scoring) — out of scope.

</deferred>

---

*Phase: 26-gpu-and-memory-wiring*
*Context gathered: 2026-12-12*
