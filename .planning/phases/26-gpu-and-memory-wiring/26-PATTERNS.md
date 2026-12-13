# Phase 26: GPU and Memory Wiring - Pattern Map

**Mapped:** 2026-12-12
**Files analyzed:** 22 new/modified
**Analogs found:** 19 / 22 (3 have no in-repo analog, see end)

## File Classification

| New/Modified File | Role | Data Flow | Closest Analog | Match Quality |
|-------------------|------|-----------|----------------|---------------|
| `src/ml/onnx.nim` (REWRITE) | FFI service | request-response | itself (`src/ml/onnx.nim:65-306`) + `std/dynlib` | rewrite-in-place |
| `src/ml/backend.nim` (NEW) | utility (pure decision) | transform | `src/ml/gpu_runtime.nim` (enum + detect) | role-match |
| `src/ml/gpu_runtime.nim` (MOD) | utility | transform | itself | keep; leave Windows `detectGpu` alone |
| `src/ml/modelcache.nim` (NEW) | service | file-I/O + download | `src/voice/catalog.nim:95-145` + `src/config.nim:123-139` | exact |
| `src/ml/yunet.nim` (NEW) | service | transform | `src/ml/facedetect.nim` (`FaceRect`, `detect`) + `src/tracking/embeddings.nim` (ORT run) | role-match |
| `src/ml/detector.nim` (NEW) | facade | request-response | `src/ml/facedetect.nim:72-117` | role-match |
| `src/ml/framequeue.nim` (NEW) | utility (thread-safe queue + pool) | streaming / pub-sub | `src/ml/buffer_pool.nim` (API shape) + `src/batch/progress.nim` (Lock) | partial |
| `src/ml/facedetect.nim` (MOD) | service/FFI | request-response | itself | keep + gate stub |
| `src/analyze/faces.nim` (MOD) | service | streaming | itself (`facesPipeline` 330-475, `faces` 550-673) | rewrite-in-place |
| `src/ffmpeg.nim` (MOD, add `av_buffersink_get_time_base`) | binding | n/a | `src/ffmpeg.nim:764-768` | exact |
| `src/tracking/embeddings.nim` (MOD) | service | request-response | itself (`initEmbedder`, lines 24-47) | exact |
| `src/cmds/reframe.nim` (MOD: `--gpu`, `--arcface auto`) | controller (CLI) | request-response | itself (lines 45-218) | exact |
| `src/cmds/engagement.nim` (MOD: `--gpu`) | controller (CLI) | request-response | `src/cmds/engagement.nim:175-230` | exact |
| `src/analyze/engagement.nim` (MOD: pass params to `faces`) | service | request-response | itself (`:283`, `:303`) | exact |
| `src/util/peakmem.nim` (NEW) | utility | file-I/O / syscall | `tests/performance_validation.nim:140-165` | role-match |
| `honeyclip.nimble` (`fetchort`, `copyOrtDlls`, flags) | config / build task | batch | `copyOpenSslDlls` (61-96), `getFileHash`/`checkHash` (548-576), `makeml` fetch loop (1537-1580) | exact |
| `nim.cfg` | config | n/a | itself (36-92 ML block) | exact |
| `.gitignore` | config | n/a | itself (38-78) | exact |
| `tests/ml/t_backend.nim`, `t_modelcache.nim`, `t_framequeue.nim`, `t_yunet_decode.nim`, `t_yunet_cpu.nim`, `t_cuda_parity.nim` | test | n/a | `tests/voice/t_catalog.nim`-style, `tests/batch/t_checkpoint.nim` | exact |
| `tests/fixtures/yunet/*.onnx` + frame fixture | fixture | n/a | `.gitignore:75-78` whitelist style | partial |
| 4K clip script, `compare_backends.sh`, `peakmem_4k.sh`, Docker scratch Dockerfile | script | batch | none in repo | no analog |
| nimble `test` task loop (add `tests/ml`) | config | batch | `honeyclip.nimble:138-165` | exact |

---

## Pattern Assignments

### `src/ml/onnx.nim` (FFI service, request-response) - REWRITE

**Analog:** itself. Keep the public surface (`OrtError`, `OrtEnv`, `OrtSession`, `OrtValue`, `initOrtEnv`, `loadModel`, `loadModelWithProviders`, `createTensor`, `run`, `getTensorData`, `=destroy` hooks) so `embeddings.nim` keeps compiling.

