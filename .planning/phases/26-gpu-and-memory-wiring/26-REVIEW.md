---
phase: 26-gpu-and-memory-wiring
reviewed: 2026-12-14T00:00:00Z
depth: standard
files_reviewed: 34
files_reviewed_list:
  - honeyclip.nimble
  - nim.cfg
  - src/ml/onnx.nim
  - src/ml/backend.nim
  - src/ml/detector.nim
  - src/ml/yunet.nim
  - src/ml/yunet_decode.nim
  - src/ml/parity.nim
  - src/ml/modelcache.nim
  - src/ml/framequeue.nim
  - src/ml/facedetect.nim
  - src/ml/gpu_runtime.nim
  - src/util/peakmem.nim
  - src/analyze/faces.nim
  - src/analyze/engagement.nim
  - src/av.nim
  - src/ffmpeg.nim
  - src/cmds/reframe.nim
  - src/cmds/engagement.nim
  - src/cmds/clips.nim
  - src/cmds/broll.nim
  - src/cmds/analyze.nim
  - src/cmds/chapters.nim
  - src/reframe/compositor.nim
  - src/tracking/embeddings.nim
  - src/tracking/tracker.nim
  - scripts/docker/Dockerfile.linux-ml
  - scripts/docker/linux-ml-checks.sh
  - scripts/docker/run-linux-ml.sh
  - tests/ml/cli_gpu_smoke.sh
  - tests/ml/compare_backends.sh
  - tests/ml/peakmem_4k.sh
  - tests/ml/faces_harness.nim
  - tests/ml/compare_faces.nim
findings:
  critical: 4
  warning: 12
  info: 9
  total: 25
status: issues_found
---

# Phase 26: Code Review Report

**Reviewed:** 2026-12-14
**Depth:** standard (diff range `249e6edd~1..HEAD`)
**Files Reviewed:** 34
**Status:** issues_found

## Summary

The FrameQueue itself is sound. All state is under one lock, there are no lost wakeups, and the bound is exact. The decode thread is cancelled and joined in a `finally`. YuNet decode rejects NaN and Inf, and the model cache does the `.part`, SHA-256 and delete-on-mismatch steps correctly.

The serious problems are elsewhere:

- **Two code-execution paths on Windows.** Both come from the current working directory (CWD), the folder honeyclip is run from:
  - `nvidia-smi` is resolved with `std/os.findExe`, which looks in the CWD first. The repo already has a CWD-safe `findExeOnPath`.
  - The CUDA/cuDNN DLLs that ORT's CUDA provider pulls in are searched for in the CWD before PATH. Nothing removes the CWD from the DLL search order.

  Both happen on the default `--gpu auto` path.
- **Wrong durations in two commands.** Switching `tb` to a frame rate (`analysisRate`) broke the duration math in `broll` and `chapters`.
- **A broken fallback chain.** A CUDA failure raised from `CreateSession` (not from appending the provider) skips the ONNX CPU retry and drops straight to libfacedetection. With an explicit `--gpu cuda` it does not error, which breaks D-04.
- **Latent memory bugs.** OrtSession and OrtEnv lifetimes depend on Nim never copying them (no `=copy` hook). OrtValue's borrow-on-copy design can leave dangling handles.

## Critical Issues

### CR-01: `nvidia-smi` is executed from the current working directory on Windows (planted .exe/.bat/.cmd runs)

**File:** `src/ml/detector.nim:53-61` (called from `realProbes`, line 88)
**Issue:** `deviceNameProbe` uses `std/os.findExe("nvidia-smi")`. On Windows, Nim 2.2.2's `findExe` checks the **current directory first** (`checkCurrentDir()` runs unconditionally on non-POSIX), trying the extensions `exe`, `cmd` and `bat` (`ExeExts`). The result then goes to `execCmdEx`, which runs it through the shell.

`realProbes()` runs on every `faces()` call. That covers the default `--gpu auto` and `--gpu cpu`, and it also runs on a face-cache hit, because the detector is opened before the cache check. So running `honeyclip engage video.mp4` inside a folder that contains a `nvidia-smi.bat` (for example an extracted asset zip) runs that file. This is the exact hazard `src/util/exe.nim:findExeOnPath` was written to prevent.
**Fix:**
```nim
import ../util/exe   # findExeOnPath: absolute PATH entries only, never CWD

proc deviceNameProbe(): string =
  let exe = findExeOnPath("nvidia-smi")
  if exe.len == 0: return ""
  try:
    let p = startProcess(exe, args = ["--query-gpu=name", "--format=csv,noheader"],
                         options = {poStdErrToStdOut})   # no shell
    defer: p.close()
    let o = p.outputStream.readAll()
    if p.waitForExit() == 0: result = firstLine(o)
  except CatchableError: result = ""
```
Also make `deviceName` lazy so it runs only when CUDA was actually chosen.

