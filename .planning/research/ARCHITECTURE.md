# Architecture Patterns: v2.1 Hardening Integration

**Domain:** Nim CLI (honeyclip): closing v2.0 debt, no new features
**Researched:** 2026-12-15
**Overall confidence:** HIGH for call paths and file:line facts (read from source). MEDIUM for the libass/filter build cost and ArcFace runtime cost (not built or measured).

All line numbers are against master at a2c47262.

## Headline findings (they change the plan)

1. **The in-tree FFmpeg is libraries only, with 9 video filters.** `honeyclip.nimble:1176` passes `--disable-programs` (no `ffmpeg` binary) and `:1185-1186` `--disable-filters --enable-filter=...`. The generated `ffmpeg_sources/ffmpeg/libavfilter/filter_list.c` contains only `format, gblur, pad, scale, buffer, buffersink` plus a few audio filters (`aformat, aresample, anull, anullsrc, atempo, volume, loudnorm, ...`) and `whisper`. Brand steps need `overlay`, `colorchannelmixer`, `concat`, `setsar`, `fps` and the `ass` filter. None are built. `config.h` has `CONFIG_LIBASS 0` and `CONFIG_LIBFREETYPE 0`. "Use the built-in FFmpeg" is therefore a **build change plus a new in-process module**, not a call-site swap.
2. **Captions also use external ffmpeg indirectly.** The brand caption step runs `honeyclip caption burn` as a subprocess (`src/batch/brandsteps.nim:158`), which calls `burnCaptionsCaptured` (`src/render/captions.nim:483-498`) with `ffmpegBin()` as a default argument. Fixing only `brandsteps.nim:187` and `:225` leaves captions on PATH ffmpeg. `caption burn` is also user-facing (`src/cmds/caption.nim:263`).
3. **`FaceTracker.updateTracks` cannot be called from the face pipeline as written.** It takes `seq[FaceRect]` plus a `ptr AVFrame` (`src/tracking/tracker.nim:62-63`). `faces()` (`src/analyze/faces.nim:588`) detects on pooled raw BGR slots (`slotData(q, idx)`, `:710-716`), produces `FaceDetection`, and releases the slot at `:734`. No AVFrame exists, and the slot is gone after `release`. Embeddings must be computed **inside the detection loop, before `release(q, idx)`**.
4. **"Sharing" a CUDA session across `-j` workers is impossible.** Batch workers are malebolgia threads that each spawn a **subprocess** (`src/batch/runner.nim:121`, `:125`, `:179-194`). Each `honeyclip engage` process opens its own ORT env and session. The only available levers are **capping** concurrent GPU engage steps and **falling back to CPU** for the rest.
5. **The batch engage pre-step never passes `--gpu`.** `engageArgs` (`runner.nim:45-50`) emits only `--no-faces` and `--no-transcript`, so batch always runs `auto`. `BatchTemplate` has no gpu field (`src/batch/templates.nim:53-71`).

## Existing architecture relevant to v2.1