**Type/struct pattern to keep** (`src/ml/onnx.nim:6-27, 69-96`): handle-wrapper objects with `=destroy`, and an `OrtApi` importc object whose fields are `{.cdecl.}` procs. Switch `header:` from `"onnxruntime_c_wrapper.h"` to `"onnxruntime_c_api.h"` (research: nim.cfg already has `-I./build/include/onnxruntime`).

```nim
# src/ml/onnx.nim:70-77 (existing - extend with CUDA members, make CreateSession path `pointer`)
OrtStatus {.importc, header: "onnxruntime_c_wrapper.h".} = object
OrtApiBase {.importc, header: "onnxruntime_c_wrapper.h".} = object
  GetApi*: proc(version: uint32): ptr OrtApi {.cdecl.}
OrtApi {.importc, header: "onnxruntime_c_wrapper.h".} = object
  CreateEnv*: proc(logLevel: cint, logid: cstring, env: ptr pointer): ptr OrtStatus {.cdecl.}
  CreateSession*: proc(env: pointer, modelPath: cstring, options: pointer,
                       session: ptr pointer): ptr OrtStatus {.cdecl.}   # make modelPath `pointer` (wchar_t on Windows)
```

**Status/error pattern to keep** (lines 120-126):
```nim
proc checkOrt(status: ptr OrtStatus) =
  if status != nil:
    let api = getApi()
    let msg = $api.GetErrorMessage(status)
    api.ReleaseStatus(status)
    raise newException(OrtError, "ONNX Runtime error: " & msg)
```
Add a sibling `takeMsg(api, st): string` that returns the message instead of raising (needed by `appendCuda` in RESEARCH Pattern 2).

**What to change (do not copy):**
- Lines 29-63 `when defined(windows) or not defined(enable_ml)` stub block: replace condition with `not defined(enable_ort)`; Windows now uses the real path.
- Lines 99-108 standalone `OrtSessionOptionsAppendExecutionProvider_CUDA_V2` importc: invalid, delete; use OrtApi table members `CreateCUDAProviderOptions/UpdateCUDAProviderOptions/SessionOptionsAppendExecutionProvider_CUDA_V2/ReleaseCUDAProviderOptions`.
- Line 117 `GetApi(14)` -> `GetApi(30)`; obtain `OrtGetApiBase` via `loadLib`/`symAddr` (RESEARCH Pattern 1) with an absolute path.
- Lines 151-206 `loadModelWithProviders(env, path, backend: string)`: keep signature shape; fallback currently `echo`s and swallows. Change so explicit CUDA failure propagates the reason string to `backend.nim` instead of silently falling back (D-04).
- Line 147/204 `modelPath.cstring`: on Windows convert with `std/widestrs.newWideCString`.

**Existing run pattern to keep** (lines 253-297) - it already has input/output name arrays; YuNet needs 12 outputs, so `outputNames` of length 12 works unchanged.

---

### `src/ml/backend.nim` (NEW, pure utility, transform)

**Analog:** `src/ml/gpu_runtime.nim` (enum and runtime record, reuse `GpuBackend`).

**Enum / record style to copy** (`gpu_runtime.nim:6-17`):
```nim
type
  GpuBackend* = enum
    CPU = "cpu"
    CUDA = "cuda"
    CoreML = "coreml"
  GpuRuntime* = object
    backend*: GpuBackend
    available*: bool
    deviceName*: string
```
Import `GpuBackend` from `gpu_runtime` rather than redefining. Add `GpuChoice` (`gcAuto..gcCpu`), `Probes`, `BackendDecision`, `BackendUnavailable* = object of CatchableError`, `resolveBackend` per RESEARCH Pattern 3. Log line format to reuse (`gpu_runtime.nim:87-89`): `[gpu] Using backend: <backend> (<deviceName>)` - the RESEARCH proposes `[gpu] backend: cuda (...)`; pick one string and put it in a single `logDecision` proc so tests assert on it.

**Exit-non-zero pattern for explicit unavailable backend:** `error "..."` from `src/log.nim:178-189` (`quit(1)`), called from the CLI layer only, never from `backend.nim` (keeps it testable; raise `BackendUnavailable` there).

**Do not touch** `detectGpu()`'s Windows branch (`gpu_runtime.nim:19-31`): `src/render/proxy.nim:238` and unit test `tests/unit.nim:1024` rely on it.

---

### `src/ml/modelcache.nim` (NEW, service, file-I/O + download)

**Analog:** `src/voice/catalog.nim` (exact: download to `.part`, verify, move; injectable `DownloadFn`; allowed-URL check) and `src/config.nim` `resolveVoicesDir` (cache dir).