### CR-02: CUDA/cuDNN dependency DLLs can be planted in the CWD (searched before PATH)

**File:** `src/ml/onnx.nim:255-273` (`prepareCudaSearchPath`), `src/ml/onnx.nim:301-315` / `334-353` (CUDA append)
**Issue:** ORT loads `onnxruntime_providers_cuda.dll` by absolute path with `LOAD_WITH_ALTERED_SEARCH_PATH`. That DLL's imports (`cudart64_12.dll`, `cublas64_12.dll`, `cublasLt64_12.dll`, `cufft64_11.dll`, `cudnn64_9.dll`), and the cuDNN sub-libraries cuDNN loads by bare name at run time, are then resolved in this order:

1. the DLL's directory
2. System32 and the Windows directories
3. **the current directory**
4. PATH

`prepareCudaSearchPath` only *prepends to PATH*, which comes after the CWD. Nothing in `src/` calls `SetDllDirectoryW` or `SetDefaultDllDirectories`. The CUDA probe runs under the default `--gpu auto` whenever `nvcuda.dll` exists, which is any machine with an NVIDIA driver, even with no CUDA toolkit installed. A `cublas64_12.dll` in the folder where the user runs honeyclip is therefore loaded and executed. RESEARCH section "Security Domain" names DLL search-order hijack as a threat; the mitigation covers only `onnxruntime.dll` itself.
**Fix:** Remove the CWD from the process DLL search order once, before `loadOrt`/`probeCuda` (for example at the top of `loadOrt` or in `main`):
```nim
when defined(windows):
  proc SetDllDirectoryW(p: WideCString): int32 {.stdcall, dynlib: "kernel32", importc.}
  discard SetDllDirectoryW(newWideCString(""))   # drops CWD from standard + altered search order
```
Optionally, add the `HONEYCLIP_CUDA_DIR` / `%CUDA_PATH%\bin` directories with `SetDllDirectoryW(dir)` instead of an empty string, so they come before System32-adjacent lookups.

### CR-03: `broll` and `chapters` compute the media duration with a frame rate instead of the stream time_base

**File:** `src/cmds/broll.nim:204-211`, `src/cmds/chapters.nim:227-235`
**Issue:** Phase 26 changed `tb` from `container.video[0].time_base` (a tick length, e.g. 1/15360) to `container.analysisRate()` (a frame rate, e.g. 30/1). Both files still compute `duration_ticks * tb.num / tb.den * 1000`, which now multiplies ticks by 30 instead of dividing by 15360. A 60 s clip comes out as roughly 2.7e10 ms.

The bad `durationMs` feeds `selectInsertions` and `renderWithBroll` (broll.nim:230, 277). The bad `duration` feeds the chapter list and the scene-mode dummy timeline (chapters.nim:258, 319). `src/render/proxy.nim:266` uses the same pattern, but that file did not change `tb`.
**Fix:**
```nim
let st = if container.video.len > 0: container.video[0] else: container.audio[0]
let durationMs =
  if st.duration != AV_NOPTS_VALUE:
    int64(float64(st.duration) * float64(st.time_base.num) / float64(st.time_base.den) * 1000.0)
  else:
    int64(container.duration * 1000.0)
```
Add a unit or e2e check on the printed duration for a known clip.

### CR-04: A CUDA failure raised from `CreateSession` bypasses the ONNX CPU retry, and an explicit `--gpu cuda` silently runs libfacedetection

**File:** `src/ml/detector.nim:122-144`
**Issue:** Only `OrtProviderError` gets the "retry YuNet on CPU" or "explicit → BackendUnavailable" handling. `OrtProviderError` comes only from `appendCuda` (provider append). CUDA failures that ORT reports while *creating the session* reach `createSession` → `checkOrt` as a plain `OrtError`. Examples: driver too old (`CUDA failure 35`), no usable device, cuDNN sub-library load failures, out-of-memory during allocator init.