```
honeyclip batch DIR -t T.toml -j N          src/cmds/batch.nim:115 main
  parseBatchArgs (:29) -> loadTemplate (templates.nim:204) -> validateAll (validate.nim:205)
  runBatch (runner.nim:196)  --> malebolgia master, N workerLoop threads (runner.nim:179, :274-277)
      processOneFile (runner.nim:98) per file, in a worker thread:
        1. runCaptured(exe, engageArgs)   -> subprocess `honeyclip engage ... -q -o X.engage.json`   (:121)
        2. runCaptured(exe, editorArgs)   -> subprocess `honeyclip <toArgs> -o work --engage ...`    (:125)
        3. runBrandSteps(work, brand, BrandCtx{exePath, ffmpeg=ffmpegBin()})                         (:135)
             captions : subprocess `honeyclip transcript` + `honeyclip caption burn` -> ffmpegBin()  (brandsteps.nim:146,158)
             watermark: subprocess ffmpeg -filter_complex buildWatermarkGraph                        (:187)
             intro/outro: subprocess ffmpeg -filter_complex buildJoinGraph                           (:225)
        4. replaceOutput (brandsteps.nim:46) -> final name

honeyclip engage / reframe / clips / chapters / broll / analyze   (all take --gpu, parseGpuChoice backend.nim:38)
  analyzeEngagement (analyze/engagement.nim:280) -> faces() (analyze/faces.nim:588)
  reframe (cmds/reframe.nim:216) -> faces() directly

faces():
  openFaceDetector(params.gpu)  (faces.nim:616; ml/detector.nim:238)
    resolveBackend (ml/backend.nim:76) with real probes (detector.nim:73)
    -> newYuNetDetector -> loadModelWithProviders(env, model, backend)   (ml/yunet.nim:18; ml/onnx.nim:360)
  decode thread (decodeWorker faces.nim:439) -> filter graph scale/format(bgr24) -> pooled slots (framequeue.nim)
  main thread: detectFaces(det, slotData...) (faces.nim:710) -> consensus -> FrameFaces -> cache
  error surface: ORT Run failure -> checkOrt (onnx.nim:248) raises OrtError("ONNX Runtime error: ...")
     -> yunet.detect propagates -> faces.nim:719 `except CatchableError` -> recoverFromFailure (detector.nim:203)
        explicit --gpu cuda|coreml: returns false -> fatalMsg "--gpu cuda face detection failed mid-run: ..." -> error (faces.nim:723-725, :772)
        auto/cpu: YuNet(accel) -> YuNet(CPU) -> libfacedetection; notices are printed
```

Face coordinates: `faces()` returns boxes in the **scaled detection frame** (`targetHeight` 480; `scaledW/scaledH` at `faces.nim:657-658`). `reframe.nim:330-338` uses them directly against `sourceWidth/sourceHeight` with no rescale. Verify this against a 1080p/4K clip in the reframe phase. It may be a latent v1.0/v2.0 defect, and it is the same coordinate space ArcFace crops will use (consistent inside `faces()`, wrong in the reframe consumer). **Confidence: MEDIUM** (read, not run).

ArcFace pieces that already exist:
- `FaceEmbedder`, `initEmbedder(modelPath, backend)`, `resolveArcfaceModel(arg)` (`tracking/embeddings.nim:12`, `:29`, `:51`)
- `ArcFaceSpec` (`ml/modelcache.nim:30`)
- `FaceTracker`, `newTracker(modelPath, maxAge, minHits, backend)` (`tracking/tracker.nim:30`)
- Kalman, Hungarian and `computeCostMatrix` (`tracking/kalman.nim`, `assignment.nim`)
- unused `TrackedFace` (`tracking/types.nim:24`)
- `reframe --arcface` parse and notice (`cmds/reframe.nim:55`, `:105`, `:152`, `:220-225`)

Two defects in the embedder will bite once it is wired:
- `extractEmbedding` swallows every error and returns `@[]` (`embeddings.nim:181-186`). A CUDA OOM silently degrades to IoU-only tracking with no notice.
- `initEmbedder` creates its own `initOrtEnv` (`embeddings.nim:43`) instead of `sharedOrtEnv()` (`detector.nim:40`).

## Recommended integration, per work item

### WI-1: ArcFace re-identification (tracker wired into faces(), consumed by reframe)

**Data flow change** (per sampled frame, inside the `popBlocking` loop):

```
slot BGR bytes + stable FaceDetection[] (scaled coords)
   -> toFaceRects                                   (new converter)
   -> tracker.updateTracks(rects, BgrView(slot))    (new overload, see below)
        embedder.extractEmbedding on the same slot, same backend as detector
   -> tracker.lastDetTrack[i] = track id or -1      (new field)
   -> FaceDetection.trackId = id                    (new field)
release(q, idx)
FrameFaces -> facecache (CachedFace.trackId)  -> reframe
```