**Imports / types** (`catalog.nim:5-20`):
```nim
import std/[json, os, strutils, strformat, algorithm, httpclient]
import checksums/md5          # use checksums/sha2 here instead (already in nimble requires)
import ../http_client
type DownloadFn* = proc(url, dest: string): bool
```
Reuse `DownloadFn` by importing `../voice/catalog` only if cheap; otherwise redeclare (same signature) to avoid pulling voice code into ML tests.

**Base-URL guard** (`catalog.nim:24-31`, `http_client.nim:58-71`): copy `voicesBaseUrl` shape for `HONEYCLIP_MODELS_URL`, calling `isAllowedBaseUrl` (https, or loopback http for tests).

**Download** (`catalog.nim:95-106`) - reuse `realDownload` and `lastDownloadError` directly (import from catalog or move to shared module):
```nim
var lastDownloadError* = ""
proc realDownload*(url, dest: string): bool =
  lastDownloadError = ""
  let c = newHttpClient(timeout = 600_000)
  try:
    c.downloadFile(url, dest); return true
  except CatchableError as e:
    lastDownloadError = e.msg; return false
  finally: c.close()
```

**Verify + install** (`catalog.nim:128-138`) - copy this sequence but with SHA-256 (streaming, because ArcFace is 261 MB; `md5File` there uses `readFile` which would load it all):
```nim
let part = dest & ".part"
if fileExists(part): removeFile(part)
if not download(url, part):
  if fileExists(part): removeFile(part)
  let why = if lastDownloadError != "": ": " & lastDownloadError else: ""
  return (false, "download failed for " & base & why)
if not fileExists(part) or md5File(part) != f.md5.toLowerAscii:      # -> sha256File(part) != spec.sha256
  if fileExists(part): removeFile(part)
  return (false, "checksum mismatch for " & base & "; the download was discarded")
moveFile(part, dest)
```
Return shape `tuple[ok: bool, err: string]` matches `downloadVoice`; D-05 also wants the already-present, hash-valid file to skip the network (and a corrupt cached file deleted).

**Cache dir** (`config.nim:123-139`): copy `resolveVoicesDir` verbatim, swapping env `HONEYCLIP_VOICES_DIR` -> `HONEYCLIP_MODELS_DIR` and `/ "voices"` -> `/ "models"`:
```nim
when defined(windows):
  let base = getEnv("LOCALAPPDATA")
  result = (if base != "": base else: getHomeDir() / "AppData" / "Local") / "honeyclip" / "voices"
else:
  let xdg = getEnv("XDG_DATA_HOME")
  let base = if xdg != "": xdg else: getHomeDir() / ".local" / "share"
  result = base / "honeyclip" / "voices"
```
Safety: fixed filenames from the spec table (like `isSafeVoiceName` guard in `catalog.nim:116-122`); never derive file names from remote input.

**Pin table:** use the `ModelSpec` consts in RESEARCH "Model spec table" (YuNet URL/sha `ebafce4e...`, ArcFace `f3a6bc28...`).

**Test analog:** `tests/voice/t_catalog.nim` (url override matrix incl. localhost lookalikes).

---

### `src/ml/yunet.nim` (NEW, service, transform)

**Analog:** `src/ml/facedetect.nim` for the output type and entry-point shape; `src/tracking/embeddings.nim:105-140` for the ORT call sequence.

**Output type to reuse** (`facedetect.nim:7-12`) - YuNet must produce this exact type (reframe/crop/tracking import it):
```nim
FaceRect* = object
  x*, y*: int
  width*, height*: int
  confidence*: float
  angle*: int
```
**Entry point signature to mirror** (`facedetect.nim:72`): `proc detect*(image: ptr uint8, width, height, step: int): seq[FaceRect]` (BGR, stride in bytes). The frame already is `bgr24` from the filter graph, so no channel swap.

**ORT call sequence** (`embeddings.nim:122-140`): `createTensor(cast[ptr float32](unsafeAddr data[0]), [1'i64,3,H,W])` -> `session.run([t], ["input"], outNames)` -> `getTensorData[float32](out)`. Note `createTensor` keeps a pointer into caller memory, so the input seq must outlive `run`.

**Decode/NMS:** copy the RESEARCH "YuNet decode" excerpt (pure proc, no ORT, unit-testable with synthetic tensors). Greedy NMS can reuse `iou` semantics from `src/analyze/faces.nim:80`, but that works on `FaceDetection`; write a tiny float version here to avoid importing `faces.nim` (which pulls FFmpeg) into ORT-only tests.

