# Phase 26: GPU and Memory Wiring - Research

**Researched:** 2026-12-12
**Domain:** ONNX Runtime (C API) from Nim/MinGW, ONNX face detection (YuNet), execution-provider selection with CPU fallback, threaded bounded decode queue, peak-memory measurement
**Confidence:** MEDIUM-HIGH (model pins, ORT release assets, header/API facts, YuNet decoding, libfacedetection-on-MinGW and Linux/Docker build were verified by running them; CUDA execution on this PC is NOT yet verified because this machine has no CUDA/cuDNN installed)

<user_constraints>
## User Constraints (from CONTEXT.md)

### Locked Decisions

**GPU face detection**
- **D-01:** Add an ONNX face detector (a small, well-known model such as YuNet or SCRFD — researcher picks, with licence suitable for redistribution-by-download) run through `loadModelWithProviders`. libfacedetection stays in the tree as the last-resort fallback.
- **D-02:** ArcFace embeddings also load through `loadModelWithProviders` with the same backend choice.
- **D-03:** With no GPU, run the **same ONNX detector on the CPU provider** so results match the GPU run (success criterion 2). libfacedetection is used only if the ONNX model or ONNX Runtime cannot be loaded, with a logged notice saying so.
- **D-04:** New option `--gpu auto|cuda|coreml|cpu` on the commands that run face analysis (at least `engage` and `reframe`; any other command that runs the face pipeline). `auto` (default) picks the best available backend and logs it (success criterion 1). An explicitly requested backend that is unavailable is a clear error (exit non-zero), not a silent fallback.

**Models**
- **D-05:** Missing ONNX models (detector and ArcFace) are **downloaded on first use** from a pinned URL into the user cache, verified by SHA-256 before use; a hash mismatch deletes the file and fails clearly. If the download fails, fall back per D-03 and say why.
- **D-06:** Automated tests never hit the network: they use a local model fixture / pre-seeded cache, or skip with a clear reason.

**Windows ML**
- **D-07:** Turn ML on for Windows. The Windows stubs in `onnx.nim`, `facedetect.nim` and `gpu_runtime.nim` are replaced with real implementations (or kept only as the fallback when the libraries are absent).
- **D-08:** ONNX Runtime for Windows comes from a **pinned official Microsoft ONNX Runtime GPU release** zip, downloaded by a nimble task, SHA-256 checked, with DLLs and headers placed under `build/`. No source build of ONNX Runtime.
- **D-09:** The ONNX Runtime DLLs are copied beside `honeyclip.exe` by `nimble make`, the same way the OpenSSL DLLs are (`copyOpenSslDlls` pattern in `honeyclip.nimble`).
- **D-10:** Windows GPU path is the **CUDA execution provider** (same as Linux), CPU fallback.
- **D-11:** CUDA/cuDNN are **not bundled**. honeyclip uses them if installed (PATH / `CUDA_PATH`); otherwise it logs why CUDA is unavailable and falls back to CPU (or errors if `--gpu cuda` was explicit).
- **D-12:** libfacedetection (the fallback detector) should build for Windows with MinGW if practical; if it can't without LTO problems, the Windows fallback when ONNX can't load is "no face detection" with a clear notice, and that is documented.

**Memory**
- **D-13:** Add a **decode thread feeding a bounded queue** capped at `maxQueueFrames`; the detection side consumes from it. Frames come from the buffer pool (`acquire`/`release`), so the hot loop doesn't allocate per frame. Back-pressure: the decoder blocks when the queue is full.
- **D-14:** `maxQueueFrames` becomes a real limit (not just a log line); the logged estimate must match what is actually held.

**Proof**
- **D-15:** CUDA is tested on this PC (RTX 3090 Ti): `engage`/`reframe` log the CUDA backend, faces match the CPU-provider run within a defined tolerance, and GPU vs CPU timings are reported.
- **D-16:** Linux is tested in a Docker container (CPU only, no GPU passthrough): ML wiring, `--gpu auto` → CPU fallback, and the bounded queue work on Linux. Use Docker only through its CLI with a throwaway container; don't touch the WSL runner distro.
- **D-17:** macOS/CoreML can't be tested here: code-reviewed only, and added to the manual (human UAT) test list.
- **D-18:** A 4K clip runs through `engage`/`reframe` and the measured peak memory is reported against the configured bound (success criterion 4).

### Claude's Discretion
- Which ONNX detector (YuNet vs SCRFD vs similar), input size, and score/NMS thresholds — chosen for accuracy close to or better than libfacedetection.
- Tolerance for "identical results" between CUDA and CPU providers (e.g. same face count per sampled frame, boxes within a few pixels / IoU threshold).
- Cache location for models, and the env var for overriding model paths (follow existing honeyclip conventions, e.g. `HONEYCLIP_*`).
- How the decode thread is implemented (std threads/channels vs malebolgia), as long as the bound and clean shutdown/error propagation are guaranteed.
- How CUDA availability is detected on Windows (attempt provider append and catch, DLL probe, etc.).

### Deferred Ideas (OUT OF SCOPE)
- DirectML provider for non-NVIDIA Windows GPUs (AMD/Intel) — possible later phase.
- Bundling CUDA/cuDNN for zero-install GPU use.
- GPU acceleration for other stages (decode via NVDEC, scoring) — out of scope.
</user_constraints>

<phase_requirements>
## Phase Requirements

| ID | Description | Research Support |
|----|-------------|------------------|
| GPU-01 | Face detection uses CUDA on Linux when available (extended by CONTEXT to Windows) | ORT `CreateCUDAProviderOptions` + `SessionOptionsAppendExecutionProvider_CUDA_V2` via the OrtApi table (NOT a standalone symbol — existing code is wrong); pinned ORT 1.30.1 gpu_cuda12 assets; CUDA 12.8+/cuDNN 9 requirement; dynamic loading; YuNet uses only CUDA-supported ops |
| GPU-02 | Face detection uses Metal on macOS when available | CoreML EP via `OrtSessionOptionsAppendExecutionProvider_CoreML(options, flags)`; official osx tarball is **arm64 only**; code review + manual UAT (D-17); dynamic-shape caveat |
| GPU-03 | Automatic CPU fallback when GPU unavailable | Append failure returns an `OrtStatus` (does not crash) - verified in ORT source; injectable-probe `resolveBackend` design; same YuNet model on CPU EP gives identical `auto` vs `cpu` results |
| MEM-01 | Frame buffer pooling prevents allocation overhead for 4K+ content | Thread-safe blocking pool (allocShared + Lock/Cond); pool size == queue bound; scaled BGR frames copied into pool buffers on decode thread |
| MEM-02 | Bounded decode queue prevents OOM on large files | Decode thread + pool-backed bounded queue, exact bound = `maxQueueFrames`; error/cancel/shutdown protocol; peak-memory measurement (psapi / VmHWM / ru_maxrss); 4K test-clip recipe |
</phase_requirements>

## Summary

Phase 26 is mostly integration work, and the research found five load-bearing facts the planner must build around. **(1) The existing ORT FFI is broken for the target platforms**: `onnx.nim` declares a standalone `OrtSessionOptionsAppendExecutionProvider_CUDA_V2` that does not exist in the ORT headers (it is an `OrtApi` table member that needs `CreateCUDAProviderOptions` first), passes `nil` options, and calls `CreateSession` with a narrow `cstring` path although `ORTCHAR_T` is `wchar_t` on Windows. It needs a rewrite, not a Windows toggle. **(2) The right Windows/Linux/macOS strategy is one code path with runtime dynamic loading** (`loadLib` + `OrtGetApiBase`) while keeping the official C header for struct layout (`header:` importc, already how `OrtApi` is declared). That makes the exe start with no ORT DLL present, avoids the MinGW/LTO static-link problem entirely, and works with prebuilt official tarballs/zips (no more `onnxruntime` source build). **(3) YuNet (OpenCV Zoo, MIT, 230 KB, from the same family as libfacedetection)** is the detector: the `face_detection_yunet_2026may.onnx` variant has dynamic H/W, uses only Conv/Relu/MaxPool/Resize/Add/Reshape/Transpose/Sigmoid, and I verified model I/O, SHA-256, decoding and a real face detection (score 0.93) with ORT CPU. **(4) Two things block the "prove it on this PC" success criterion and are outside the code**: this PC has an NVIDIA driver (621.47) but **no CUDA toolkit and no cuDNN**, so D-15 needs a human prerequisite step (install CUDA 12.8+ runtime DLLs and cuDNN 9 for CUDA 12); and the sibling `alltalk_tts` env has only cuDNN 8 / CUDA 12.0 which ORT 1.30 cannot use. **(5) A pre-existing bug will wreck the 4K/Docker proof if not fixed**: `facesPipeline` multiplies filter-output `pts` by the *stream* time base, which is only correct when FFmpeg has no `fps` filter. honeyclip's custom FFmpeg build has no `fps`/`scdet` filter (so Windows works: 25 frames from a 24 s clip) but an apt/system FFmpeg 8.0.1 has both, and then a 24 s clip yields **1** sampled frame (verified in a Docker container). The new decode loop must use `av_buffersink_get_time_base`.

