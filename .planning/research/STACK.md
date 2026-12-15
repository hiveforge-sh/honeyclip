# Technology Stack: v2.1 Hardening

**Project:** honeyclip (Nim CLI, FFmpeg built from source)
**Researched:** 2026-12-15
**Scope:** Only what the v2.1 fixes need. The existing stack is not re-researched: Nim 2.2, FFmpeg 8.0.1 (curated static build), ONNX Runtime 1.30.1 loaded at runtime, YuNet, libfacedetection, whisper.cpp.
**Overall confidence:** MEDIUM-HIGH. Repo facts are HIGH (read from code and from the local `ffmpeg_sources/ffmpeg` configure output). ORT option semantics are HIGH (official docs). VRAM budget numbers and the ArcFace license note are LOW and must be measured in UAT.

## Headline

v2.1 needs **no new language runtime and no new inference library**. The additions are:

1. A handful of **FFmpeg configure/filter changes** (the biggest item, with one real surprise: no PNG decoder in the current build).
2. **ONNX Runtime C API surface that is not bound yet** in `src/ml/onnx.nim` (provider options, session thread count, run options). All of it ships in ORT 1.30.1 already.
3. **One new native dependency chain**: libass, plus FreeType, HarfBuzz and FriBidi, so burned captions can run in-process.

Everything else (ArcFace wiring, batch GPU policy, broll fixes, buffer_pool) is Nim code on libraries already in the tree.

## Findings that change the plan (grounded in the repo)

| Finding | Evidence | Consequence |
|---------|----------|-------------|
| The built FFmpeg has **no CLI at all**. | `honeyclip.nimble`: `--disable-programs`; `config.h`: `CONFIG_FFMPEG 0`. `src/util/exe.nim` `besideApp("ffmpeg")` can never succeed from this build. | Every `ffmpegBin()` caller (about 20 sites: brand steps, broll, audio chain, reframe, clips, chapters, meta, enhance, voiceover, exportcmd) needs a user-installed ffmpeg on PATH. v2.1 only moves brand steps and caption burn in-process. The rest stays external, so keep `HONEYCLIP_FFMPEG`. |
| The filter list is tiny. | `filter_list.c` of the local build: `format gblur pad scale` + audio `acrossfade afftdn aformat ametadata anull aresample asetrate astats atempo deesser equalizer highpass loudnorm silencedetect volume whisper`, plus sources `anullsrc abuffer buffer`. | The brand graphs use `overlay`, `colorchannelmixer`, `concat`, `fps`, `setsar` and `ass`. **None are compiled in.** `faces.nim` probes `fps` and `scdet` with `avfilter_get_by_name` and silently degrades when absent. |
| **No PNG decoder.** | `config.h`: `CONFIG_ZLIB 0` (because of `--disable-autodetect`). `codec_list.c` has `mjpeg`, `webp`, `bmp`, `gif` decoders but no `png`. | A PNG logo (the usual watermark) cannot be decoded in-process until `--enable-zlib` is added. |
| **No libass.** | `config.h`: `CONFIG_LIBASS 0`. `src/render/captions.nim:buildASSFilter` emits `ass=filename=...:fontsdir=...`. | Caption burn works today only through an external ffmpeg. In-process needs libass. |
| Inference-time CUDA OOM **already falls back** for face detection. | `src/analyze/faces.nim` ~704-733 calls `recoverFromFailure` (accelerated YuNet, then YuNet on CPU, then libfacedetection). `src/ml/detector.nim:203`. | Item 2's "no fallback" claim is true only for the **ArcFace embedder**. `embeddings.nim:extractEmbedding` has `except Exception: result = @[]`, which swallows OOM and returns an empty embedding forever. Also, an explicit `--gpu cuda` deliberately fails (D-04). |
| ORT is already set up for options. | `onnx.nim:appendCuda` uses the V2 provider-options API with `device_id`, `use_tf32`, `cudnn_conv_algo_search`. | Memory options are a few more key/value pairs, with no new API. |
| `FaceRect` carries **no landmarks**. | `facedetect.nim:7` has `x,y,width,height,confidence,angle`. No landmark field anywhere in `src/` (the libfacedetection buffer holds 5 points, which are dropped). | ArcFace needs a 5-point-aligned 112x112 crop. `embeddings.preprocessFace` currently does a plain box-resize with no alignment, which hurts re-id accuracy. Landmarks must be carried through both detectors. |