---

### `src/ml/detector.nim` (NEW, facade)

**Analog:** `facedetect.nim:72-117` (two `detect` overloads) plus `faces.nim:158-190` `detectFaces` (the only current consumer).

Consumer to preserve (`faces.nim:158-190`): it takes `imageData: ptr uint8, width, height, stride` and calls `facedetect.detect(...)` at line 174. Replace that single call with `detector.detect(det, ...)`. Facade variants: onnx (YuNet session), libfacedetection (existing `facedetect.detect`), none (returns `@[]` plus one-time notice, D-12/D-22). Notices go through `info`/`warning` from `src/log.nim` (main thread only).

---

### `src/ml/facedetect.nim` (MOD)

**Pattern to keep:** `FaceRect` type and `parseResults` (lines 34-70). Change only the stub guard at line 17:
```nim
when defined(windows) or not defined(enable_ml):
```
to `when not defined(enable_ml):` once libfacedetection builds on MinGW (RESEARCH says it links; if it cannot, keep `defined(windows)` and document per D-12). Note the existing mangled import `_Z14facedetect_cnnPhS_iii` (line 29): confirm the mangled name is the same under MinGW's Itanium ABI before enabling.

---

### `src/ml/framequeue.nim` (NEW, utility, streaming / pub-sub)

**Analog (API shape):** `src/ml/buffer_pool.nim` - keep names `acquire/release/available`, `maxBuffers`, `frameSize`.
```nim
proc newBufferPool*(width, height, channels: int, maxBuffers: int = 16): BufferPool
proc acquire*(pool: var BufferPool): ptr FrameBuffer      # returns nil when exhausted
proc release*(pool: var BufferPool, buffer: ptr FrameBuffer)
```
**Why not reuse as is:** it uses thread-local `alloc` (lines 59, 163), has no locking, `acquire` returns nil instead of blocking, and `release`/`resize` call `error` (which `quit(1)`s, `log.nim:178`). `framequeue.nim` must use `allocShared0` and never call `log` procs inside thread code. Either extend `buffer_pool.nim` (its unit tests exist; do not break them) or leave it and build `FrameQueue` separately (RESEARCH Pattern 4).

**Lock pattern analog** (`src/batch/progress.nim:7-15`): `import std/[locks, ...]`, object with `lock*: Lock`, passed as `ptr` to workers. Use `initLock/deinitLock` as in `progress.nim:54,76`, plus two `Cond` (`initCond`, `wait`, `signal`).

Copy the `FrameQueue` skeleton and proc list from RESEARCH Pattern 4 / Pattern 5 (acquireBlocking, push, popBlocking, release, closeProducer, cancel, fail with fixed `array[256,char]` message, metrics `maxDepthSeen`/`totalAcquired`).

---

### `src/analyze/faces.nim` (MOD, service, streaming)

**Analog:** itself. Anchors:

