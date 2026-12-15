---
phase: 26-gpu-and-memory-wiring
fixed_at: 2026-12-15T11:45:00Z
review_path: .planning/phases/26-gpu-and-memory-wiring/26-REVIEW.md
iteration: 1
findings_in_scope: 16
fixed: 16
skipped: 0
status: all_fixed
---

# Phase 26: Code Review Fix Report

**Fixed at:** 2026-12-15
**Source review:** .planning/phases/26-gpu-and-memory-wiring/26-REVIEW.md
**Iteration:** 1

**Summary:**
- Findings in scope: 16 (CR-01..CR-04, WR-01..WR-12; IN-* out of scope)
- Fixed: 16
- Skipped: 0

Findings marked "requires human verification" change logic (fallback chain, decode loop, cache-write rules). Tests cover them, but a person should still read the logic.

## Fixed Issues

### CR-01: `nvidia-smi` is executed from the current working directory on Windows

**Files modified:** `src/ml/detector.nim`, `src/ml/backend.nim`, `tests/ml/t_backend.nim`
**Commit:** b3689b3c
**Applied fix:** `deviceNameProbe` now finds `nvidia-smi` with `findExeOnPath` (absolute PATH entries only, never the CWD). It starts the process with `startProcess` and no shell. The probe is also lazy: the new `Probes.deviceNameFn` runs only when CUDA is chosen, so `--gpu cpu` and auto-without-CUDA never start it. A new test checks that it is lazy.

### CR-02: CUDA/cuDNN dependency DLLs can be planted in the CWD

**Files modified:** `src/ml/onnx.nim`
**Commit:** ab824307
**Applied fix:** `hardenDllSearch()` calls `SetDllDirectoryW("")` from kernel32 once on Windows. It runs at the start of `loadOrtFrom` and in `prepareCudaSearchPath`, before ORT or any provider DLL loads. `prepareCudaSearchPath` still prepends to PATH as before. CUDA still loads with HONEYCLIP_CUDA_DIR/CUDA_PATH: t_cuda_parity matched on 5 of 5 inputs.

### CR-03: `broll` and `chapters` compute the media duration with a frame rate

**Files modified:** `src/av.nim`, `src/cmds/broll.nim`, `src/cmds/chapters.nim`, `tests/unit.nim`
**Commit:** 0f4230d1
**Applied fix:** New `av.streamDurationMs` uses the first video (else audio) stream's own `time_base`, and falls back to the container duration. broll and chapters now use it. A unit test was added. engage, clips and analyze pass `analysisRate` only to `analyzeEngagement`, which takes its duration from the container or transcript, so they were not affected. Checked on face720_10s.mp4: 10000 ms (the old formula gave 4,608,000,000 ms).

### CR-04: A CUDA failure raised from `CreateSession` bypasses the ONNX CPU retry

**Files modified:** `src/ml/detector.nim`, `tests/ml/t_detector.nim`
**Commit:** fda8fd59
**Status:** fixed: requires human verification (logic)
**Applied fix:** Any failure creating the accelerated session is now handled the same way, whether it is an `OrtProviderError`, a plain `OrtError` from CreateSession, or a non-ORT error:
- explicit cuda/coreml: raises `BackendUnavailable` (D-04);
- auto: retries ONNX on CPU and logs the reason (D-03);
- only a failed CPU session falls back to libfacedetection.

The session factory can now be injected (`SessionFactory`). New tests inject CreateSession failures for: auto (CPU retry), explicit cuda (OrtError and OrtProviderError both raise), both sessions failing (libfd), and cpu (libfd).

### WR-01: OrtSession and OrtEnv have `=destroy` but no `=copy` guard

**Files modified:** `src/ml/onnx.nim`, `src/tracking/tracker.nim`
**Commit:** 313eabf2
**Applied fix:**
- `=copy` is `{.error.}` for OrtEnv, OrtSession and OrtValue, in both the ORT and stub builds.
- OrtValue's borrow-on-copy hook and its `borrowed` field are removed.
- `run` reads input handles by index, with no copies.
- In `tracker.updateTracks`, the `let embedder = tracker.embedder.get()` copy is replaced by a call through the Option.

A scratch compile confirmed the guard turns a FaceEmbedder copy into a compile error, and that `updateTracks` compiles when it is instantiated.

### WR-02: `FaceEmbedder` releases the OrtEnv before its OrtSession

**Files modified:** `src/tracking/embeddings.nim`
**Commit:** 983b42ba
**Applied fix:** `session` is now declared before `env`, so the session is destroyed first. t_embedder passes, including the opt-in real ArcFace similarity test.

### WR-03: A failed `initOrtEnv` leaves `sharedEnv` non-nil with a nil handle

**Files modified:** `src/ml/detector.nim`
**Commit:** f38042e6
**Applied fix:** The env is created first. The pointer is allocated and cached only after `initOrtEnv` succeeds.

### WR-04: YuNet output tensors are indexed without checking their size

**Files modified:** `src/ml/onnx.nim`, `src/ml/yunet.nim`, `src/ml/yunet_decode.nim`, `tests/ml/t_yunet_decode.nim`
**Commit:** a9d08346
**Applied fix:**
- Bound `GetTensorTypeAndShape`, `GetTensorShapeElementCount` and `ReleaseTensorTypeAndShapeInfo`, exposed as `onnx.tensorElementCount` (with a stub version).
- `yunetCountMismatch` checks the cls/obj/bbox counts against the padded input size. `detect` raises `OrtError` on a mismatch, which then falls back through WR-07.
- Added unit tests.

### WR-05: The face cache key ignores `HONEYCLIP_FACE_MODEL`