For memory, the cleanest design that makes the logged estimate equal the real bound (D-14) is a single **blocking frame pool whose size is the queue bound**: the decode thread blocks in `acquire` when all `maxQueueFrames` buffers are queued or in use, copies the sampled, already-scaled BGR24 frame into the buffer, and pushes the buffer index; the consumer pops, detects, releases. No `AVFrame` ever crosses threads. Errors are carried to the main thread as a status + fixed message, because `log.error` calls `quit(1)` and touches GC'd globals (unsafe on a thread). Linux verification in Docker is cheap: Ubuntu 26.04 apt ships FFmpeg **8.0.1** (the same version honeyclip builds) so a container builds honeyclip in about 25 s instead of the 1-2 h `nimble makeff`.

**Primary recommendation:** Pin ONNX Runtime **1.30.1** (documented CUDA 12.8+/cuDNN 9 requirement) loaded dynamically; use YuNet `face_detection_yunet_2026may.onnx` (pinned by opencv_zoo commit + SHA-256) with the ORT CPU provider as the parity baseline; implement a pool-backed bounded queue with a decode thread; split `enable_ml` into `enable_ort` (ONNX path) and `enable_ml` (libfacedetection fallback, which builds fine on MinGW); and put the CUDA/cuDNN install as an explicit human checkpoint before the CUDA verification task.

## Architectural Responsibility Map

(Desktop CLI: tiers are in-process layers, not network tiers.)

| Capability | Primary Tier | Secondary Tier | Rationale |
|------------|-------------|----------------|-----------|
| Backend selection (`--gpu`, probes, fallback decision) | Pure Nim logic module (`src/ml/backend.nim`) | CLI parsers in `src/cmds/*` | Pure and unit-testable with injected probes; CLIs only parse and report |
| ORT loading / session creation / EP append | FFI layer (`src/ml/onnx.nim`) | `nimble` fetch task (binaries) | Only place that touches the C API; dynamic load keeps exe startable without DLLs |
| Model download + SHA-256 verify + cache | Model cache module (`src/ml/modelcache.nim`) | `http` via existing `realDownload` pattern | Reuses Phase 23 `.part` + checksum pattern with SHA-256 |
| Face detection (preprocess, decode, NMS) | ONNX detector module (`src/ml/yunet.nim`) | `facedetect.nim` (libfacedetection fallback, `FaceRect` type) | Decode/NMS are pure and testable without ORT |
| Frame decode + scale + sampling | FFmpeg decode thread (inside `faces.nim`) | filter graph built on main thread | Decode thread owns all FFmpeg objects during the run; only plain buffers cross threads |
| Bounded queue / buffer pool / back-pressure | `src/ml/framequeue.nim` (Lock+Cond) | `buffer_pool.nim` (superseded or extended) | One structure so pool size == queue bound |
| Detection + consensus + cache write | Main thread (`faces()` consumer loop) | ORT (internally threaded) | Keeps progress bar, cache, and `error` on the main thread |
| Peak-memory measurement | Util module (`src/util/peakmem.nim`) | test harness | OS-specific syscalls isolated |
| Shipping ORT DLLs | `honeyclip.nimble` (`copyOrtDlls`) | `.gitignore` already ignores `*.dll`, `build/` | Mirrors `copyOpenSslDlls` |
| CUDA/cuDNN runtime | User machine (not bundled, D-11) | `HONEYCLIP_CUDA_DIR` hint | Out of project scope; honeyclip only probes and reports |

## Standard Stack

### Core
| Library / Artifact | Version | Purpose | Why Standard |
|--------------------|---------|---------|--------------|
| ONNX Runtime (official prebuilt) | **1.30.1** (win-x64-gpu_cuda12 zip, linux-x64 tgz / gpu_cuda12 tgz, osx-arm64 tgz) | Inference with CUDA / CoreML / CPU EPs | Official Microsoft release; no source build; docs-listed CUDA 12.8+/cuDNN 9 requirement for the 1.27-1.30 line [CITED: onnxruntime.ai/docs/execution-providers/CUDA-ExecutionProvider.html] |
| YuNet `face_detection_yunet_2026may.onnx` | opencv_zoo @ `48b10fa5…` | Face detector (dynamic H/W) | MIT licence file in the model folder; same family as libfacedetection (`libfacedetection.train`); 230 KB; 12 standard outputs [VERIFIED: downloaded, hashed, run in ORT 1.24.1 CPU] |
| `checksums` (nimble) | 0.2.1 (already a dependency) | `checksums/sha2` streaming SHA-256 for model verify | Already in `honeyclip.nimble`; `initSha_256()/update/digest` [VERIFIED: ~/.nimble/pkgs2] |
| `std/dynlib`, `std/locks`, `std/typedthreads` | Nim 2.2.2 | Dynamic ORT load; Lock/Cond queue; decode thread | stdlib; no new deps |

### Supporting
| Library / Artifact | Version | Purpose | When to Use |
|--------------------|---------|---------|-------------|
| libfacedetection v3.0 | existing pin (sha256 `66dc6b47…`) | Last-resort fallback detector | Only if ONNX/ORT/model unavailable; builds on MinGW (see Q4) |
| ArcFace R100 `arcfaceresnet100-8.onnx` (onnx/models @ `c5cae0f1…`) | 261 MB | Speaker re-identification embeddings | Only when `--arcface` is requested (see Open Questions) |
| ffmpeg (WinGet install on dev PC) | present | Generate the 4K face test clip | Test-media recipe only |

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| YuNet 2026may (dynamic) | YuNet 2023mar (fixed 640x640) | 2023mar fails on 864x480 input ("Expected: 640") [VERIFIED]; would require letterboxing to 640 and CoreML-friendly static shape. Keep as documented alternative for CoreML if dynamic shapes fall back to CPU there |
| YuNet | SCRFD (insightface) | Needs anchor generation + NMS and a larger model; insightface model licensing is non-commercial for some packs [ASSUMED]; no accuracy need justifies it. Rejected |
| ORT 1.30.1 | ORT 1.31.1 / 1.32.0 | Newer, but the CUDA requirements page only lists rows through 1.30.x; 1.32 adds a "matched CUDA plugin EP" story. Bump = change one pin table. Hashes for 1.32.0 are in Sources |
| Dynamic loading | Static/import-lib link (`onnxruntime.lib`) | Import lib gives a hard startup dependency on the DLL (exe fails to start without it) - rejected by user intent that ML be optional |
| Custom Lock+Cond queue | `Channel[T]` (system/channels_builtin), `threading/channels`, malebolgia | `Channel[T]` deep-copies messages and is legacy; `threading` is a new dependency; malebolgia is a task pool, not a back-pressured queue. Custom is ~80 lines and gives the exact bound |

**Installation (build-time, no new nimble packages):**
```bash
nimble fetchort        # NEW task: pinned official ORT archive -> build/ort/ -> headers to build/include/onnxruntime, libs to build/lib/ort
nimble make            # copies onnxruntime.dll (+ providers_shared/cuda) beside honeyclip.exe on Windows
```

**Version verification:** [VERIFIED: `gh api repos/microsoft/onnxruntime/releases`, 2026-12-12] latest stable is v1.32.0 (2026-11-13); v1.31.1 (2026-10-26); v1.30.1 (2026-10-29, patch of the 1.30 line). There is no `osx-universal2` or `osx-x86_64` asset in 1.30.1/1.31.1/1.32.0: macOS is **arm64 only**.

### Pinned artifact table (ORT 1.30.1) [VERIFIED: GitHub release asset digests]

| Asset | Bytes | SHA-256 |
|-------|-------|---------|
| `onnxruntime-win-x64-gpu_cuda12-1.30.1.zip` | 380122657 | `b3e4572f12d68baf879477c5c2cfae3b8a2b8b3bdab432ae299e421fe6c62f2a` |
| `onnxruntime-win-x64-1.30.1.zip` (CPU only, CI) | 82695782 | `9e70d829a7c2014c6f6d2889cd3578733c2e5bbe919e186b5f2038d59176ab13` |
| `onnxruntime-linux-x64-1.30.1.tgz` (CPU; Docker) | 11318720 | `35a95c9c2b298bbd7dd2d63c73b333adb039b7a0faa04790fa69243dfddefdd3` |
| `onnxruntime-linux-x64-gpu_cuda12-1.30.1.tgz` | 439350611 | `c19c47d5…` full: `c19c47d51fb79828e28270c801b43121f074bf5d9546ddd30cd2029a4ca2d7cf` |
| `onnxruntime-osx-arm64-1.30.1.tgz` | 42491948 | `b9b1f72babd1b121b2323ac3069939623ce1d75db693b282bf5c2e593d340c79` |

URL pattern: `https://github.com/microsoft/onnxruntime/releases/download/v1.30.1/<asset>`. (1.32.0 alternates: `onnxruntime-win-x64-gpu_cuda12-1.32.0.zip` sha256 `11b2ee6bc3c25b559503ec52eca14515d6e38dc4c532cc3017644b0f01d83a39`, 463230136 bytes, contains a 458 MB `.pdb` you do not need.)