- Imports (`faces.nim:6-14`): add `../ml/detector`, `../ml/framequeue`, `../util/peakmem`; keep `../ml/facedetect` for `FaceRect`. `buffer_pool` import becomes unused or replaced.
- `facesPipeline` iterator (330-475) -> becomes the decode-thread body. Its structure to preserve: packet/frame alloc + `defer` frees (348-361), dynamic filter chain (372-395), `createFilterGraph` (397-399), read/decode/send loop (405-448), flush (450-475). It is an iterator that `yield`s `(filteredFrame, sceneScore, timestamp)`; the thread cannot yield, so convert to a proc that, instead of `yield`, does acquire -> copy rows (honour `linesize[0]` vs `width*3`) -> push. Graph/decoder are built on the main thread (so sink width/height size the pool), then used only by the thread.
- Timestamp bug to fix at **two sites** (lines 431-432 and 460-461):
```nim
let timestamp = (filteredFrame.pts * processor.formatCtx.streams[
    processor.videoIndex].time_base).float64
```
Use `av_buffersink_get_time_base(bufferSink)` instead (binding added in `ffmpeg.nim`). Without it the apt-FFmpeg (has `fps`) run samples 1 frame from a 24 s clip.
- Params (`FaceAnalysisParams`, 479-491; `toCacheArgs`, 493-499): add detector identity (e.g. `yunet-2026may`, score/NMS thresholds) to the cache key, NOT the backend (RESEARCH Pitfall 9). `maxQueueFrames` is already in the key.
- Memory log (616-622): current estimate assumes 16:9 (`targetWidth = targetHeight*16/9`) and prints `{peakMB:.0f}` (bad format, Pitfall 10). Replace with the pool's real `n * w*h*3` using the sink's actual width/height; format with `formatFloat(x, ffDecimal, 1)` as in `faces.nim:392`.
- Sketch to delete (624-637): the commented buffer-pool block.
- Consumer loop (641-668) stays on the main thread; keep its body:
```nim
bar.start(inaccurateDur, "Detecting faces")
for (frame, sceneScore, timestamp) in processor.facesPipeline(sampler, params.targetHeight):
  let frameIndex = round(timestamp * tb.float64).int64
  let rawFaces = detectFaces(frame.data[0], frame.width.int, frame.height.int,
                             frame.linesize[0].int, frameIndex, params.minConfidence)
  let filteredFaces = filterBySize(rawFaces, frame.height.int, params.minFaceRatio)
  consensus.addFrame(filteredFaces)
  let stableFaces = consensus.getStableFaces()
  result.add(FrameFaces(frameIndex: frameIndex, timestamp: timestamp, faces: stableFaces))
  bar.tick(frameIndex.float)
bar.`end`()
```
  Replace the `for ... in facesPipeline` header with `popBlocking`, pass slot `data/stride` instead of `frame.data[0]/linesize[0]`, and `release` after detect. Wrap in `try/finally: cancel(q); joinThread(t)` before freeing the queue; after join, if `q.failed` call `error(msg)` on the main thread (Pattern 5). The decode thread must not call `error`/`info`/`conwrite`.
- Error style to keep on main thread: `error fmt"faces: video stream '{params.stream}' does not exist."` (line 593).
- **Pre-existing gap:** `reframe.nim:194-204` builds `FaceAnalysisParams(...)` without `maxQueueFrames`, so it is 0 there (struct default), and `engagement.nim:303` uses `faces()`'s default (30). The bound must clamp `max(1, ...)` and the reframe call site must set `maxQueueFrames: 30` (planner: treat as part of D-14).

---

### `src/ffmpeg.nim` (MOD)

**Analog:** adjacent bindings (`ffmpeg.nim:764-768`). Add:
```nim
proc av_buffersink_get_time_base*(ctx: ptr AVFilterContext): AVRational {.importc,
    header: "<libavfilter/buffersink.h>".}
```
(Existing style: `{.importc, header: "<libavfilter/buffersink.h>".}`, exported with `*`.)

---

### `src/tracking/embeddings.nim` (MOD)

**Analog:** itself (`initEmbedder`, lines 24-47).
```nim
result.env = initOrtEnv("honeyclip-embedder", logLevel = 3)
result.session = loadModel(result.env, modelPath)       # -> loadModelWithProviders(env, modelPath, <decision backend>)
```
Keep the `try/except OrtError -> raise EmbeddingError` wrapper (lines 42-47). Add a backend parameter to `initEmbedder` (default CPU so existing callers/tests are unchanged) and thread it from `newTracker` (`src/tracking/tracker.nim:28`, signature `newTracker(modelPath, maxAge, minHits)`). Fix the error text at 35-38 (currently points to the rejected `garavv/arcface-onnx` repo). **Also flag for the planner:** `preprocessFace` (lines 99-102) normalizes `(x-127.5)/128` while the pinned zoo model normalizes internally (RESEARCH Pitfall 7, MEDIUM confidence); and `FaceTracker.updateTracks` has no caller (embeddings are dead code in `reframe` today).

---

### `src/cmds/reframe.nim` and `src/cmds/engagement.nim` (CLI, request-response)

**Analog:** the same two files; copy the existing option mechanism exactly.

Option declaration + help (`reframe.nim:63-80`):
```
  --arcface PATH          ArcFace ONNX model for re-identification
```
Flag/valued-option dispatch (`reframe.nim:98-105`): valued options set `expecting = "<name>"`, boolean flags set a var directly:
```nim
of "--arcface":
  expecting = "arcface"
of "--no-faces":
  noFaces = true
```
Value consumption (`reframe.nim:126-141`), including enum validation with `error &"Unknown ...: {key}. Use a or b"` (copy this for `--gpu`):
```nim
of "strategy":
  if key notin ["active-speaker", "largest-face"]:
    error &"Unknown strategy: {key}. Use active-speaker or largest-face"
  strategy = key
  expecting = ""
```
Unknown `--xxx` falls into `error &"Unknown option: {key}"` (line 107-108), so an unregistered `--gpu` is a hard error today. Missing value check: `error &"Missing value for {expecting}"` (145).