Those land in the generic `except CatchableError` branch, which:
- with `--gpu cuda` **does not raise**: it falls back to libfacedetection and exits 0, breaking D-04;
- with `--gpu auto`, skips the ONNX CPU provider and goes straight to libfacedetection, breaking D-03 ("libfacedetection only if the ONNX model or ORT cannot be loaded"). The results change, and the cache key flips to `libfd-v3`.
**Fix:**
```nim
  try:
    result.yunet = newYuNetDetector(env, m.path, backendUsed)
  except OrtError as e:            # provider append OR session creation
    if explicit:
      raise newException(BackendUnavailable,
        "--gpu " & $req & " requested but the session failed: " & e.msg)
    if backendUsed != CPU:
      # retry the same model on the ONNX CPU provider (D-03)
      ...
    else:
      result.fallback(e.msg)
```
Keep the generic `CatchableError` catch only for non-ORT errors.

## Warnings

### WR-01: OrtSession and OrtEnv have `=destroy` but no `=copy` guard; OrtValue's borrow-on-copy can dangle

**File:** `src/ml/onnx.nim:227-248`; latent copy site `src/tracking/tracker.nim:97`
**Issue:**
- **OrtSession and OrtEnv.** Each owns a handle released in `=destroy`, but Nim's default `=copy` duplicates the pointer. Any copy of `FaceDetector`, `YuNetDetector`, `FaceEmbedder`, `FaceTracker` or `Option[FaceEmbedder]` therefore double-releases the session/env. Example: `let embedder = tracker.embedder.get()` at tracker.nim:97 is a `lent` result bound with `let` and is not guaranteed to be a cursor. Today it is unreachable only because `updateTracks` has no callers.
- **OrtValue's `=copy`.** It turns the destination into a *borrower*:
  - if the original is destroyed first (e.g. `result = outs[0]` from a proc whose local `outs` dies), the copy dangles;
  - if `dest` already owned `src.handle` (self-assignment), the handle leaks.
**Fix:** Make these types move-only so copies fail at compile time:
```nim
proc `=copy`*(d: var OrtSession, s: OrtSession) {.error: "OrtSession is move-only".}
proc `=copy`*(d: var OrtEnv, s: OrtEnv) {.error: "OrtEnv is move-only".}
proc `=copy`*(d: var OrtValue, s: OrtValue) {.error: "OrtValue is move-only".}
```
In `run`, build the input array from raw handles (it already does: `inputHandles`), so callers never need to copy an OrtValue.

### WR-02: `FaceEmbedder` releases the OrtEnv before its OrtSession

**File:** `src/tracking/embeddings.nim:12-17`
**Issue:** Nim destroys object fields in declaration order, so `env` (declared first) is released before `session`. ORT requires the environment to outlive its sessions. This works today only because `detector.sharedOrtEnv()` holds an extra reference to the ORT singleton env. An embedder created without the face detector's env (the tests, or a future command) frees the env first, and `ReleaseSession` then touches a destroyed environment.
**Fix:** Declare `session` before `env`, or drop the per-embedder env and use `sharedOrtEnv()`.

### WR-03: A failed `initOrtEnv` leaves `sharedEnv` non-nil with a nil handle

**File:** `src/ml/detector.nim:37-42`
**Issue:** `sharedEnv = create(OrtEnv)` is assigned before `initOrtEnv()` can raise. Every later `sharedOrtEnv()` call returns the zero env, and `CreateSession(nil env, ...)` crashes inside ORT instead of reporting an error.
**Fix:**
```nim
if sharedEnv == nil:
  let e = initOrtEnv()          # may raise; nothing cached yet
  sharedEnv = create(OrtEnv)
  sharedEnv[] = e
```

### WR-04: YuNet output tensors are indexed without checking their size

**File:** `src/ml/yunet.nim:30-37`, `src/ml/yunet_decode.nim:86-101`
**Issue:** `decodeYuNet` reads `cls/obj[si][0 ..< rows*cols]` and `bbox[si][0 ..< rows*cols*4]` straight from `GetTensorMutableData`, assuming the shapes match `padW/padH`. The pinned model is hash-verified, but `HONEYCLIP_FACE_MODEL` deliberately skips hashing, so any other YuNet export (e.g. a fixed 640x640 `2023mar` build) gives out-of-bounds reads of ORT memory. The `outs.len < 9` guard can never fire, because `run` always returns `outputNames.len` (12) values.
**Fix:** Bind `GetTensorTypeAndShape` + `GetTensorShapeElementCount` (+ `ReleaseTensorTypeAndShapeInfo`) in onnx.nim. In `detect`, return `@[]`, or raise a clear `OrtError`, when `count(cls_s) != (padW div s)*(padH div s)` or `count(bbox_s) != 4*that`.

### WR-05: The face cache key ignores `HONEYCLIP_FACE_MODEL`, so stale results are served