**Files modified:** `src/ml/detector.nim`, `tests/ml/t_detector.nim`
**Commit:** de3f3326
**Applied fix:** A model other than the pinned YuNet adds `+<sha256[0..11]>` to `detectorId`. The pinned model, or its cache path that ensureModel has already verified, keeps the plain ID and is not hashed again. The model is 229 KB, so hashing it is cheap. Tests were added.

### WR-06: The fixed `.part` file name races between concurrent processes

**Files modified:** `src/ml/modelcache.nim`, `tests/ml/t_modelcache.nim`
**Commit:** e1776075
**Applied fix:** Downloads go to `<name>.<pid>.<16 hex from urandom>.part`, and nothing removes another process's partial file any more. SHA verification and cleanup are kept. The file is then renamed into place with `moveFile`. If the rename fails because another run already installed a copy that verifies, that copy is used. A test checks that another process's `.part` file is left alone.

### WR-07: An inference error mid-run has no fallback and leaks the queue, filter graph and decoder

**Files modified:** `src/ml/detector.nim`, `src/analyze/faces.nim`, `tests/ml/t_detector.nim`
**Commit:** be1a41a0
**Status:** fixed: requires human verification (logic)
**Applied fix:**
- **Cleanup:** freeing the queue, filter graph and decoder moved into the `finally`, after `joinThread`.
- **Recovery:** a detect error calls the new `detector.recoverFromFailure`.
  - auto/cpu: steps down one level (accelerated YuNet, then YuNet on CPU, then libfacedetection), prints the notices and re-runs the same frame.
  - explicit cuda/coreml: returns false, and `faces()` exits with `error` (non-zero) after cleanup.
- **Cache:** results that mix two detector kinds are not cached.
- **Tests:** cover the full chain, the explicit case and a failed CPU re-open.

### WR-08: `av_seek_frame` failure is ignored, so an empty face result is cached

**Files modified:** `src/analyze/faces.nim`
**Commit:** def64a4e
**Status:** fixed: requires human verification (logic)
**Applied fix:** The rewind result is now checked:
- On failure it falls back to `avformat_seek_file(fmt, -1, int64.low, 0, 0, 0)`.
- If both fail, it prints a warning and the result is not cached.
- An empty result from a stream with a real duration is not cached either.

### WR-09: After falling back to libfacedetection, the backend log line still claims ONNX

**Files modified:** `src/ml/detector.nim`, `tests/ml/t_detector.nim`
**Commit:** 712691b0
**Applied fix:**
- `fallback()` sets `useOnnx=false`, `backend=CPU` and `reason=why`.
- The new `backendLogLine(d)` prints `[gpu] backend: libfacedetection (cpu; ...)` or `[gpu] backend: none (...)` based on the detector kind. ONNX detectors keep `decisionLogLine`.
- `lastBackendDecision()` now matches the detector that actually runs.

### WR-10: The reframe sendcmd temp directory has a predictable name

**Files modified:** `src/cmds/reframe.nim`
**Commit:** 05e4ffc9
**Applied fix:** The directory is created with `std/tempfiles.createTempDir("honeyclip_reframe_", "")`, which picks a random name and creates it exclusively. The directory creation, the `crop.cmd` write and the ffmpeg run are all inside the `try/finally` that removes the directory. After the smoke reframe run, no `honeyclip_reframe_*` directory was left behind.

### WR-11: `--arcface auto` downloads and loads a 261 MB model that is never used

**Files modified:** `src/cmds/reframe.nim`, `README.md`, `TROUBLESHOOTING.md`
**Commit:** f4ba3c8b
**Applied fix:**
- `--arcface auto|PATH` is still accepted. It now only prints `ArcFace: --arcface is not used by reframe yet ...`. Nothing is downloaded, hashed or loaded, so the double hashing is gone too.
- The help text, README (Models section and env table) and TROUBLESHOOTING are updated.
- The model already in `%LOCALAPPDATA%\honeyclip\models` was not touched.
- Checked: `reframe --arcface auto` with an empty `HONEYCLIP_MODELS_DIR` exits 0, prints the notice and downloads nothing.

### WR-12: The filter graph is never drained at EOF, and only one sink frame is pulled per input frame

**Files modified:** `src/analyze/faces.nim`
**Commit:** bbe068ab
**Status:** fixed: requires human verification (logic)
**Applied fix:**
- The new `drainSink` loops `av_buffersink_get_frame` after every buffersrc write.
- After the decoder flush, `av_buffersrc_add_frame(src, nil)` signals EOF and the sink is drained.
- The sink status no longer shares the decoder's `ret` variable. Sharing it ended the receive loop early whenever the sink had nothing ready.

On face720_10s, the harness JSON is identical before and after this change.

## Verification

- **tests/ml/t_\*.nim:** every file passes with no failures:
  - t_backend 16, t_detector 25, t_embedder 10, t_fixtures 2, t_framequeue 6, t_libfd 1, t_modelcache 13, t_ort_load 10, t_parity 8, t_peakmem 3, t_yunet_cpu 4, t_yunet_decode 14.
  - Skipped by design: t_cuda_parity, which passes with HONEYCLIP_TEST_CUDA=1 (5/5 matched), and t_modelcache_live, which needs the network.
- **tests/unit.nim:** 443 OK, 0 failed.
- **Build:** `nimble make` produced a new honeyclip.exe.
- **CLI smoke:** `bash tests/ml/cli_gpu_smoke.sh` gave 0 failures, and so did `EXPECT_CUDA=1` with the CUDA env set.
- **Backend parity:** `A=cpu B=cuda bash tests/ml/compare_backends.sh` passed (face720_10s and face4k_20s, 0 mismatches).

---

_Fixed: 2026-12-15_
_Fixer: Claude (gsd-code-fixer)_
_Iteration: 1_