| File | Change | Notes |
|------|--------|-------|
| `src/tracking/tracker.nim` | **Modify** | Add `BgrView = object (data: ptr uint8, stride, width, height)`. Add `updateTracks(tracker, dets, view: BgrView)` as the real implementation (lines 94-109 take stride and size from the view). Keep the `ptr AVFrame` overload as a thin wrapper so `tests/unit.nim:3703-3990` still pass. Add `lastDetTrack: seq[int]`, filled in steps 5 and 6 (`:125-169`). Replace the swallowed errors: on `EmbeddingError` set `embedder = none`, set `embedderError`, continue IoU-only. |
| `src/tracking/embeddings.nim` | **Modify** | `extractEmbedding` raises `EmbeddingError` on `OrtError` instead of `@[]` (`:181-186`), and returns `@[]` only for an invalid crop. Use `sharedOrtEnv()`. Optionally pass YuNet landmarks for aligned crops (see pitfalls). |
| `src/analyze/faces.nim` | **Modify** | `FaceDetection.trackId*: int` (`:28`, default -1). `FaceAnalysisParams.arcface*: string` (model path, "" = off) (`:507`). Build the tracker after `openFaceDetector` (`:616`), using `lastBackendDecision()` (`detector.nim:50`): ArcFace backend = detector backend when `useOnnx`, else skip with a notice. Call `updateTracks` between `getStableFaces` (`:745`) and `release` (`:734`). That means moving `release` after consensus, or copying the stable list before release. Pass `arcfaceId` into `toCacheArgs` (`:521`) **only when enabled**, so existing caches stay valid. |
| `src/facecache.nim` | **Modify** | `CachedFace.trackId: int16` (`:13`). Bump `FACE_CACHE_VERSION`. Update `toCachedFace` and `toFaceDetection` (`faces.nim:532-555`). |
| `src/cmds/reframe.nim` | **Modify** | Replace the notice (`:220-225`) with `resolveArcfaceModel(arcfacePath)` (download only for `auto`, per D-20) and set `faceParams.arcface`. In the face-selection loop (`:316-354`), follow the previously chosen `trackId` while it is present (hysteresis of at least the existing 0.5 s `debounceThreshold`), and fall back to largest-face only when the followed track is gone. Today `lastTrackId` is hard-coded to 0 (`:352`). |
| `src/ml/detector.nim` | **Modify (small)** | Expose a `backendForEmbedder(det)` helper (or reuse `lastBackendDecision`). The comment at `:100-102` already says reframe reads `useOnnx` to place ArcFace. |
| `tests/unit.nim`, `tests/ml/` | **Modify/new** | Tracker tests with a fake embedder. A real-model check stays gated behind `HONEYCLIP_ARCFACE_MODEL`. |

**Why track inside `faces()` rather than in reframe:** the pixels exist only there. The alternative is storing embeddings in the cache (512 floats per face per sampled frame, large and a version bump anyway). Storing a track id costs 2 bytes.

**Tracker tuning:** `maxAge = 90` and `minHits = 3` (`tracker.nim:30`) assume about 30 fps frames. `faces()` samples 1-5 fps, so pass sample-domain values (for example maxAge 6-15 samples), and check that the Kalman `predict` dt is not frame-rate dependent.

**Cost control:** the cheap path skips embedding when there is exactly one detection and one live track with IoU above `iouThreshold`, and refreshes the embedding about every 2 s. Do not run ResNet100 on every face of every sample on CPU. Confidence: MEDIUM (no measurement).

### WI-2: Batch GPU backend, session cap, OOM fallback

| File | Change | Notes |
|------|--------|-------|
| `src/batch/templates.nim` | **Modify** | `gpu*: string` in `BatchTemplate` (`:53`). Empty means unset (toml_serialization ignores Nim defaults, see `applyBrandDefaults` `:185`). Optional `gpuSessions*: int`. **Not** in `toArgs` (that is edit-only, `:236`). |
| `src/batch/validate.nim` | **Modify** | In `validateEditorFields`/`validateAll` (`:205`): `parseGpuChoice` (ValueError becomes a Problem). Warn "gpu has no effect without engage" or with `noFaces` (mirrors `:185-188`). |
| `src/cmds/batch.nim` | **Modify** | `--gpu X` in `parseBatchArgs` (`:29`, `UsageText :16`) and `BatchArgs.gpu`. Precedence: flag, then template, then `HONEYCLIP_GPU` env, then auto. Copy into `BatchConfig` (`:193`). Show the resolved backend in `planSteps` (`:78`) so `--check` documents it. |
| `src/batch/gpugate.nim` | **New** | Concurrency gate for GPU engage steps. `Atomic[int]` counter plus `tryAcquire/release`, allocated in `SharedCtx` (it already holds an `Atomic`, `runner.nim:159`). Default capacity: `HONEYCLIP_BATCH_GPU_SESSIONS`, then template `gpuSessions`, then derived from free VRAM (`nvidia-smi --query-gpu=memory.free`, same direct-exec pattern as `detector.nim:59-71`) divided by 1.5 GB, clamped to [1, workers]; 1 if the probe fails. Pure and testable with an injected probe. |
| `src/batch/runner.nim` | **Modify** | `engageArgs(input, tmpl, gpu = "")` appends `--gpu <x>` (default keeps current callers and `tests/batch/t_runner.nim` valid). In `processOneFile` (`:98`): ask the gate for a GPU slot; on denial under `auto`, run `--gpu cpu` for that file and add a `notice`; release in `finally`. If the engage step fails and the output contains `GpuFailureMarker`, retry **once** with `--gpu cpu` and record a notice (`BatchResult.notice` `:37` is already surfaced by `fileDone`, `:193`). |
| `src/ml/backend.nim` | **Modify (tiny)** | `const GpuFailureMarker = "[gpu-fail]"` (or reuse the existing phrase). Emit it in `faces.nim:723-726` and in the `BackendUnavailable` messages (`detector.nim:151,171`). The parent matches a stable token, not prose. |