**File:** `src/analyze/faces.nim:618`, `src/ml/detector.nim:148-152`, `src/ml/yunet_decode.nim:11`
**Issue:** `detectorId` is the constant `yunet-2026may-s0.6-n0.3` whatever model file was loaded. After a user points `HONEYCLIP_FACE_MODEL` at a different model, or the reverse, `faces()` returns the other model's cached detections.
**Fix:** When `ensureModel` returned the override path, add a model fingerprint to the detector ID, e.g. `YuNetDetectorId & "+" & sha256File(path)[0..11]`, or the size plus mtime.

### WR-06: The fixed `.part` file name races between concurrent processes

**File:** `src/ml/modelcache.nim:104-124`
**Issue:** Every process downloads to `<cache>/<name>.part`, and each one first `removeFile(part)`. Two honeyclip runs on first use (batch scripts, parallel CI jobs) delete or overwrite each other's partial file. On Windows the `removeFile` of an open file throws, which is caught and turned into a fallback. On POSIX the second writer unlinks the first's file, so one run reports "checksum mismatch" and falls back to libfacedetection with a different cache key.
**Fix:** Download to a unique temp name in the same directory, e.g. `dest & "." & $getCurrentProcessId() & "." & $rand(int.high) & ".part"`. Verify it, then `moveFile` (atomic replace). If `dest` appeared meanwhile and matches, just delete the temp file.

### WR-07: An inference error mid-run has no fallback and leaks the queue, filter graph and decoder

**File:** `src/analyze/faces.nim:678-728`
**Issue:** If `detectFaces` raises (`OrtError` from `Run`: CUDA out-of-memory, a GPU driver reset (TDR), the device lost), the `finally` correctly cancels and joins the worker. However:
- `freeFrameQueue`, `avfilter_graph_free` and `avcodec_free_context` run only on the normal path, so they leak;
- the whole command dies: `reframe` calls `faces()` with no try, so the user gets a raw stack trace;
- there is no retry on the CPU provider, although D-03 promises a CPU path that gives the same results.
**Fix:** Move the cleanup into the `finally` (after `joinThread`). Wrap `detectFaces` so a CUDA `OrtError` under `gcAuto` re-opens the detector on CPU (`openFaceDetector(gcCpu)`) and re-runs the current slot. Under an explicit backend, raise a `BackendUnavailable`-style message that the command turns into `error`.

### WR-08: `av_seek_frame` failure is ignored, so an empty face result is cached silently

**File:** `src/analyze/faces.nim:670-672`, `739`
**Issue:** The rewind is "best effort". If it fails (a non-seekable input, a demuxer with no index entry at or before 0), the shared container stays at EOF after the audio and motion stages. The decode thread then reads nothing, `faces()` returns `@[]`, and `writeFaceCache` stores that empty result under the real cache key. Every later run is wrong too.
**Fix:** Check the return value. Fall back to `avformat_seek_file(fmt, -1, int64.low, 0, 0, 0)`, and on failure `error` or warn. Also don't write the cache when zero frames were decoded but the stream has a non-zero duration.

### WR-09: After falling back to libfacedetection, the backend log line still claims ONNX

**File:** `src/ml/detector.nim:109-118`, `133-144`; `src/ml/backend.nim:114-120`
**Issue:**
- The model-unavailable and session-failure fallbacks set `backend = CPU` but leave `useOnnx = true` and, in the model-unavailable path, the old `reason`.
- `decisionLogLine` then prints e.g. `[gpu] backend: cpu (NVIDIA GeForce RTX 3090 Ti)` while libfacedetection is running.
- `reframe` uses `lastBackendDecision().useOnnx` to pick the ArcFace backend from this same, wrong state.
**Fix:** In `fallback()`, set `d.decision.useOnnx = false` and `d.decision.reason = why`. Let `decisionLogLine` report `none`/`libfacedetection` from `kind`, not from the decision.

### WR-10: The reframe sendcmd temp directory has a predictable name and is not created exclusively

**File:** `src/cmds/reframe.nim:400-405`, `431-440`
**Issue:** The directory name is `getTempDir()/honeyclip_reframe_<pid>_<ms>`, and `createDir` succeeds silently when the directory already exists. On a shared `/tmp`, another local user can pre-create that path, or plant a `crop.cmd` symlink. `writeFile` then follows the link, and ffmpeg reads attacker-supplied commands. Separately, if `createDir`/`writeFile` raises, the directory is never removed, because the `try/finally` starts later.
**Fix:** Use `std/tempfiles.createTempDir("honeyclip_reframe_", "")` (random name, created exclusively with 0700). Put the write inside the same `try/finally` that removes the directory.