**Windows zip contents** [VERIFIED: central-directory listing of the 1.30.1 gpu_cuda12 zip via HTTP range reads; nothing downloaded in full]: `lib/onnxruntime.dll` (16.9 MB), `lib/onnxruntime_providers_cuda.dll` (352 MB), `lib/onnxruntime_providers_shared.dll` (22 KB), `lib/onnxruntime_providers_tensorrt.dll` (0.9 MB, not needed), `lib/*.lib`, `include/onnxruntime_c_api.h` plus `onnxruntime_error_code.h`, `onnxruntime_ep_c_api.h`, etc. (flat `include/`, not the source-tree `core/session/` layout the current `onnxruntime_c_wrapper.h` assumes). The zip is ~380 MB because of the CUDA provider; there is no smaller GPU asset. `unzip` exists in Git Bash (`/usr/bin/unzip`) and `C:\Windows\System32\tar.exe` (bsdtar) reads zips; Git's GNU `tar` does not.

### CUDA/cuDNN runtime requirement (user machine) 
- ORT 1.27-1.30 CUDA-12 packages: **CUDA 12.8 or newer + cuDNN 9.x** [CITED: onnxruntime.ai CUDA EP requirements table]. cuDNN 8 is not compatible with cuDNN 9 builds [CITED: same page].
- Static import table of `onnxruntime_providers_cuda.dll` 1.30.1 [VERIFIED: parsed PE import strings from the zip]: `cudart64_12.dll`, `cublas64_12.dll`, `cublasLt64_12.dll`, `cufft64_11.dll`, `cudnn64_9.dll`, `nvcuda.dll` (driver), `MSVCP140.dll`, `VCRUNTIME140(_1).dll` (VC++ redistributable). No `curand`. cuDNN 9 itself loads sibling `cudnn_*64_9.dll` engine DLLs from the same dir [ASSUMED].
- **This PC:** driver 621.47 + `nvcuda.dll`/`nvml.dll` present; **no `nvcc`, no `CUDA_PATH`, no `C:\Program Files\NVIDIA GPU Computing Toolkit`, no `cudnn64_9.dll` anywhere on PATH** [VERIFIED: probes 2026-12-12]. `alltalk_tts` env has `cudart64_12/cublas64_12/cublasLt64_12/cufft64_11` but cuDNN **8** (`cudnn64_8.dll`) - unusable for ORT 1.30. => human prerequisite (see Environment Availability).

## Package Legitimacy Audit

No new nimble/npm/PyPI packages are introduced (`checksums`, `malebolgia` already in `honeyclip.nimble`). New *binary artifacts* are pinned by SHA-256 from first-party release pages, not installed through a package manager, so slopcheck does not apply; the table records provenance instead.

| Artifact | Registry | Age | Source | slopcheck | Disposition |
|----------|----------|-----|--------|-----------|-------------|
| ONNX Runtime 1.30.1 archives | GitHub Releases (microsoft/onnxruntime) | years | github.com/microsoft/onnxruntime | n/a (not a package) | Approved, SHA-256 pinned |
| `face_detection_yunet_2026may.onnx` | opencv/opencv_zoo @ commit `48b10fa5…` | model folder licence MIT | github.com/opencv/opencv_zoo | n/a | Approved, SHA-256 pinned (matches LFS pointer oid) |
| `arcfaceresnet100-8.onnx` | onnx/models @ `c5cae0f1…` | years | github.com/onnx/models (Apache-2.0 repo; README "License Apache 2.0") | n/a | Approved, SHA-256 pinned |
| `garavv/arcface-onnx` (the repo the current error message points to) | huggingface | 2025-05 | no licence in README/metadata, unknown provenance | n/a | **REJECTED** as a pinned default; keep only as a user-supplied path |
| pip `nvidia-*-cu12` wheels / NVIDIA redist zips | PyPI / developer.download.nvidia.com | - | NVIDIA | not run | **User-side prerequisite only, not a project dependency** [ASSUMED names]; the human-verify checkpoint should say "install NVIDIA's CUDA 12.x + cuDNN 9 installers or redistributables" |

**Packages removed due to slopcheck [SLOP]:** none (slopcheck not applicable; no package installs).
**Packages flagged [SUS]:** none.

## Architecture Patterns

### System Architecture Diagram

```
CLI (analyze|chapters|clips|engage|reframe)  --gpu auto|cuda|coreml|cpu
        |
        v
  ml/backend.resolveBackend(requested, probes)  ----> BackendDecision{backend, reason, fellBack}
        |                                               (explicit + unavailable => error, exit != 0)
        v
  ml/modelcache.ensureModel(yunet) --(missing)--> download (.part) --> SHA-256 verify --> cache dir
        |                                           (fail => log reason => libfacedetection fallback, D-03/D-05)
        v
  ml/onnx.loadOrt()  (dynamic: HONEYCLIP_ORT_DIR | exe dir | build/lib/ort) --(missing/ABI)--> fallback
        |
        v   session = loadModelWithProviders(env, modelPath, backend)   [CUDA_V2 / CoreML / CPU]
  FaceDetector (YuNet session | libfacedetection | none)
        ^
        | detect(BGR buffer w,h,stride) -> seq[FaceRect]
        |
 +------+---------------- faces() on MAIN thread ----------------------------------------+
 |  consumer: pop ready buffer -> detect -> filterBySize -> consensus -> result -> bar.tick |
 |            -> release buffer back to pool                                               |
 +--------------------------^--------------------------------------------+-----------------+
                            | ready queue (indices)        free buffers  |
                            |                                            v
 +--------------------------+------ DECODE THREAD ----------------------------------------+
 |  av_read_frame -> avcodec -> filter graph (scale=-1:480,format=bgr24 [+fps,scdet])        |
 |  -> sampler.shouldSampleFrame(ts via sink time_base) -> acquire() BLOCKS when pool empty  |
 |  -> copy rows into pool buffer -> push(idx, ts, sceneScore)    (errors -> status+message) |
 +------------------------------------------------------------------------------------------+
        |
        v
  writeFaceCache (key includes detector id + model version)   +   peak working set report
```

### Recommended Project Structure
```
src/ml/
├── onnx.nim          # REWRITE: one impl, dynamic load, CUDA_V2/CoreML/CPU, wide-path CreateSession
├── backend.nim       # NEW: GpuChoice enum, probes object, resolveBackend (pure)
├── gpu_runtime.nim   # KEEP detectGpu semantics for proxy.nim (NVENC choice); add real Windows probe only if proxy wants it
├── modelcache.nim    # NEW: ModelSpec, modelsDir(), ensureModel(), sha256File (streaming)
├── yunet.nim         # NEW: preprocess + decode + NMS + ORT run  -> seq[FaceRect]
├── detector.nim      # NEW: FaceDetector facade (onnx | libfd | none) + notices
├── framequeue.nim    # NEW: thread-safe pool + bounded ready queue
├── facedetect.nim    # KEEP: FaceRect + libfacedetection; stub only when -d:enable_ml absent
└── buffer_pool.nim   # KEEP (tests exist); either extend or leave and build framequeue separately
src/util/peakmem.nim  # NEW: peakWorkingSetBytes() per OS
tests/ml/             # NEW focused tests (no FFmpeg import) + fixtures
```

### Pattern 1: Dynamic ORT load with header-defined struct layout
**What:** Keep `OrtApi` as an `importc` object with `header:` so field names/offsets come from the official header; obtain `OrtGetApiBase` with `loadLib`/`symAddr` instead of linking, so nothing resolves at link or process start.
**When to use:** All platforms (Windows, Linux, macOS) - single code path.
**Example:**
```nim
# Source: pattern derived from existing src/ml/onnx.nim + std/dynlib; header facts verified in
# onnxruntime_c_api.h v1.30.1 (OrtApiBase::GetApi, ORT_API_VERSION 30)
import std/[dynlib, os]
type
  OrtApiBase {.importc, header: "onnxruntime_c_api.h".} = object
    GetApi*: proc(version: uint32): ptr OrtApi {.cdecl.}
  GetApiBaseFn = proc(): ptr OrtApiBase {.cdecl.}

var ortLib: LibHandle
proc loadOrt(searchDirs: openArray[string]): string =   # returns "" on success, else the reason
  let name = when defined(windows): "onnxruntime.dll"
             elif defined(macosx): "libonnxruntime.dylib"
             else: "libonnxruntime.so"
  for d in searchDirs:
    let p = d / name                       # ABSOLUTE path: never a bare name (System32 / other apps ship old onnxruntime.dll)
    if fileExists(p):
      ortLib = loadLib(p)
      if ortLib != nil: break
  if ortLib == nil: return "ONNX Runtime library not found"
  let getBase = cast[GetApiBaseFn](ortLib.symAddr("OrtGetApiBase"))
  g_ort = getBase().GetApi(30)             # ORT_API_VERSION of the pinned header; nil => runtime older than header
  if g_ort == nil: return "ONNX Runtime too old for this honeyclip build (need 1.30.x)"
```