Semantics to decide (flag in the roadmap): D-04 says an explicit `--gpu cuda` that fails is an error. For **batch**, a failed file is far more costly than one run on CPU, so the recommendation is: batch treats `cuda`/`coreml` as "prefer, retry once on CPU with a visible notice", while standalone `engage --gpu cuda` stays strict. This only changes the batch layer. Under `auto`, in-process fallback already exists (`faces.nim:719-733`), so the remaining gap is explicit backends, and a hard crash that kills the engage process (exit non-zero with no marker). To cover that, retry on any non-zero exit when the step ran with an accelerator.

`edit --engage` reads the JSON and never touches ORT, so only the engage step needs the gate. Face cache keys exclude the gpu choice by design (`faces.nim:521-530`), so GPU and CPU runs share cache entries and a CPU retry is correct. Do **not** add gpu to `engageFresh/engageOptionsMatch` (`runner.nim:52-78`).

ArcFace adds a second, larger session in `reframe` only. Batch does not run reframe, so the cap needs no ArcFace accounting in v2.1.

### WI-3: Brand steps on built-in FFmpeg (the large item)

**Recommendation:** run brand passes **in-process through libav\***, via a new module that reuses `av.nim` for demux/decode/encode/mux and `avfilter_graph_parse_ptr` for the existing graph strings. The graph builders are already pure string functions: `buildWatermarkGraph` (`brand/watermark.nim:64`) and `buildJoinGraph` (`brand/concat.nim:16`). The cheaper fallback, building the `ffmpeg` CLI into the tree (`--enable-programs`, which `ffmpegBin()`'s `besideApp` at `util/exe.nim:28-42` already finds), is a defensible stopgap but does not meet "libav\*, not an external ffmpeg". **Confidence: HIGH that a build change is unavoidable, MEDIUM on effort.**

| File | Change | Notes |
|------|--------|-------|
| `honeyclip.nimble:1166-1169` | **Modify** | Add `overlay,colorchannelmixer,concat,setsar,fps,trim,atrim,setpts,asetpts` (and `crop` if wanted) to `filters`. Add libass: new `Package` entries (freetype, fribidi, harfbuzz, libass) in the package list near `:48-117`, with `ffFlag --enable-libass`, plus `--enable-muxer`/encoder checks. **Windows (MinGW) build of libass and its deps is the main schedule risk**, so give it its own research flag. Also note `CONFIG_FLV_MUXER 0`, while `BrandContainers` (`util/videocodec.nim:8`) lists `.flv`: drop `.flv` from brand support or enable the muxer. |
| `src/brand/render.nim` | **New** | `runFilterPass(inputs: seq[string], graph: string, outPath, opts)`: open N inputs with `av.open`, build one graph with named `[N:v]` inputs, feed `buffer` sources, drain `buffersink`, encode with `libx264` (crf 18, preset medium, yuv420p), or `libvpx-vp9` for `.webm`, and aac or libopus audio, per `videoEncodeArgs/audioEncodeArgs` (`videocodec.nim:17-31`), then mux with `openWrite/addStream/mux` (`av.nim:248,295,429`). Multi-input and multi-output graph building does not exist yet. `graph.nim` is a single-chain helper and `faces.nim:281` is single in/out, so this needs a new `parse_ptr` with several `AVFilterInOut`. |
| `src/batch/brandsteps.nim` | **Modify** | Watermark (`:176-197`) and join (`:199-235`) call `runFilterPass` instead of `runCaptured(ctx.ffmpeg, ...)`. Drop `BrandCtx.ffmpeg` (`:14`). Keep per-step temp file plus `replaceOutput` semantics unchanged (WR-04). Errors from libav become `StepResult` text. Cancellation/timeout (`timeoutMs`) is lost for in-process work, so enforce it with a deadline check in the frame loop. |
| `src/render/captions.nim` | **Modify** | `burnCaptionsCaptured` (`:483`) calls the new in-process `ass`-filter pass instead of `runCaptured(ffmpegPath, ...)`. Remove the `ffmpegPath` default argument. `caption burn` and the brand step then share one code path. |
| `src/batch/validate.nim` | **Modify** | Replace the `ctx.ffmpeg == ""` check (`:190-194`) and the `ffmpeg` field (`:25`, `:46`) with filter probes in the style already used for whisper (`avfilter_get_by_name("whisper")`, `:45`): require `overlay`, `concat`, `ass` and so on. A stale build then says "rebuild with nimble makeff" rather than "install ffmpeg". |
| `src/batch/runner.nim` | **Modify** | Remove `ffmpeg: ffmpegBin()` from `BrandCtx` construction (`:136`). |
| `README`/`CLAUDE.md`, `tests/batch/t_brandsteps.nim`, `t_brand_graphs.nim` | **Modify** | Existing graph-string tests stay valid. Add pixel-level E2E (`tests/test_batch.py` already drives batch). |

`transcript` (brandsteps `:146`) already uses the in-process `whisper` filter (`transcript/extract.nim:96-119`). Only `caption burn` and the two ffmpeg passes need replacing.

Do **not** touch the other ffmpeg users in v2.1 (`clips.nim`, `chapters.nim`, `reframe.nim:386-415`, `render/previews.nim`, `render/proxy.nim`, `voice/*`, `audio/*`, `exportcmd.nim`). They are out of scope and still require an external ffmpeg. State this in the docs: "brand steps no longer need ffmpeg; other commands still do".

### WI-4: Small fixes (independent, parallelisable)

| Item | Where | Change |
|------|-------|--------|
| `broll -q` keeps faces | `src/cmds/broll.nim:214-215` | The 8th positional argument of `analyzeEngagement` is `useFaceDetection` (`analyze/engagement.nim:284`) and the call passes `not quietMode`. Pass `true` (or drop the argument). One-line change; add a test that `-q` still reaches `faces()` with the chosen `--gpu`. |
| ComfyUI URL allow-list | `src/broll/provider.nim:29` (`resolveProvider`) | Call `isAllowedBaseUrl(comfyUrl)` (`http_client.nim:58`) before the `comfyui` branch (`:36`) and before `isComfyReachable` in the auto branch (`:47`). Raise `ValueError`, which `cmds/broll.nim:167-169` already turns into `error`. **Design tension:** the allow-list permits plain http only to loopback, but ComfyUI commonly runs on a LAN box over http. Decide whether to document "use https or an SSH tunnel" or add an explicit opt-in env. Do not silently loosen `isAllowedBaseUrl`. |
| Remove `src/ml/buffer_pool.nim` | delete | No `.nim`, `.nimble` or test imports it (grep found only archived planning docs). Safe. |

### WI-5: UAT verification phase

No code. It consumes the other items: ArcFace on a real multi-person clip, `--gpu cuda` in batch with `-j 4`, a branded batch on a machine with **no** ffmpeg on PATH, Mac CoreML and Linux CUDA notes. A stripped-PATH E2E check was added in commit 1f8fe1a7 (fix(24) CR-01); reuse that approach for the no-ffmpeg check.

## New vs modified files

**New:** `src/batch/gpugate.nim`, `src/brand/render.nim`, test files for both, and libass build packages inside `honeyclip.nimble`.

**Modified:** `src/tracking/{tracker,embeddings}.nim`, `src/analyze/faces.nim`, `src/facecache.nim`, `src/cmds/reframe.nim`, `src/ml/{detector,backend}.nim`, `src/batch/{templates,validate,runner,brandsteps}.nim`, `src/cmds/{batch,broll}.nim`, `src/broll/provider.nim`, `src/render/captions.nim`, `honeyclip.nimble`, `tests/unit.nim`.

**Deleted:** `src/ml/buffer_pool.nim`.

## Suggested build order and dependencies

```
Phase 27  Small fixes (WI-4)              no deps, quick win, de-risks the broll gpu path used by WI-2 tests
Phase 28  Batch GPU control (WI-2)        needs only ml/backend + batch; independent of 29/30
Phase 29  ArcFace wiring (WI-1)           needs the stable face pipeline; touches faces.nim + facecache (cache version bump)
Phase 30  Brand steps on libav (WI-3)     largest; starts with the nimble/libass spike, then render.nim, then call sites
Phase 31  UAT (WI-5)                      last, exercises everything
```

Ordering reasons:
- **28 before 29:** both edit `faces.nim` error paths. Land the `GpuFailureMarker` and the explicit-backend contract first, so the ArcFace embedder's fallback follows the same rules.
- **29 after 27:** reframe is the only ArcFace consumer, and the coordinate-space check (above) belongs with it.
- **30 can run in parallel with 28/29** (disjoint files, only `validate.nim` and `runner.nim` overlap with 28). Start the **filter/libass build spike in week one** because `nimble makeff` takes 1-2 hours per attempt and Windows/macOS/Linux builds all must succeed. If libass proves infeasible, fall back to captions via `drawtext` (needs freetype only) or to the `--enable-programs` stopgap for captions alone.
- Phases 28 and 30 both change `batch/validate.nim` and `batch/runner.nim`, so serialize merges there.

## Anti-patterns to avoid

- **Shelling out to `ffmpegBin()` anywhere in new brand code.** The point of WI-3 is removing it. Also remove the `ffmpeg` field from `ValidateCtx` so a regression fails to compile.
- **Opening one CUDA session per worker "by default".** Every `engage` subprocess does it (`faces.nim:616`). Gate it in the parent.
- **Storing embeddings in the face cache.** Store the track id only.
- **Letting `extractEmbedding` return `@[]` for runtime failures.** It hides OOM and GPU loss.
- **Matching GPU failures by prose.** Use a marker constant.
- **Using the `ptr AVFrame` tracker signature from `faces()`.** There is no AVFrame there.
- **Calling log or `error` procs from the decode thread.** The existing rule (`framequeue.nim` header) still applies to any new decode work.

## Scalability

| Concern | `-j 1` | `-j 4` | `-j 16` |
|---------|--------|--------|---------|
| CUDA sessions | 1 x about 1.2 GB | gate, default from free VRAM | gate, rest run `--gpu cpu` |
| ArcFace (reframe only) | 1 detector + 1 embedder session | n/a (not in batch) | n/a |
| Brand pass memory | one decoded frame per input | same per worker, in process | memory per worker thread, not per subprocess: check libav allocations in the malebolgia pool (`ThreadPoolSize`, `runner.nim:243`) |

## Sources

- Source files read (HIGH): `src/batch/{runner,brandsteps,templates,validate,exec}.nim`, `src/cmds/{batch,reframe,broll}.nim`, `src/analyze/{faces,engagement}.nim`, `src/ml/{detector,backend,onnx,yunet,framequeue,gpu_runtime}.nim`, `src/tracking/{tracker,embeddings,types}.nim`, `src/av.nim`, `src/graph.nim`, `src/brand/{watermark,concat}.nim`, `src/render/captions.nim`, `src/util/{exe,videocodec}.nim`, `src/http_client.nim`, `src/broll/provider.nim`, `honeyclip.nimble:1166-1208`.
- Build facts (HIGH): `ffmpeg_sources/ffmpeg/libavfilter/filter_list.c`, `config.h`, `config_components.h` from the existing local build.
- `.planning/PROJECT.md`, `.planning/milestones/v2.0-MILESTONE-AUDIT.md`.
- Not verified: libass/freetype/fribidi/harfbuzz build on MinGW (LOW), ArcFace R100 CPU cost per face (LOW), ComfyUI LAN usage pattern (LOW).