### WR-11: `--arcface auto` downloads and loads a 261 MB model that is never used

**File:** `src/cmds/reframe.nim:227-244`, `src/tracking/tracker.nim:62` (`updateTracks` has no callers)
**Issue:** `reframe` builds a tracker with the ArcFace session (even on CUDA) and logs "ArcFace: loaded on CUDA", but `tracker` is never used afterwards. The user pays for the download and the GPU memory with no effect on the output. In addition:
- `ensureModel(ArcFaceSpec, allowDownload=false)` at line 229 and `resolveArcfaceModel` at line 231 each SHA-256 the 261 MB file on every run;
- an ArcFace session failure under an explicit `--gpu cuda` is only a warning.
**Fix:** Either wire `updateTracks` into the reframe loop, or don't offer `--arcface` until it is used. Resolve the model once and reuse the `EnsureResult`.

### WR-12: The filter graph is never drained at EOF, and only one sink frame is pulled per input frame

**File:** `src/analyze/faces.nim` (`decodeWorker`, `av_buffersink_get_frame` once per decoded frame; flush block)
**Issue:** The code was carried over into the new thread unchanged.
- **Tail frames lost.** No EOF is ever sent to the buffer source (`av_buffersrc_add_frame(src, nil)`), and the sink is not drained in a loop. Frames held by `fps` (the last sample interval) are dropped.
- **Lag on VFR gaps.** When `fps` emits duplicates across a gap, the extra frames queue up and come out later with lagging timestamps.
**Fix:** After every `av_buffersrc_write_frame`, loop `while av_buffersink_get_frame(sink, f) >= 0`. After the decoder flush, call `av_buffersrc_add_frame(src, nil)` and drain the sink until it returns `AVERROR_EOF`.

## Info

### IN-01: The detector is opened before the cache lookup

**File:** `src/analyze/faces.nim:607-621`
On a cache hit this still loads ORT, probes CUDA, runs `nvidia-smi` (see CR-01) and may download YuNet. `--gpu cuda` also fails on a machine that has valid cached results. Consider computing the detector ID first (cheap), and opening the session only on a cache miss.

### IN-02: `run`/`createTensor` index `[0]` without a length check

**File:** `src/ml/onnx.nim:387`, `413-418`
Empty `inputs`, `outputNames` or `shape` index past the end. Under `-d:danger` (the `nimble make` flags) there is no bounds check, so this is undefined behavior. Raise `ValueError` on empty arrays.

### IN-03: `=destroy` hooks take `var T`

**File:** `src/ml/onnx.nim:56-58`, `227-240`
This signature is deprecated in Nim 2.2. Use `proc `=destroy`(x: OrtSession)`.

### IN-04: The cache key still includes `maxQueueFrames`

**File:** `src/analyze/faces.nim` (`toCacheArgs`)
The queue bound no longer affects the output. Keeping it in the key invalidates caches for no reason when the bound changes.

### IN-05: The session-failure reason is hardcoded as "CUDA"

**File:** `src/ml/detector.nim:132`
It says "CUDA session failed" even when the backend was CoreML. Use `$backendUsed`.

### IN-06: `loadLib` uses `LoadLibraryA`

**File:** `src/ml/onnx.nim:155`
An install path with characters outside the ANSI code page cannot load ORT. Consider `LoadLibraryExW` with `LOAD_WITH_ALTERED_SEARCH_PATH`, which also makes `HONEYCLIP_ORT_DIR` dependencies resolve from that directory.

### IN-07: `prepareCudaSearchPath` changes PATH for the whole process

**File:** `src/ml/onnx.nim:270-271`
Child processes (ffmpeg in reframe, whisper) inherit the CUDA directories at the front of PATH. This is harmless today; note it in the docs.

### IN-08: The developer tools are built only when missing

**File:** `tests/ml/compare_backends.sh:21-26`
`faces_harness` and `compare_faces` are rebuilt only if absent. After source edits, the parity run uses a stale binary and can pass falsely. Rebuild them unconditionally, or compare mtimes.

### IN-09: `copyOrtDlls` trusts unchecked `stat` output

**File:** `honeyclip.nimble` (`copyOrtDlls`)
The stamp comes from `stat` output whose exit code is not checked, and the path is unquoted. If `stat` is missing or the path has spaces, the stamp is the same error text on every run, so DLLs are never re-copied after a re-fetch. Check the exit code, and copy unconditionally when it fails.

---

_Reviewed: 2026-12-14_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