### Pattern 2: CUDA via the OrtApi table (the only valid way)
**What:** `CreateCUDAProviderOptions` -> `UpdateCUDAProviderOptions` -> `SessionOptionsAppendExecutionProvider_CUDA_V2` -> `ReleaseCUDAProviderOptions`; a non-null returned `OrtStatus*` means "provider library failed to load" - read the message and fall back.
**Example:**
```nim
# Source: onnxruntime_c_api.h v1.30.1 (OrtApi members, \since 1.11); ORT source provider_bridge_ort.cc:2907-2917
# returns ORT_FAIL "Failed to load shared library" instead of crashing when the CUDA provider can't load.
proc appendCuda(api: ptr OrtApi, opts: pointer): string =   # "" = ok, else reason
  var cuda: pointer
  var st = api.CreateCUDAProviderOptions(addr cuda)
  if st != nil: return takeMsg(api, st)
  defer: api.ReleaseCUDAProviderOptions(cuda)
  let keys = [cstring"device_id", "use_tf32", "cudnn_conv_algo_search"]
  let vals = [cstring"0", "0", "HEURISTIC"]    # tf32 off => closer CPU parity; HEURISTIC avoids first-run benchmarking
  st = api.UpdateCUDAProviderOptions(cuda, unsafeAddr keys[0], unsafeAddr vals[0], keys.len.csize_t)
  if st != nil: return takeMsg(api, st)
  st = api.SessionOptionsAppendExecutionProvider_CUDA_V2(opts, cuda)
  if st != nil: return takeMsg(api, st)           # e.g. missing cudnn64_9.dll => "LoadLibrary failed with error 126 ..."
```
Add these members to the Nim `OrtApi` declaration (names must match the header exactly): `CreateCUDAProviderOptions`, `UpdateCUDAProviderOptions`, `SessionOptionsAppendExecutionProvider_CUDA_V2`, `ReleaseCUDAProviderOptions`, `CreateSessionFromArray` (optional), `GetAvailableProviders`/`ReleaseAvailableProviders` (diagnostics only: CUDA is listed even when its DLLs are missing, so it is NOT a usable availability probe).

### Pattern 3: Backend resolution with injectable probes (pure, testable)
**What:** One pure proc decides the backend; real probes are passed in `auto`, fakes in tests.
```nim
type
  GpuChoice* = enum gcAuto = "auto", gcCuda = "cuda", gcCoreml = "coreml", gcCpu = "cpu"
  Probes* = object
    ortLoaded*: proc(): string            # "" ok else reason
    cudaUsable*: proc(): string           # "" ok else reason (driver present + provider append ok)
    coremlUsable*: proc(): string
  BackendDecision* = object
    backend*: GpuBackend                  # CPU | CUDA | CoreML
    reason*: string                       # logged: why this backend / why not the better one
    fellBack*: bool
  BackendUnavailable* = object of CatchableError   # explicit request that cannot be met -> CLI exits non-zero
proc resolveBackend*(req: GpuChoice, p: Probes): BackendDecision = ...
```
Rules: `auto` = first of (platform best -> cpu) that probes OK, always logging `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)` or `[gpu] backend: cpu (CUDA unavailable: <reason>)`; explicit `cuda|coreml` that probes fail => raise `BackendUnavailable` (D-04); explicit `cpu` never probes accelerators. If ORT itself cannot load: `auto`/`cpu` => libfacedetection notice (D-03); explicit `cuda|coreml` => error.

### Pattern 4: Pool == bounded queue, blocking, no AVFrame crossing threads
**What:** One shared structure holds N buffers; free list + ready FIFO under one Lock with two Conds. `acquireBlocking` is the back-pressure.
```nim
# Source: design for this phase (std/locks Lock/Cond); mirrors the Lock usage in src/batch/progress.nim
type
  Slot = object
    data: ptr UncheckedArray[uint8]; w, h, stride: int
    ts: float64; sceneScore: float
  FrameQueue* = object          # allocated with allocShared0, passed as ptr FrameQueue to the thread
    lock: Lock; notFree, notReady: Cond
    slots: ptr UncheckedArray[Slot]; n: int
    free, ready: ptr UncheckedArray[int]; freeCnt, readyHead, readyCnt: int
    closed: bool                 # producer done (EOF) -> consumer drains then stops
    cancelled: bool              # consumer failed -> producer must stop
    errMsg: array[256, char]; failed: bool
    maxDepthSeen, totalAcquired: int      # metrics for tests (MEM-01/MEM-02 evidence)
proc acquireBlocking*(q: ptr FrameQueue): int    # -1 if cancelled; blocks while freeCnt == 0
proc push*(q: ptr FrameQueue, idx: int)          # signal notReady
proc popBlocking*(q: ptr FrameQueue): int        # -1 when closed and drained
proc release*(q: ptr FrameQueue, idx: int)       # signal notFree
proc closeProducer*(q: ptr FrameQueue); proc cancel*(q: ptr FrameQueue)
proc fail*(q: ptr FrameQueue, msg: string)       # producer-side error; consumer re-raises on main thread
```
The queue **bound** is `n = maxQueueFrames`; total in-flight buffers (queued + one being detected + one being filled) never exceeds `n`, so the log line `max N frames in memory (~X MiB)` can be computed from the *actual* pool (`n * w*h*3`) and is exact (D-14). Use `allocShared0` for slots and buffers (the existing `buffer_pool.nim` uses thread-local `alloc` and has no locking, so it cannot be shared as is).

### Pattern 5: Clean shutdown and error propagation
- Decode thread body wraps everything in `try/except CatchableError` and calls `fail(q, msg)`; it never calls `log.error` (that does `quit(1)`, `closeTempDir()` and touches non-threadvar globals => gcsafe violation and process exit from a non-main thread) and never `info/conwrite`.
- Consumer: after `popBlocking` returns -1, check `q.failed` and, **after `joinThread`**, call `error(msg)` on the main thread (same user-visible behaviour as today).
- Consumer-side exception (ORT run fails): `try ... finally: cancel(q); joinThread(t)` *before* freeing the queue or letting `error` quit.
- The filter graph, decoder context and sampler are created on the main thread (so the sink width/height are known to size the pool) and then used only by the decode thread until join; FFmpeg has no thread affinity.

### Anti-Patterns to Avoid
- **`importc` of a standalone `OrtSessionOptionsAppendExecutionProvider_CUDA_V2`** (current code): no such exported symbol in the header [VERIFIED: 0 matches in v1.32.0 header]; and passing `nil` options is invalid.
- **Linking the ORT import library (`-lonnxruntime`)**: makes the exe unlaunchable without the DLL.
- **Bare-name `loadLib("onnxruntime.dll")`**: picks up stray copies (this PC has `onnxruntime.dll` in Copilot, Antigravity and alltalk folders) or an old System32 WinML copy [ASSUMED for System32]. Always absolute path from `HONEYCLIP_ORT_DIR` / exe dir.
- **Treating `GetAvailableProviders` as the CUDA probe**: lists CUDA when the build contains it, not when the DLLs load [ASSUMED from ORT behaviour reports; avoid relying on it].
- **Putting `backend` into the face-cache key**: would hide GPU-vs-CPU runs behind a cache hit. Put the *detector identity* (e.g. `yunet-2026may`, thresholds) in the key; for parity runs delete the `.honeyclip/` cache dir beside the clip (D-15 procedure).
- **Changing `detectGpu()` behaviour on Windows**: `render/proxy.nim:238` uses it to pick NVENC; the unit test `detectGpu returns CPU on Windows` (`tests/unit.nim:1024`) asserts CPU. Leave it; add the ML selection in the new module.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| ORT C bindings / struct layout | Hand-mirrored `OrtApi` function table by index | Official `onnxruntime_c_api.h` via `header:` importc (existing approach) | Table has hundreds of members; header guarantees layout; compile-tested under MinGW gcc 11.1 [VERIFIED] |
| Download + integrity | New HTTP code, MD5, readFile-then-hash | Existing `realDownload` (`.part`, `lastDownloadError`) pattern from `src/voice/catalog.nim:95-145` + `checksums/sha2` streaming | Already handles `.part` cleanup and "never install unverified" rules; ArcFace is 261 MB so hash in chunks |
| ORT archive verify in nimble | New hashing | Existing `getFileHash`/`checkHash(Package)` in `honeyclip.nimble:548-576` and `curl -O -L` pattern | sha256sum/shasum/certutil fallbacks already there |
| Face detector | Custom CNN or SCRFD anchors | YuNet via ORT; decode is ~40 lines | Weights + graph are the model; only grid decode + NMS are ours |
| NMS | A new box-IoU helper | Reuse `iou` in `faces.nim:80` (works on `FaceDetection`) or a tiny float NMS in `yunet.nim` | Must replicate `cv::dnn::NMSBoxes` greedy semantics (score-sorted, IoU > 0.3 suppressed, topK 5000) |
| Provider-selection state machine | Ad-hoc `when defined` branches in `faces.nim` | `resolveBackend` with probes | Only way to unit-test fallback without a GPU (GPU-03) |
| Thread-safe bounded queue | `Channel[T]` with deep copies of frames | Pool+queue in one `Lock`+2 `Cond` struct | Exact bound, no copies, explicit shutdown |
| Process peak memory | Polling `Get-Process` from a harness | `K32GetProcessMemoryInfo` / `VmHWM` / `getrusage` inside honeyclip, reported at end | OS counters track the true peak; polling misses spikes |
| 4K test media | A large committed binary | `ffmpeg` recipe generating into `build/test-media/` (gitignored) | Keeps repo small (D constraint: no large files) |