`--arcface auto`: today `reframe.nim:210` is `if arcfacePath != "" and fileExists(arcfacePath)`. Add the `auto` sentinel before this check (resolve through `modelcache.ensureModel(ArcFaceR100)`), per D-20; never download without it.

Engage specifics: `engagement.nim:175-215` uses the same `expecting` pattern but with a single trailing `expecting = ""` after the inner `case` (line 213), and has a positional-argument quirk (`inputPath`, then `model`). Face params are not passed from engage: `analyze/engagement.nim:283` signature `analyzeEngagement(bar, container, path, transcript, tb, params, hookPatterns, useFaceDetection)` and line 303 `faceFrames = faces(bar, container, path, tb)`. The `--gpu` choice must be threaded through `analyzeEngagement` into `faces` (add a defaulted param, so other callers/tests do not break). Call site: `cmds/engagement.nim:303-305`.

Where to resolve the backend: once, in the cmd layer (before `faces`), call `resolveBackend`, log, and `error` on `BackendUnavailable` (non-zero exit, D-04). Pass the result down in `FaceAnalysisParams`/a new field not included in the cache key.

---

### `src/util/peakmem.nim` (NEW, utility)

**Analog:** `tests/performance_validation.nim:140-165` (psapi struct declaration):
```nim
proc GetCurrentProcess(): HANDLE {.importc, stdcall, header: "<windows.h>".}
proc GetProcessMemoryInfo(Process: HANDLE, ppsmemCounters: ptr PROCESS_MEMORY_COUNTERS,
                          cb: DWORD): BOOL {.importc, stdcall, header: "<psapi.h>".}
...
pmc.cb = sizeof(PROCESS_MEMORY_COUNTERS).DWORD
if GetProcessMemoryInfo(GetCurrentProcess(), addr pmc, pmc.cb) != 0:
  return float(pmc.WorkingSetSize) / (1024.0 * 1024.0)
```
Change to read `PeakWorkingSetSize` (the analog reads the current `WorkingSetSize`; note the struct begins `cb, PageFaultCount, PeakWorkingSetSize, WorkingSetSize...`; view lines 135-150 of the analog for the exact field order before copying). Linux: parse `VmHWM:` from `/proc/self/status`; macOS: `getrusage` (`ru_maxrss` is bytes there, KB on Linux). Wrap per-OS in `when defined(windows)/elif defined(linux)/else`, matching the `when defined(windows)` style used across `honeyclip.nimble` and `gpu_runtime.nim`. Note: Windows needs `-lpsapi` only if using `GetProcessMemoryInfo`; RESEARCH says `K32GetProcessMemoryInfo` in kernel32 avoids it.

---

### `honeyclip.nimble` (build tasks)

**flags block** (`honeyclip.nimble:29-47`) - add a parallel flag:
```nim
if fileExists("build/lib/libfacedetection.a"):
  flags &= "-d:enable_ml "
```
New: `if fileExists("build/ort/<marker>"): flags &= "-d:enable_ort "` (split ORT from libfacedetection per RESEARCH). Keep the `when defined(windows)` `-d:sslVersion=3-x64` line (31-35) untouched.

**`copyOrtDlls()`** - copy the structure of `copyOpenSslDlls` (61-96):
```nim
proc copyOpenSslDlls() =
  when defined(windows):
    const names = ["libssl-3-x64.dll", "libcrypto-3-x64.dll"]
    var dirs: seq[string] = @[]
    let override = getEnv("HONEYCLIP_OPENSSL_DIR")
    if override.len > 0: dirs.add override
    ...
    for d in dirs:
      if fileExists(d / names[0]) and fileExists(d / names[1]):
        for n in names:
          if fileExists(n) and readFile(n) == readFile(d / n):   # <- DO NOT copy this: 352 MB DLL
            continue
          cpFile(d / n, n)
        echo &"Copied OpenSSL 3 DLLs from {d} next to honeyclip.exe"
        return
    echo "WARNING: ..."
```
Differences: names `onnxruntime.dll`, `onnxruntime_providers_shared.dll`, `onnxruntime_providers_cuda.dll` (copy all three together); search `HONEYCLIP_ORT_DIR` then `build/lib/ort`; skip-if-identical by **size + modification time** (or a version stamp), not `readFile` equality (Pitfall 4). Also warn-not-fail when absent (exe must still start; ORT is dynamically loaded).