## Recommended Stack

### A. FFmpeg build changes (`honeyclip.nimble`, then `nimble makeff` on all three OSes)

| Change | Version | Purpose | Why |
|--------|---------|---------|-----|
| Add to `filters` list: `overlay,colorchannelmixer,concat,fps,setsar,ass` | FFmpeg 8.0.1 (unchanged) | The exact filters used by `buildWatermarkGraph` and `buildJoinGraph`, and by caption burn. | `--disable-filters` is on, so each must be named. Filter names come straight from the existing graph strings. `fps` also re-enables the dynamic probe in `faces.nim` as a side benefit (check this does not change analysis behavior, since it was silently absent before). |
| `--enable-zlib` | system zlib on Linux/macOS; build zlib 1.3.x from source for MinGW | PNG decode (logo watermarks) | Confirmed missing. Alternative with no new dependency: require JPEG/WebP logos. Rejected because PNG with alpha is the norm for watermarks. |
| `--enable-libass` (+ `--enable-filter=ass`) | libass **0.17.5** (2026-06-24) | Burn ASS captions in-process | libass is the only renderer for the ASS the pipeline already writes (karaoke, styles). FFmpeg 8.0.1 supports it. `drawtext` is a different stack and does not cover ASS. |
| libass deps: FreeType **2.15.0**, HarfBuzz **15.2.0**, FriBidi **1.0.18** | latest on 2026-12-15 | libass requires FreeType, HarfBuzz (mandatory since 0.15) and FriBidi | Add as `Package` entries in the nimble file with pinned URL and sha256, like `dav1d` or `x264`. Pin and verify hashes when implementing. These are the newest versions found (HarfBuzz via the GitHub API, FreeType via the savannah index). Choose a known-good set, not necessarily "latest". |
| Font provider: build libass with **no fontconfig** | n/a | Avoid fontconfig and expat (and the cross-compile pain) | `stageCaptionFont` already copies exactly one font into a private `fontsdir`, and libass loads it from there. Windows (DirectWrite) and macOS (CoreText) keep their native providers. On Linux, with no provider, a caption style that names no staged font would find no glyphs. Ship a default font (an OFL one) and always stage a font. MEDIUM: verify that libass resolves a family from `fontsdir` with no provider on Linux. |

`--disable-autodetect` stays on. FFmpeg then needs each of `--enable-zlib` and `--enable-libass` to be explicit, which fits the existing `Package.ffFlag` mechanism: add `libass` (and `zlib`, where built) with `ffFlag` values.

Binary size: libass, FreeType, HarfBuzz, FriBidi and zlib add a few MB statically. Acceptable, since the ML libraries already carry an explicit size budget (50/100 MB soft/hard).

**Alternative considered (cheaper, worth a phase-level decision):** keep the subprocess but make it honeyclip's own. Replace `--disable-programs` with `--disable-ffplay --disable-ffprobe` so a curated `ffmpeg` CLI is built beside the binary, which `besideApp("ffmpeg")` already looks for. That removes the PATH dependency for **all ~20 call sites** with no Nim transcode loop. It still needs the filter, zlib and libass changes above. The user asked for in-process, so the recommendation is in-process for brand steps (below) and this as the fallback if the Nim transcode loop proves too costly. Do not do both for the same step.

### B. In-process filtergraph (Nim, no new packages)