**Key insight:** every hard part (inference, conv, NMS semantics, hashing, HTTP) has a ready component. The real engineering risk is in the seams: ORT's Windows wide-char paths, DLL search order, thread-safe shutdown, and cache-key/test interactions.

## Common Pitfalls

### Pitfall 1: Windows `CreateSession` takes a UTF-16 path
**What goes wrong:** `ORTCHAR_T` is `wchar_t` under `_WIN32` (`onnxruntime_c_api.h:94`). The existing `api.CreateSession(env, modelPath.cstring, ...)` passes narrow chars; ORT reads garbage ("file doesn't exist") on Windows.
**How to avoid:** On Windows convert with `std/widestrs.newWideCString(path)` and pass the pointer; or use `CreateSessionFromArray` with file bytes (fine for the 230 KB YuNet, wasteful for 261 MB ArcFace - use the wide path there). Type the `CreateSession` field's path parameter as `pointer`.
**Warning signs:** `NO_SUCHFILE` from ORT with an existing file; works on Linux only.

### Pitfall 2: CUDA provider load depends on DLL search, not on CUDA_PATH
**What goes wrong:** ORT loads `onnxruntime_providers_cuda.dll` from the directory of `onnxruntime.dll` with `LoadLibraryExW(..., LOAD_WITH_ALTERED_SEARCH_PATH)` [VERIFIED: `onnxruntime/core/platform/windows/env.cc:962` and `ProviderLibrary::Load` uses `GetRuntimePath()`], so (a) the three DLLs must sit together, and (b) dependents (`cudart64_12`, `cublas64_12`, `cublasLt64_12`, `cufft64_11`, `cudnn64_9`) are found only through the normal search order incl. **PATH**. `CUDA_PATH` itself is not consulted by Windows.
**How to avoid:** Before the first append on Windows, prepend (in this order) `HONEYCLIP_CUDA_DIR`, `%CUDA_PATH%\bin`, the exe dir to the process `PATH` (`putEnv`). Missing dependency => append returns a failure status whose message names the DLL (error 126) - surface it in the fallback log (D-11).
**Warning signs:** `LoadLibrary failed with error 126 ... onnxruntime_providers_cuda.dll`; works from a shell where the CUDA `bin` is on PATH but not from a service/IDE.

### Pitfall 3: cuDNN 8 vs 9 and CUDA 12.0 vs 12.8
**What goes wrong:** the only CUDA DLLs on this PC (alltalk env) are CUDA 12.0/cuDNN 8; ORT 1.30 needs CUDA >= 12.8 and cuDNN 9.
**How to avoid:** Wave 0 human-verify task to install the right runtime (see Environment Availability); don't add the alltalk path to anything.

### Pitfall 4: ORT DLL copy is 352 MB - the `copyOpenSslDlls` skip-if-identical trick (`readFile(a) == readFile(b)`) will load two copies into RAM
**How to avoid:** `copyOrtDlls` compares file size + `getLastModificationTime` (or a stamp file with the pinned version), and copies only on mismatch. Copy all three DLLs together. `*.dll` is already gitignored (`.gitignore:21`).

### Pitfall 5: Pre-existing sampler timestamp bug when the `fps` filter exists
**What goes wrong:** `faces.nim:431` computes `timestamp = filteredFrame.pts * streams[videoIndex].time_base`. After an `fps` filter the sink time base is `1/fps`, not the stream's. With honeyclip's own FFmpeg (filters whitelisted at `honeyclip.nimble:1086`, no `fps`, no `scdet`) it works; with apt FFmpeg 8.0.1 a 24 s clip produced `frames with results: 1` [VERIFIED in Ubuntu 26.04 container; the same clip on the Windows custom build gave 25]. It also means `scdet`/scene score is a no-op in the shipped build.
**How to avoid:** in the new decode loop use `av_buffersink_get_time_base(bufferSink)` (add the importc to `src/ffmpeg.nim`; none exists today) for the pts->seconds conversion, or drop the `fps` branch. Add a unit/integration assertion "N sampled frames ~= duration x baseFps". Without this the D-16 Docker proof and D-18 4K run measure nothing.

### Pitfall 6: Dynamic YuNet needs padding to a multiple of 32 and BGR 0-255 input
**What goes wrong:** FPN upsamples assume H,W multiples of 32 (OpenCV pads right/bottom with zeros: `padW = ((W-1)/32+1)*32`, `face_detect.cpp:43-44,261-266`). Input is `blobFromImage` defaults: **BGR, float32 0-255, no mean, no swapRB** - which matches the pipeline's `bgr24` frames (no channel swap needed).
**How to avoid:** zero-pad bottom/right, decode only the padded grid, clip boxes to the real frame, drop boxes with degenerate size. Verified on a 853x480 frame (padded 864x480): face found at score 0.93.

### Pitfall 7: ArcFace model normalizes internally; existing preprocessing double-normalizes
**What goes wrong:** the pinned zoo model's first nodes are `_minusscalar0` and `_mulscalar0` (127.5 / 1/128 - verified present in the graph; input named `data`), i.e. it expects raw 0-255 RGB. `preprocessFace` (`embeddings.nim:99-102`) subtracts 127.5 and divides by 128 before feeding, which would normalize twice [MEDIUM: graph nodes verified, exact constants and output name `fc1` assumed from the zoo README].
**How to avoid:** a fixture test that embeds the same face twice (and a different face) and checks cosine similarity ordering once the model is pre-seeded; switch to raw 0-255 if the double-normalization is confirmed. Also note `FaceTracker.updateTracks` has **no caller** (`grep` shows only `tracker.nim` itself), so embeddings are currently dead code in `reframe`.

### Pitfall 8: `error`/`info` from the decode thread
See Pattern 5. `log.error` => `quit(1)`; `info` writes stderr and reads GC'd globals. Under `--threads:on` + ORC the compiler will reject GC'd global access in a `{.thread.}` proc unless `{.cast(gcsafe).}` is used - don't paper over it; keep the thread body free of `log`.

### Pitfall 9: Face cache hides GPU runs and old results
`readFaceCache` is consulted first (`faces.nim:586-589`) and caches live in `.honeyclip/` beside the clip (e.g. `resources/only-video/.honeyclip/…faces.bin` already exists). Switching the detector must change the cache key or old libfacedetection results will be served; for D-15 parity/timing runs use a copy of the clip in a scratch folder (or delete the cache file) per backend.

### Pitfall 10: `Info: … (~35.MB)` log formatting
`fmt"{peakMB:.0f}"` prints `35.` (verified output "~35.MB"). The log line is being rewritten for D-14 anyway; use `formatFloat(x, ffDecimal, 1)`.

### Pitfall 11: Docker on this PC
The default Docker context talks to the **Rancher Desktop** engine (`Operating System: Rancher Desktop WSL Distribution`), not the Ubuntu runner distro. Use `docker build`/`docker run --rm` with a scratch build context; prefix `MSYS_NO_PATHCONV=1` in Git Bash or `/tmp/...` arguments get rewritten to `C:/Users/...`. Do not use `docker builder prune` or `docker system prune` (see Open Questions: I ran `docker builder prune -f` during research and it cleared the whole build cache).

### Pitfall 12: Linux runtime needs `libpcre` (not in Ubuntu 26.04)
A freshly linked honeyclip aborts at start with `could not load: libpcre.so(.3|.1|)` (`std/re` via tinyre path). Ubuntu 26.04 has only PCRE2. In the Docker image build PCRE **8.45** from source (`https://ftp.exim.org/pub/pcre/pcre-8.45.tar.gz`, sha256 `4e6ce03e0336e8b4a3d6c2b70b1c5e18590a5673a98186da90d4f33c23defc09`, `./configure --enable-utf8 --enable-unicode-properties`, `ldconfig`) [VERIFIED in the spike].

### Pitfall 13: Linux `engage` audio stage fails with apt FFmpeg
In the spike container, `engage` (even `--no-faces`) died with `Error! Could not allocate read buffer` (`src/analyze/audio.nim:67`, `av_samples_alloc`) on both a clip with audio and `testsrc.mp4`. Not part of this phase, but `engage` cannot be the Linux E2E vehicle with apt FFmpeg. Use a direct `faces()` harness (verified to run) and/or `reframe --strategy largest-face`; log the engage audio failure as a separate known issue.

### Pitfall 14: CoreML and dynamic shapes
CoreML EP handles dynamic input shapes poorly (partitions fall back to CPU unless shapes are static; `COREML_FLAG_ONLY_ALLOW_STATIC_INPUT_SHAPES = 0x008` exists in `coreml_provider_factory.h`) [CITED: header v1.30.1; behaviour ASSUMED]. For macOS keep the dynamic model but treat "CoreML requested" as best-effort, and put "verify CoreML actually runs nodes (compare timing vs cpu)" on the UAT list; the fixed-shape `2023mar` model with letterboxing is the documented fallback.