Call site to extend (`make` task, 200-212):
```nim
exec &"nim c -d:danger --panics:on {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --out:honeyclip src/main.nim"
copyOpenSslDlls()
copyCaBundle()
```
Add `copyOrtDlls()` after `copyCaBundle()`. Note that Windows has no `-flto` here (line 201 comment).

**`fetchort` task** - copy the download + verify idiom from `makeml` (1537-1580):
```nim
exec &"curl -O -L {package.sourceUrl}"
checkHash(package, absolutePath(package.location))
```
with `getFileHash`/`checkHash` (548-576: `sha256sum` -> `shasum -a 256` -> `certutil`). `checkHash` takes a `Package` (sha256 field); either build a `Package` for each ORT asset (see `setupMLPackages`, near `honeyclip.nimble:441-447`, for the record shape) or add a thin `checkSha256(file, expected)`. Extraction: `unzip` (Git Bash) or `tar.exe` bsdtar for zip; GNU tar cannot read zips. Pin table: RESEARCH "Pinned artifact table". Headers go to `build/include/onnxruntime`, libs to `build/lib/ort` (matches `nim.cfg` `-I./build/include/onnxruntime`).

**`test` task** (138-165) - add `tests/ml` loop identical to the `tests/batch` loop (149-152 Windows, 162-165 other):
```nim
if dirExists("tests/batch"):
  for f in listFiles("tests/batch"):
    if f.extractFilename.startsWith("t_") and f.endsWith(".nim"):
      exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r {f}"
```
Windows `makeml`/`makemlwin` (1537, 1696): drop the onnxruntime source-build package from `setupMLPackages` (keep libfacedetection). Do not redirect nim output to /dev/null when running these.

---

### `nim.cfg`

**Analog:** itself. The block at lines 36-92 is wrapped `@if not windows: @if enable_ml:` and links ~50 static ONNX/abseil libs (`--passL:"-lonnxruntime_session"` ... `-labsl_...`). With dynamic loading (`loadLib`) none of the onnxruntime/abseil/protobuf link flags are needed; keep only `--passL:"-lfacedetection"` and move it so it is no longer `not windows` (if MinGW libfacedetection builds), plus `-lstdc++` (the existing `@if enable_hevc or enable_whisper:` block at 111-118 adds it; libfacedetection needs it too). Include path line 5 `--passC:"-I./build/include/onnxruntime"` stays.

---

### `.gitignore`

**Analog:** itself (lines 38-78). `*.onnx` is ignored (line ~32) and `tests/*` is ignored except whitelisted dirs. The new directories need the same whitelist trio used for `batch`:
```
!tests/batch/
!tests/batch/*.nim
tests/batch/*.exe
```
=> add `!tests/ml/`, `!tests/ml/*.nim`, `tests/ml/*.exe`, plus an exception for the YuNet fixture (e.g. `!tests/fixtures/yunet/` and `!tests/fixtures/yunet/*.onnx` AFTER `*.onnx`; later negation lines win). Existing fixture whitelist style: `!tests/fixtures/voices_small.json` (line 76).

---

### Tests - `tests/ml/t_*.nim`

**Analog:** `tests/batch/t_checkpoint.nim:1-30` and `tests/voice/t_catalog.nim:1-60`.

Header/suite style:
```nim
import std/[unittest, os, strutils]
import ../../src/voice/catalog      # relative import used in tests/voice; tests/batch use --path:src and `import batch/runner`
suite "checkpoint resume":
  test "failed files are pending":
    check pendingFiles(base(), all) == @["c", "d", "e"]
  test "malformed raises":
    expect ValueError: discard parseVoicesJson("{not json")
```
Env-var override tests: use `putEnv`/`delEnv` in `teardown` (`t_catalog.nim`: `teardown: delEnv("HONEYCLIP_VOICES_URL")`); copy for `HONEYCLIP_MODELS_URL` and `HONEYCLIP_MODELS_DIR`.
Fixture reads are relative to repo root: `readFile("tests/fixtures/voices_small.json")` (run from repo root).
Build/run on Windows: `nim c {flags} --gcc.exe:"<choosenim mingw gcc>" --gcc.linkerexe:"<same>" --path:src -r tests/ml/<file>.nim` (the `findWindowsGcc()` path; plain `gcc` shim lacks cc1.exe). Keep ML tests free of FFmpeg imports (no `import ../../src/analyze/faces` in `t_backend`/`t_framequeue`/`t_yunet_decode`/`t_modelcache`), so they link without FFmpeg libs. Tests must not hit the network (D-06): inject `DownloadFn` as `catalog.nim` does; GPU test is opt-in via `HONEYCLIP_TEST_CUDA=1` and skips with a message otherwise.