| Piece | Where | Notes |
|-------|-------|-------|
| One generic helper: decode, filtergraph, encode, mux (`src/render/` or `src/brand/`) | New module, reused by watermark, intro/outro join, caption burn | `ffmpeg.nim` already binds `avfilter_graph_alloc/create_filter/parse_ptr/parse2/config/link`, `av_buffersrc_write_frame/add_frame`, `av_buffersink_get_frame/get_w/get_h/get_time_base`. `faces.nim`, `motion.nim` and `whisper.nim` already build graphs this way. `av.nim` already has the encoder calls (`avcodec_send_frame`). |
| Multi-input graphs | `[0:v][1:v]overlay` and N-way `concat` | Needs one `buffer`/`abuffer` source per input, named to match the label, and `avfilter_graph_parse2` with `AVFilterInOut` lists (bound). Existing code only does single in/out via `parse_ptr`, so this is the new part. |
| Reuse existing graph builders unchanged | `buildWatermarkGraph`, `buildJoinGraph`, `buildASSFilter` | They already return filter strings. The `[1:v]`/`[0:a]` labels will have to be rewritten to buffer-source labels. The strings are tested, so keep them and add a small label-mapping step. |
| Encoder choice | `src/util/videocodec.nim` (`videoEncodeArgs`, `audioEncodeArgs`) | These return **CLI argv**, so the in-process path needs the equivalent codec/option mapping for the same containers. Keep one source of truth, and do not fork the policy. |

### C. ONNX Runtime 1.30.1 (no version change, bind more of the existing C API)

CUDA provider options to add to `appendCuda` (string keys via `UpdateCUDAProviderOptions`, which is already bound):

| Key | Value | Why |
|-----|-------|-----|
| `gpu_mem_limit` | bytes, e.g. `268435456` (256 MiB) for YuNet, `805306368` (768 MiB) for ArcFace | Caps the **device arena** only. It does not cap the CUDA context, cuDNN or cuBLAS handles. Allocations past the cap return an error from `Run()`, and that error flows into the existing fallback path. Starting values are LOW confidence and must be measured. |
| `arena_extend_strategy` | `kSameAsRequested` | The default `kNextPowerOfTwo` overshoots by up to 2x. Combined with a `gpu_mem_limit` it avoids reserving memory that is never used. Cost is more `cudaMalloc` calls. Negligible for a small fixed-shape model. |
| `cudnn_conv_use_max_workspace` | `0` | **Default is 1 since ORT 1.14**, which is a likely contributor to the ~1.2 GB session. `0` clamps the workspace to 32 MB (documented). Its speed effect on YuNet's small convs is expected to be small. |
| existing `cudnn_conv_algo_search=HEURISTIC`, `use_tf32=0` | keep | Already set. `EXHAUSTIVE` (the ORT default) would allocate large trial workspaces, so do not remove HEURISTIC. |

Also bind (in the `OrtApi` struct, which matches the real header by field name, so adding fields is safe):

| API | Purpose |
|-----|---------|
| `SetIntraOpNumThreads` (session options) | With `-j N` each worker's CPU session defaults to all cores, so N workers oversubscribe. Set to `max(1, cores div N)`. |
| `CreateRunOptions`, `AddRunConfigEntry`, `ReleaseRunOptions` (`run` currently passes `nil` run options) | Optional `memory.enable_memory_arena_shrinkage = "gpu:0"` so a long-lived worker returns the arena after each run. Docs confirm it as a RunOptions feature, but the exact key string was not verified on the page fetched. Check `onnxruntime_run_options_config_keys.h` in the pinned header before using it. Not needed if `gpu_mem_limit` is enough. |

**Detecting OOM at `Run()`:** nothing new to add. `onnx.nim:run` raises `OrtError` from a non-nil `OrtStatus`. ORT's docs do not name an error code for CUDA OOM, so do **not** string-match the message. Treat any `Run()` failure on a non-CPU session as recoverable. That is exactly what `recoverFromFailure` already does for detection. The work is applying the same policy to the embedder (see D).