## Code Examples

### YuNet decode (verified against OpenCV `face_detect.cpp` and run in Python ORT)
```nim
# Source: opencv/modules/objdetect/src/face_detect.cpp (4.x) lines 150-253; validated with
# onnxruntime 1.24.1 CPU on face_detection_yunet_2026may.onnx (face 82x106 at score 0.926 on a 4K->480p frame)
const strides = [8, 16, 32]
const outNames = ["cls_8","cls_16","cls_32","obj_8","obj_16","obj_32",
                  "bbox_8","bbox_16","bbox_32","kps_8","kps_16","kps_32"]   # input name: "input"
# input: float32 [1,3,padH,padW], BGR, 0..255, zero-padded bottom/right to multiples of 32
proc decode(cls, obj, bbox: array[3, ptr UncheckedArray[float32]],
            padW, padH, w, h: int, scoreThr, nmsThr: float32): seq[FaceRect] =
  var cand: seq[tuple[x, y, bw, bh, s: float32]]
  for i, st in strides:
    let cols = padW div st; let rows = padH div st
    for r in 0 ..< rows:
      for c in 0 ..< cols:
        let idx = r * cols + c
        let s = sqrt(clamp(cls[i][idx], 0, 1) * clamp(obj[i][idx], 0, 1))
        if s < scoreThr: continue
        let cx = (c.float32 + bbox[i][idx*4+0]) * st.float32
        let cy = (r.float32 + bbox[i][idx*4+1]) * st.float32
        let bw = exp(bbox[i][idx*4+2]) * st.float32
        let bh = exp(bbox[i][idx*4+3]) * st.float32
        cand.add (cx - bw/2, cy - bh/2, bw, bh, s)
  # greedy NMS: sort by score desc, suppress IoU > nmsThr, keep topK 5000; then clip to (w,h)
```
Defaults from the zoo wrapper: score 0.6, NMS IoU 0.3, topK 5000 [CITED: opencv_zoo `yunet.py`]. Recommended: detector-level `score >= 0.6` (constants in one place, part of the cache key), then the existing `params.minConfidence` post-filter, `FaceRect.angle = 0`, `confidence = score`. Output coordinates are in the 480p-scaled frame, same space as today.

### Model spec table (pins)
```nim
# Source: verified 2026-12-12 (downloaded+hashed YuNet; ArcFace size/oid from the Git LFS pointer, bytes reachable via Range)
const YuNet = ModelSpec(
  name: "face_detection_yunet_2026may.onnx", size: 229738,
  url: "https://github.com/opencv/opencv_zoo/raw/48b10fa505aeb51fbd127fc60a5c660040e823b7/models/face_detection_yunet/face_detection_yunet_2026may.onnx",
  sha256: "ebafce4e3c118d6554634be5c27ab333b4c047a9a8c3faf1d7cf93101c22f0f0")
const ArcFaceR100 = ModelSpec(
  name: "arcfaceresnet100-8.onnx", size: 261036388,
  url: "https://github.com/onnx/models/raw/c5cae0f1942c8d7727372c7b1f6b485aa39e4421/validated/vision/body_analysis/arcface/model/arcfaceresnet100-8.onnx",
  sha256: "f3a6bc281e72f88862f5748b53be3d76b3b48f8f1ab1f4a537941bdc4e1b01da")
```
Cache dir: follow `config.nim:123-139` (voices): `HONEYCLIP_MODELS_DIR` env, else `%LOCALAPPDATA%\honeyclip\models` / `$XDG_DATA_HOME|~/.local/share/honeyclip/models` (and `~/Library/Application Support` is not used by existing code; follow the XDG branch as voices do). Path overrides: `HONEYCLIP_FACE_MODEL` and `HONEYCLIP_ARCFACE_MODEL` (explicit files, no download, no hash check beyond existence). Test/localhost override for the download base in the `HONEYCLIP_ELEVENLABS_URL` style (https or localhost only): `HONEYCLIP_MODELS_URL`.

### Peak memory (per OS)
```nim
# Windows: K32GetProcessMemoryInfo is exported by kernel32 (no -lpsapi needed); PeakWorkingSetSize
#   [CITED: learn.microsoft.com PROCESS_MEMORY_COUNTERS.PeakWorkingSetSize]
# Linux:   parse "VmHWM:" kB from /proc/self/status (peak RSS)
# macOS:   getrusage(RUSAGE_SELF).ru_maxrss is BYTES on macOS but KILOBYTES on Linux
```
tests/performance_validation.nim:150-170 already declares `PROCESS_MEMORY_COUNTERS`/`GetProcessMemoryInfo` via `header: "<psapi.h>"` but reads `WorkingSetSize` (current, not peak); reuse the struct, read `PeakWorkingSetSize`, and report it from inside honeyclip (`info`) at the end of `faces()`.

### 4K face clip recipe (generate into a gitignored folder)
```bash
# face still: scikit-image astronaut (Eileen Collins, NASA; "No known copyright restrictions, released into the public domain"
#   per skimage/data/_fetchers.py). 512x512 PNG sha256 88431cd9653ccd539741b555fb0a46b61558b301d4110412b5bc28b5e3ea6cb5
#   https://raw.githubusercontent.com/scikit-image/scikit-image/v0.22.0/skimage/data/astronaut.png
ffmpeg -y -loop 1 -framerate 30 -i astronaut.png -t 60 \
  -vf "scale=2160:2160:flags=lanczos,pad=3840:2160:(ow-iw)/2:0,noise=alls=8:allf=t,format=yuv420p" \
  -c:v libx264 -preset veryfast -crf 24 build/test-media/face4k_60s.mp4
```
Use `pad` (not `crop`): a centre crop cuts the face off. A 4 s sample produced a 1.9 MB 3840x2160 file in ~3 s; after `scale=-1:480` the face is 82x106 px at score 0.93 under YuNet [VERIFIED]. Make a 20 s and a 60 s version: peak working set for 60 s must be within ~15% of 20 s to demonstrate "no unbounded growth". `resources/only-video/man-on-green-screen.mp4` is a black silhouette on green (no detectable face) - do not use it for detection tests (still fine as a non-face 720p clip).

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| Standalone `OrtSessionOptionsAppendExecutionProvider_CUDA(options, device_id)` | `CreateCUDAProviderOptions` + `SessionOptionsAppendExecutionProvider_CUDA_V2` in the OrtApi table | ORT 1.11 | Required for options like `use_tf32`; legacy symbol still exists but is the "old way" [CITED: header comment] |
| Source-building ORT (`makeml`, v1.20.1 static libs, 10 `-lonnxruntime_*` in nim.cfg) | Official prebuilt archives + dynamic load | now | Removes the build, the LTO issue and the Windows blocker |
| Single `onnxruntime-gpu` zip | `gpu_cuda12` / `gpu_cuda13` split assets; CUDA EP moving to a separate "plugin EP" release train (`plugin-ep-cuda/v0.4.0` matched with 1.32.0) | ORT 1.27+ / 1.32 | Pin `gpu_cuda12`; revisit plugin-EP packaging if bumping past 1.32 [CITED: v1.32.0 release notes] |
| macOS universal2 tarball | `osx-arm64` only | 1.30+ | Intel macs have no official prebuilt; document |
| libfacedetection C++ CNN (CPU only) | YuNet ONNX (same architecture family) | this phase | GPU capable; same author's training repo |

**Deprecated/outdated in this repo:**
- `GetApi(14)` in `onnx.nim:117`: use the pinned header's `ORT_API_VERSION` (30).
- `onnxruntime_c_wrapper.h` (generated by `onnxBuild`): replace by including `onnxruntime_c_api.h` directly; `nim.cfg` already has `-I./build/include/onnxruntime`.
- `makeml`'s `onnxruntime` source package (`honeyclip.nimble:441-447, 1483-1535`): replace with the fetch task; keep libfacedetection (+opencv if still needed by `src/ml/opencv.nim`) in `makeml`.

## Assumptions Log

| # | Claim | Section | Risk if Wrong |
|---|-------|---------|---------------|
| A1 | cuDNN 9 loads its `cudnn_*64_9.dll` sub-libraries from its own directory | Standard Stack | CUDA still fails after installing; installer docs would show it. Low |
| A2 | `C:\Windows\System32\onnxruntime.dll` (WinML) can shadow a bare-name load | Anti-Patterns | None if absolute-path loading is used anyway |
| A3 | `GetAvailableProviders` lists CUDA even when its DLLs cannot load | Anti-Patterns | If wrong, the probe could be used; but append-and-catch is needed regardless |
| A4 | CoreML EP partitions dynamic-shape models to CPU; fixed-shape 2023mar is the fallback | Pitfall 14 | CoreML timing parity unknown; mac is UAT-only |
| A5 | ArcFace zoo model output is `fc1` and constants are 127.5 / 0.0078125 | Pitfall 7 | Embeddings wrong; caught by fixture test once the model is pre-seeded |
| A6 | NVIDIA wheel/redist names (`nvidia-cudnn-cu12`, etc.) are acceptable user-side routes | Package audit | Only affects the human-verify wording |
| A7 | Tolerance numbers (same face count; box edges within 2 px at 480p; |score diff| <= 0.02; IoU >= 0.95; <= 1% of frames may differ and only for faces whose score is within 0.05 of the threshold) | Validation Architecture | Too tight => flaky GPU test; too loose => weak proof. TF32 off + HEURISTIC algo makes tight values realistic; tune after first real run |
| A8 | Pinned models stay downloadable from GitHub LFS (onnx/models has had LFS bandwidth problems before) | Standard Stack | D-05 fallback path covers it; bytes were reachable on 2026-12-12 |
| A9 | `lfg`/other projects' Docker build cache loss is recoverable | Open Questions | Slower next builds only |