---

## Shared Patterns

### Error and logging (main thread only)
**Source:** `src/log.nim:153-189`
```nim
proc info*(msg: string)          # stderr "Info: ..."; honors `quiet`
proc warning*(msg: string)       # "Warning! ..."
proc error*(msg: string) {.noreturn.} =
  if errorRaises: raise newException(HoneyclipError, msg)
  closeTempDir(); conwrite(""); ...; quit(1)
```
**Apply to:** cmds, `faces()` consumer, `detector.nim` notices. **Never** call from the decode thread, or from `backend.nim`/`modelcache.nim` (return/raise instead so tests can assert; the CLI layer turns it into `error`). Note `src/ml/buffer_pool.nim` imports `../log` and calls `error`; do not reuse that in thread code.

### HTTPS-or-loopback URL guard + `.part` then verify then rename
**Source:** `src/http_client.nim:58-71`, `src/voice/catalog.nim:24-31, 95-145`
**Apply to:** `modelcache.nim`, tests with a localhost base URL.

### Platform branching
**Source:** `gpu_runtime.nim:19,33`, `config.nim:131-139`, `honeyclip.nimble:31,52,66`: `when defined(windows) ... else ...` with `getEnv("LOCALAPPDATA")` / `XDG_DATA_HOME`.
**Apply to:** `onnx.nim` (library name), `modelcache.nim` (cache dir), `peakmem.nim`, `copyOrtDlls`.

### Env var naming
`HONEYCLIP_<THING>` (existing: `HONEYCLIP_VOICES_DIR`, `HONEYCLIP_VOICES_URL`, `HONEYCLIP_PIPER`, `HONEYCLIP_OPENSSL_DIR`, `HONEYCLIP_CA_BUNDLE`, `HONEYCLIP_ELEVENLABS_URL`). New: `HONEYCLIP_MODELS_DIR`, `HONEYCLIP_MODELS_URL`, `HONEYCLIP_FACE_MODEL`, `HONEYCLIP_ARCFACE_MODEL`, `HONEYCLIP_ORT_DIR`, `HONEYCLIP_CUDA_DIR`.

### CLI option parsing
**Source:** `src/cmds/reframe.nim:59-145`, `src/cmds/engagement.nim:175-215` (`handleKey`, `expecting`, `error &"Unknown option: {key}"`). **Apply to:** `--gpu`, `--arcface auto`.

### Lock-based sharing across threads
**Source:** `src/batch/progress.nim:7-15, 54, 76` (`Lock`, `initLock`, `deinitLock`, shared `ptr`).
**Apply to:** `framequeue.nim`.

---

## No Analog Found

| File | Role | Data Flow | Reason |
|------|------|-----------|--------|
| `src/ml/framequeue.nim` (thread + Cond parts) | queue | streaming | Repo has Locks (`batch/progress.nim`) and malebolgia pools but no `Cond`, `Thread`, `createThread`, or bounded blocking queue; follow RESEARCH Patterns 4-5 |
| 4K clip / `compare_backends.sh` / `peakmem_4k.sh` | script | batch | No bash test harnesses for media in repo besides Python `tests/test.py`; use RESEARCH recipe (output into gitignored `build/test-media/`) |
| Docker scratch Dockerfile (Linux ML proof) | script | batch | No Dockerfile in repo; spec in RESEARCH (ubuntu:26.04, apt FFmpeg 8.0.1, PCRE 8.45, ORT linux tgz); use Docker CLI and a throwaway container only (D-16) |
| ORT dynamic loader (`loadLib`/`symAddr`) | FFI | n/a | No `std/dynlib` use in `src/` today; RESEARCH Pattern 1 is the template |

## Metadata

**Analog search scope:** `src/ml`, `src/analyze`, `src/tracking`, `src/cmds`, `src/voice`, `src/batch`, `src/config.nim`, `src/log.nim`, `src/http_client.nim`, `src/ffmpeg.nim`, `honeyclip.nimble`, `nim.cfg`, `.gitignore`, `tests/{voice,batch,social,fixtures}`, `tests/performance_validation.nim`
**Files read in full or by targeted range:** ~20
**Pattern extraction date:** 2026-12-12