**Batch GPU awareness, no new dependency:** `detector.nim:65` already shells `nvidia-smi --query-gpu=name`. Extend that call to `--query-gpu=memory.free,memory.total --format=csv,noheader,nounits` so the batch parent can compute `gpuSlots = floor(freeMiB / perWorkerBudgetMiB)`. Run the first `gpuSlots` workers with `--gpu cuda` (or the user's choice) and the rest with `--gpu cpu`. Do not link NVML. It adds a loader/DLL path for one number.

### D. ArcFace (model and integration)

| Choice | Recommendation | Why |
|--------|----------------|-----|
| Model | **Keep the pinned `arcfaceresnet100-8.onnx`** (261 MB, SHA-256 in `modelcache.nim`, onnx/models commit-pinned URL) | It is already pinned, verified, and matches the hard-coded I/O names `data`/`fc1` and the `ArcFaceRawInput` behavior in `embeddings.nim`. Swapping models means different I/O names, different normalization and a new hash. That is a feature, not hardening. |
| Do not switch to InsightFace `buffalo_*`/`w600k_*` as the default | n/a | LOW-MEDIUM confidence: those pretrained weights are widely reported as non-commercial research use. honeyclip is Unlicense, so the license question must be settled before shipping them. `--arcface PATH` already lets users supply one, but the hard-coded names would break it until `GetInputName`/`GetOutputName` are bound. Defer. |
| Alignment | Add 5-point similarity-transform alignment to 112x112 in **pure Nim** | Needs landmarks added to `FaceRect` (`facedetect.nim`) from both YuNet (`yunet_decode.nim`) and libfacedetection (`parseResults`, which already reads 10 landmark int16s and discards them). Then an Umeyama/similarity fit to the ArcFace reference points plus a bilinear warp, about 80 lines. **Do not add OpenCV** (not linked on Windows) and do not use a swscale path for this. |
| Compute cost | Run the embedder only for detections that need it (new, unmatched, or ambiguous), not every detection of every frame | ResNet100 on CPU is expensive. `updateTracks` currently embeds every detection every frame. This is a design point for the tracker phase. |
| Frame format mismatch | `updateTracks` reads `frame.data[0]` as **BGR**. Reframe's analysis frames come from the face pipeline's scaled buffer (`faces.nim`) | Confirm the pixel format and stride at the call site before wiring. `preprocessFace` hard-codes BGR to RGB swapping. A wrong assumption makes embeddings quietly bad, with no error. |
| Device | Default the embedder to **CPU in batch** and to the resolved backend only on single-file runs | A second CUDA session per worker (261 MB weights plus arena) is exactly the multi-GB problem item 2 describes. The tracker already degrades to IoU-only when the embedder fails to load (`embedderError`). |
| Reframe wiring | Pass `detector.decision` (the code already comment-notes "reframe reads useOnnx to place ArcFace") into `newTracker(modelPath, backend=...)` | `newTracker` already accepts a `GpuBackend`. |

### E. Small fixes (no stack impact)

| Fix | Note |
|-----|------|
| `broll -q` disables face detection | `broll.nim:215` passes `not quietMode` as the face-detection flag of `analyzeEngagement`. Decouple "quiet" from "analyze faces". Pure Nim. |
| ComfyUI URL vs allow-list | Call the existing `http_client.isAllowedBaseUrl` on the URL in `broll/provider.nim:resolveProvider` (and on `resolveComfyUrl()`), like `elevenlabs.nim`, `youtube.nim` and `tiktok.nim`. It allows https, or http only on exact loopback. ComfyUI is usually plain `http://127.0.0.1:8188`, which passes. |
| `src/ml/buffer_pool.nim` | It is imported only by `tests/unit.nim:1053`. Either delete both, or wire it. Prefer deleting, because `framequeue.nim` already provides the bounded pooled buffers `faces.nim` uses. |

## Alternatives Considered

| Category | Recommended | Alternative | Why Not |
|----------|-------------|-------------|---------|
| Brand steps | In-process libavfilter (new helper) | Build a curated `ffmpeg` CLI beside the binary (`--disable-ffplay --disable-ffprobe`) | Cheaper and fixes all ~20 call sites, but the user asked for in-process. Keep as the fallback (see A). |
| Caption burn | libass via `ass` filter | `drawtext` | Does not render the ASS that `captions.nim` produces (karaoke/styles). |
| GPU free-memory probe | `nvidia-smi` query (already shelled) | NVML dynamic load | Extra loader path and platform code for one integer. |
| Face embedder model | Pinned onnx/models ArcFace R100 | InsightFace MobileFaceNet / R50 | Smaller and faster, but license is unresolved and I/O names differ. |
| Landmark alignment | Pure Nim similarity warp | OpenCV `warpAffine` | OpenCV is not linked on Windows (`setupMLPackages`). |
| OOM handling | Reuse `recoverFromFailure` chain | Parse ORT error text | ORT documents no OOM error code. Text matching is fragile. |

## What NOT to add

- **No Node/Python anywhere** (project constraint). In particular do not shell to Python for ArcFace alignment, and do not use `nimpy` for this (it is in `requires` already, but not for core runtime).
- **No OpenCV, NVML, onnxruntime-extensions, TensorRT or DirectML** for these fixes.
- **No new ORT build.** Keep downloading pinned official 1.30.1 assets (`nimble fetchort`). `gpu_mem_limit`, `arena_extend_strategy` and `cudnn_conv_use_max_workspace` all exist in it.
- **No fontconfig** unless the Linux no-provider check (A) fails.
- **No per-worker ArcFace on CUDA** in batch, and no `enable_cuda_graph` (preview feature, forbids multi-threaded `Run()`).
- **No second filtergraph policy.** Reuse `videocodec.nim` for encoder choice.

## Installation / build

```bash
# Rebuild FFmpeg after editing honeyclip.nimble (filters, zlib, libass + deps)
nimble cleanff && nimble makeff     # 1-2 hours; Windows needs the same MinGW path as before
nimble makeml                       # unchanged
nimble fetchort                     # unchanged: ORT 1.30.1, sha256-pinned
nimble make

# Verify the build has what v2.1 needs (add as a unit test using avfilter_get_by_name / avcodec_find_decoder_by_name):
#   filters: overlay colorchannelmixer concat fps setsar ass
#   decoder: png      (needs CONFIG_ZLIB 1)
#   config : CONFIG_LIBASS 1
```

No new Nimble dependencies are expected.

## Confidence

| Claim | Confidence | Basis |
|-------|------------|-------|
| Current build lacks `overlay/concat/ass/...`, libass, zlib/PNG; `--disable-programs` | HIGH | Read `honeyclip.nimble`, local `config.h`, `filter_list.c`, `codec_list.c`. |
| CUDA option keys and semantics (`gpu_mem_limit`, `arena_extend_strategy`, `cudnn_conv_use_max_workspace` default 1 since 1.14) | HIGH | Official ORT CUDA EP page. |
| `memory.enable_memory_arena_shrinkage` exact key | LOW-MEDIUM | Docs describe the feature, but the key string was not on the fetched page. Verify in the pinned header. |
| Suggested MiB budgets | LOW | Not measured. UAT item. |
| libass 0.17.5, HarfBuzz 15.2.0, FriBidi 1.0.18, FreeType 2.15.0 are current | MEDIUM-HIGH | GitHub API and savannah index, 2026-12-15. Compatibility with FFmpeg 8.0.1 and MinGW not yet built. |
| libass works with `fontsdir` and no font provider on Linux | MEDIUM | Standard libass behavior, not tested here. |
| InsightFace weights non-commercial | LOW-MEDIUM | Common knowledge, not re-verified. Do not rely on it without checking. |

## Sources

- `C:\Users\Preston\git\honeyclip\honeyclip.nimble`, `src/ml/onnx.nim`, `src/ml/detector.nim`, `src/analyze/faces.nim`, `src/tracking/{tracker,embeddings}.nim`, `src/brand/{watermark,concat}.nim`, `src/batch/{brandsteps,exec}.nim`, `src/render/captions.nim`, `src/util/exe.nim`, `src/ffmpeg.nim`, `ffmpeg_sources/ffmpeg/{config.h,libavfilter/filter_list.c,libavcodec/codec_list.c}` (HIGH)
- ONNX Runtime CUDA EP options: https://onnxruntime.ai/docs/execution-providers/CUDA-ExecutionProvider.html (HIGH)
- ONNX Runtime C API / arena shrinkage: https://onnxruntime.ai/docs/get-started/with-c.html (MEDIUM)
- libass releases: https://github.com/libass/libass/releases (0.17.5, 2026-06-24) (HIGH)
- HarfBuzz / FriBidi releases via GitHub API; FreeType index https://download.savannah.gnu.org/releases/freetype/ (MEDIUM-HIGH)