## Open Questions

1. **ArcFace default: 261 MB download for dead code?**
   - What we know: `reframe` builds a tracker only when `--arcface PATH` exists on disk; `updateTracks` is never called anywhere, so ArcFace never runs in a real command today. The only good pinned, licence-clear fp32 model is 261 MB (`arcfaceresnet100-8`); an int8 variant is 65.7 MB (sha256 `c625ca68a422418c48aa84f73341337e0a92b111f327909005d1eec07c95f936`) but quantized ops would run on CPU anyway.
   - What's unclear: whether D-05 "download on first use" should fire for `--arcface` with no path, or whether ArcFace should only get the loader wiring (D-02) plus `--arcface auto`.
   - Recommendation: wire the loader through `loadModelWithProviders`; add `--arcface auto` (or empty value) to trigger the pinned download; never auto-download from `engage`/`reframe` without `--arcface`. Ask the user to confirm in plan review.

2. **Which exact ORT pin?** Recommended 1.30.1; user may prefer latest 1.32.0 (hashes provided). Decision affects only the pin table and one constant (`OrtApiVersion`).

3. **CUDA install route for D-15.** Official CUDA 12.x installer + cuDNN 9 installer (admin), or unzip NVIDIA redistributable archives into a folder referenced by `HONEYCLIP_CUDA_DIR` (no admin). Needs the user; cannot be done by the agent. The plan must contain a `checkpoint:human-verify` before any CUDA-dependent task.

4. **Docker build cache was cleared during research.** While cleaning up my three throwaway images I also ran `docker builder prune -f` on the Rancher Desktop engine, which removed the whole BuildKit cache (reported 25.98 GB), including caches belonging to other projects. Images and containers were not touched. Subsequent builds of those projects will be slower once; nothing else is lost. Flagging so the user is not surprised.

5. **Pre-existing `engage` audio failure on Linux/apt FFmpeg** (`audio.nim:67`) is out of scope but affects what can be demonstrated on Linux; decide whether to log it as a new backlog item.

6. **macOS Intel** has no official ORT prebuilt (arm64 only); decide whether to document "unsupported (libfacedetection fallback)".

## Environment Availability

| Dependency | Required By | Available | Version | Fallback |
|------------|------------|-----------|---------|----------|
| NVIDIA GPU + driver | GPU-01 / D-15 | Yes | RTX 3090 Ti, driver 621.47, `nvcuda.dll`, `nvml.dll` in System32 | - |
| CUDA 12.8+ runtime DLLs (cudart/cublas/cublasLt/cufft) | CUDA EP | **No** (no nvcc, no CUDA_PATH; alltalk env has CUDA 12.0) | - | **Human install (blocking for D-15 only)**; CPU path unaffected |
| cuDNN 9 for CUDA 12 | CUDA EP | **No** (only cuDNN 8 in alltalk) | - | Same as above |
| ONNX Runtime 1.30.1 gpu_cuda12 zip (380 MB) | D-08 | Downloadable (GitHub releases reachable) | - | CPU zip (83 MB) if the GPU zip is too big for CI |
| Nim 2.2.2, MinGW gcc 11.1 (choosenim), cmake 4.2.3 | build | Yes | gcc 11.1.0, cmake 4.2.3 | cmake 4.x needs `-DCMAKE_POLICY_VERSION_MINIMUM=3.5` for libfacedetection v3.0 (verified) |
| Docker (CLI -> Rancher Desktop engine) | D-16 | Yes | server 29.9.2 | - |
| ffmpeg/ffprobe CLI | 4K clip generation | Yes (WinGet) | libx264 works | in-repo `build/bin` if present |
| `unzip` (Git Bash), `tar.exe` (bsdtar) | extracting ORT zip | Yes | - | PowerShell `Expand-Archive` |
| Python (alltalk env w/ onnxruntime-gpu 1.24.1, numpy) | research only | Yes | - | not needed by the plan |
| VC++ 2015-2022 redistributable (`MSVCP140`, `VCRUNTIME140_1`) | onnxruntime.dll runtime | Presumed (any modern Windows dev PC) | - | install VC++ redist |
| Runtime DLLs beside honeyclip.exe today | existing build | `libgomp-1`, `libstdc++-6`, `libgcc_s_seh-1`, `libwinpthread-1`, `libdl`, OpenSSL 3 pair present in repo root | - | already handled |

**Missing dependencies with no fallback:** CUDA 12.8+ runtime + cuDNN 9 (only for the CUDA verification part; blocking for D-15).
**Missing dependencies with fallback:** none other.

## Validation Architecture

### Test Framework
| Property | Value |
|----------|-------|
| Framework | Nim `unittest` (existing `tests/unit.nim` style), plus Python E2E (`tests/test.py`) untouched |
| Config file | none; flags come from `nim.cfg` + command line |
| Quick run command | `nim c -d:ssl -d:sslVersion=3-x64 --gcc.exe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --gcc.linkerexe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --path:src -r tests/ml/<file>.nim 2>&1 \| tail -30` |
| Full suite command | `nimble test` (note: `tests/unit.nim` imports the whole tree and links FFmpeg; new ML tests are separate files that do not) |

Do not redirect nim output to `/dev/null`; pipe through `tail`.

### Phase Requirements -> Test Map
| Req ID | Behavior | Test Type | Automated Command | File Exists? |
|--------|----------|-----------|-------------------|-------------|
| GPU-03 | `resolveBackend` matrix: auto+all-ok -> cuda; auto+cuda fail -> cpu with reason; explicit cuda+fail -> `BackendUnavailable`; explicit cpu never probes; ORT missing -> libfacedetection notice | unit (fake probes) | `nim c ... -r tests/ml/t_backend.nim` | Wave 0 |
| GPU-03 | `auto` and `cpu` produce byte-identical `FaceRect` lists on the fixture frame (same model, same EP) | integration (ORT CPU, committed 230 KB YuNet fixture) | `... -r tests/ml/t_yunet_cpu.nim` | Wave 0 |
| GPU-01 | CUDA session creation + detection on the RTX 3090 Ti; log shows `[gpu] backend: cuda`; matches CPU within tolerance; timings printed | integration, **opt-in** (`HONEYCLIP_TEST_CUDA=1`, requires CUDA 12.8+/cuDNN 9) | `HONEYCLIP_TEST_CUDA=1 nim c ... -r tests/ml/t_cuda_parity.nim` plus manual CLI run below | Wave 0 (skips with clear reason otherwise) |
| GPU-01 | CLI: `honeyclip reframe face4k.mp4 --gpu cuda` and `--gpu cpu` on a scratch copy (no cache) -> compare face JSON/counts, log lines | manual-scripted | `tests/ml/compare_backends.sh` (new) | Wave 0 |
| GPU-02 | CoreML path compiles and logs; requested on non-mac -> clear error | unit (compile-time guard) + **manual UAT on a Mac (D-17)** | `... -r tests/ml/t_backend.nim` | Wave 0; UAT item |
| GPU-03 | Explicit unavailable backend exits non-zero with message (`--gpu cuda` with ORT/CUDA absent) | CLI smoke | `honeyclip reframe clip.mp4 --gpu cuda; echo $?` | Wave 0 |
| MEM-01 | Pool allocates exactly N buffers once; `totalAcquired == sampled frames`; no per-frame allocation (alloc counter / `allocations == N`) | unit (threads, synthetic producer) | `... -r tests/ml/t_framequeue.nim` | Wave 0 |
| MEM-02 | Slow consumer + fast producer: `maxDepthSeen <= maxQueueFrames`; producer blocks; clean join on EOF, on consumer error (cancel) and on producer error (message propagated) | unit (threads) | `... -r tests/ml/t_framequeue.nim` | Wave 0 |
| MEM-02 | Logged estimate equals `n * w*h*3` actually allocated | unit | same file | Wave 0 |
| MEM-02 / D-18 | 4K clip 20 s vs 60 s: report peak working set, assert growth <= ~15%, print against the queue bound | integration + report | `tests/ml/peakmem_4k.sh` (new) using `HONEYCLIP_REPORT_PEAK_MEM`/info line | Wave 0 |
| (decode) | `decode()` on synthetic 12-output tensors yields expected boxes; NMS keeps highest; padding/clip correct | unit (no ORT, no model) | `... -r tests/ml/t_yunet_decode.nim` | Wave 0 |
| D-05 | `ensureModel` with mock download: success; hash mismatch deletes file + fails; download failure -> reason; `.part` cleanup; existing valid file skips network | unit (injected `DownloadFn`) | `... -r tests/ml/t_modelcache.nim` | Wave 0 |
| D-05 | Live pinned-URL download smoke (never in CI) | manual | `HONEYCLIP_TEST_NETWORK=1 ... -r tests/ml/t_modelcache_live.nim` | Wave 0, skipped by default |
| Success crit. 5 | Windows decision documented (docs + `--help` text) | doc check | `grep` in README/PERFORMANCE/TROUBLESHOOTING | Wave 0 |
| D-16 | Linux in Docker: build with apt FFmpeg 8.0.1 + PCRE 8.45 + ORT linux-x64 tgz; run `t_faces`-style harness and `reframe --gpu auto` -> logs CPU fallback; queue tests pass on Linux | docker (CLI only, throwaway) | `docker build -f <scratch>/Dockerfile.linux-ml <scratch ctx>` then `docker run --rm IMG sh -c "..."` | Wave 0 (Dockerfile lives in repo `scripts/docker/` or scratch) |
| (pre-existing) | sampled frame count ~= duration x baseFps under a build WITH the `fps` filter | Docker integration | harness prints `frames with results` | Wave 0 |

### Sampling Rate
- **Per task commit:** the single relevant `tests/ml/t_*.nim` file (seconds; no FFmpeg link).
- **Per wave merge:** all `tests/ml/t_*.nim` + `nimble test`.
- **Phase gate:** full suite green, Docker Linux run green, CUDA parity run executed on this PC after the human CUDA install, peak-memory report captured, UAT list updated (macOS CoreML) before `/gsd:verify-work`.

### Wave 0 Gaps
- [ ] `tests/ml/t_backend.nim`, `t_yunet_decode.nim`, `t_yunet_cpu.nim`, `t_modelcache.nim`, `t_framequeue.nim`, `t_cuda_parity.nim` - new
- [ ] `tests/fixtures/yunet/face_detection_yunet_2026may.onnx` (229,738 B, MIT; commit with a `LICENSE-YuNet.txt` note) and a small face frame fixture (e.g. raw BGR 320x320 ~ 300 KB, or PNG decoded via ffmpeg at test time) from the public-domain astronaut image
- [ ] A **tiny synthetic ONNX** or reuse the YuNet fixture as the generic "any model" for loader tests; ArcFace real-inference tests are skip-with-reason unless `HONEYCLIP_ARCFACE_MODEL` is pre-seeded
- [ ] `build/test-media/` 4K clip generation script (gitignored output)
- [ ] Human-verify checkpoint: install CUDA 12.8+/cuDNN 9 (or point `HONEYCLIP_CUDA_DIR` at redistributable DLLs)
- [ ] Docker scratch Dockerfile (ubuntu:26.04, apt `libav*-dev libx264-dev libmp3lame-dev libopus-dev libdav1d-dev libssl-dev`, Nim 2.2.2 tarball, `nimble install -y --depsOnly`, PCRE 8.45)
- [ ] Framework install: none (Nim present)

## Security Domain

`security_enforcement` is not set to false in config (treated as enabled).

### Applicable ASVS Categories

| ASVS Category | Applies | Standard Control |
|---------------|---------|-----------------|
| V2 Authentication | no | - |
| V3 Session Management | no | - |
| V4 Access Control | no | - |
| V5 Input Validation | yes | Validate `--gpu` against an enum; validate model file/ONNX loading errors; reject path traversal in override env vars the same way `isSafeVoiceName` does; clip boxes/dimensions before indexing buffers; bound `maxQueueFrames` (min 1, sane max) |
| V6 Cryptography | yes | SHA-256 via `checksums/sha2` - never hand-rolled; HTTPS only for model URLs (https or localhost for tests, like `HONEYCLIP_ELEVENLABS_URL`); pinned digests, mismatch deletes file |
| V10/V12 (supply chain, files) | yes | Pinned URL + SHA-256 for ORT archives and models; never execute downloaded code other than the pinned, hash-verified DLL; load DLLs by absolute path (no search-path hijack) |

### Known Threat Patterns for this stack

| Pattern | STRIDE | Standard Mitigation |
|---------|--------|---------------------|
| DLL search-order hijack (`onnxruntime.dll`, CUDA DLLs found via PATH/CWD) | Tampering / Elevation | Absolute-path `loadLib` from exe dir / `HONEYCLIP_ORT_DIR`; ORT itself loads providers from `onnxruntime.dll`'s dir; document that `HONEYCLIP_CUDA_DIR`/PATH entries are trusted user config |
| Tampered model/archive download | Tampering | SHA-256 pin, `.part` then rename, delete on mismatch (D-05) |
| Model file zip-slip / traversal via env or cache names | Tampering | Fixed filenames from the spec table, never from remote input |
| Resource exhaustion on huge frames | DoS | Bounded pool (MEM-02), size checks against pool slot capacity before `copyMem` |
| Thread data race / use-after-free on shutdown | Tampering/DoS | Single Lock for all queue state; join thread before freeing shared memory (Pattern 5) |
| Untrusted ONNX model execution | Tampering | Only pinned models by default; user-supplied paths are the user's trust decision |

## Sources

### Primary (HIGH confidence)
- ONNX Runtime GitHub release API (`gh api repos/microsoft/onnxruntime/releases/tags/v1.30.1|v1.31.1|v1.32.0`): asset names, sizes, SHA-256 digests, v1.32.0 release notes (plugin EP, osx-arm64 only)
- ORT source at tag v1.30.1: `onnxruntime/core/session/provider_bridge_ort.cc` (CUDA_V2 returns failure status; `ProviderLibrary::Load`), `onnxruntime/core/platform/windows/env.cc` (`LoadLibraryExW(..., LOAD_WITH_ALTERED_SEARCH_PATH)`), `include/onnxruntime/core/session/onnxruntime_c_api.h` (v1.30.1 compiled under MinGW gcc 11.1; `ORT_API_VERSION 30`, `ORTCHAR_T`, CUDA/CoreML APIs), `coreml_provider_factory.h`
- https://onnxruntime.ai/docs/execution-providers/CUDA-ExecutionProvider.html - requirement rows (CUDA 12.8+/cuDNN 9 through 1.30.x), options `use_tf32`, `cudnn_conv_algo_search`, C API sample
- Zip central-directory and PE-import inspection of `onnxruntime-win-x64-gpu_cuda12-1.30.1.zip` via HTTP range reads (DLL list, CUDA dependency list)
- https://github.com/opencv/opencv_zoo/tree/48b10fa505aeb51fbd127fc60a5c660040e823b7/models/face_detection_yunet (README, MIT LICENSE, LFS pointers, `yunet.py` defaults) and `opencv/opencv` `modules/objdetect/src/face_detect.cpp` (decode, padding, NMS)
- Local runs: YuNet I/O and detection with onnxruntime 1.24.1 CPU; libfacedetection v3.0 build + Nim link on MinGW gcc 11.1; Nim 2.2.2 honeyclip build + `faces()` run in an Ubuntu 26.04 container (apt FFmpeg 8.0.1); Windows `faces()` run on the in-tree custom FFmpeg
- Repo files read: `src/ml/*.nim`, `src/analyze/faces.nim`, `src/tracking/embeddings.nim`, `tracker.nim`, `src/cmds/reframe.nim`, `engagement.nim`, `src/log.nim`, `src/voice/catalog.nim`, `src/config.nim`, `honeyclip.nimble`, `nim.cfg`, `tests/unit.nim`, `tests/performance_validation.nim`

### Secondary (MEDIUM confidence)
- https://github.com/onnx/models/tree/c5cae0f1942c8d7727372c7b1f6b485aa39e4421/validated/vision/body_analysis/arcface (README, Apache-2.0, LFS pointer oid/size; graph head/tail inspected via Range requests)
- ORT GitHub issues/search results on `onnxruntime_providers_cuda.dll` LoadLibrary error 126 naming `cudnn64_9.dll` / `cublasLt64_12.dll` as the missing dependency

### Tertiary (LOW confidence)
- Behaviour of `GetAvailableProviders` with unloadable CUDA, System32 WinML shadowing, CoreML dynamic-shape partitioning, cuDNN sub-DLL loading (all tagged `[ASSUMED]`)

## Metadata

**Confidence breakdown:**
- Standard stack: HIGH for ORT/YuNet pins and API facts (digests, headers, source verified); MEDIUM for ArcFace preprocessing; CUDA end-to-end on this PC unverified (no CUDA installed)
- Architecture: HIGH for decode/queue design and Windows ORT approach (verified pieces: header under MinGW, libfacedetection link, `faces()` behaviour on both platforms); MEDIUM for CoreML
- Pitfalls: HIGH for items marked VERIFIED (wide-char path, fps timestamp bug, libpcre, audio failure, cache interaction); MEDIUM/LOW for the [ASSUMED] ones

**Research date:** 2026-12-12
**Valid until:** 2027-01-11 (30 days; ORT releases roughly monthly; re-check the pin table and the CUDA requirements page if the pin is bumped)
