# Project Research Summary

**Project:** honeyclip, milestone v2.1 Hardening
**Domain:** Nim CLI video editor (FFmpeg built from source, ONNX Runtime loaded at runtime, subprocess batch workers). Closes v2.0 debt only, no new features.
**Researched:** 2026-12-15
**Confidence:** MEDIUM-HIGH. Repo facts are HIGH. VRAM budgets, ArcFace cost, libass on MinGW and ORT arena key names are LOW-MEDIUM and need measurement.

## Executive Summary

v2.1 is five pieces of debt cleanup:
- small fixes (broll `-q` faces, ComfyUI URL allow-list, remove `buffer_pool.nim`);
- batch GPU backend choice with a CUDA session cap and OOM fallback;
- ArcFace re-ID wiring into reframe;
- brand steps (watermark, intro/outro, burned captions) off the external ffmpeg;
- a final hands-on UAT phase.

No new language runtime or inference library is needed. The work is Nim code on libraries already in the tree, a few more ORT C API bindings, and one FFmpeg rebuild.

**Brand steps are much bigger than "use the built-in FFmpeg".**
- The in-tree FFmpeg is libraries only: `--disable-programs` means no CLI is built.
- Its filter whitelist is tiny. It lacks `overlay`, `colorchannelmixer`, `concat`, `fps`, `setsar` and `ass`, and it has no libass.
- It has no PNG decoder, because zlib is not enabled.
- So this item is a build change on three OSes, at 1-2 hours per attempt. libass on MinGW is the main schedule risk. It also needs a new in-process filter-pass module.
- `caption burn` also calls `ffmpegBin()`, so patching only `brandsteps.nim` would leave captions on the ffmpeg from PATH.
- About 20 other `ffmpegBin()` call sites stay external whichever way this goes. The docs must limit the claim to brand steps.

**Two corrections to the audit's framing.**
- A CUDA session cannot be shared across batch workers, because the workers are subprocesses. The fix is to cap sessions and fall back to CPU.
- Face detection already falls back on inference-time OOM (`recoverFromFailure`). The real gaps are:
  - the ArcFace embedder (`extractEmbedding` swallows every exception and returns `@[]`);
  - explicit `--gpu cuda`, which is fatal by design (D-04).

**ArcFace has to be wired inside `faces()`.**
- It must run before the pooled BGR slot is released. `updateTracks` takes a `ptr AVFrame`, which does not exist at that point.
- It needs landmark-aligned crops, embedding only where needed, and tracker settings tuned to the sample rate. Without those it will be slow and inaccurate.

**Recommended order:** small fixes, then batch GPU, ArcFace and brand steps (start the brand build spike early), with UAT last and a gap-closure slot.

## Open Decisions for the User

**(a) Brand steps: in-process libavfilter + libass, or a curated ffmpeg CLI beside the binary.**
- **In-process.** This matches the stated "libav*, not external ffmpeg" goal.
  - It needs the big FFmpeg rebuild: filters, zlib, and libass with FreeType, HarfBuzz and FriBidi, including libass on MinGW.
  - It needs a new multi-input transcode module, `src/brand/render.nim`. That module carries PTS, timebase, flush and leak risks (Pitfalls 2, 3, 22).
  - It fixes only brand steps and captions.
- **Curated CLI.** Change `--disable-programs` to `--disable-ffplay --disable-ffprobe`, so that `besideApp("ffmpeg")` finds the built executable.
  - It is cheaper, with no Nim transcode loop.
  - It fixes all ~20 external-ffmpeg call sites.
  - It still needs the same filter, zlib and libass build changes.
- **Recommendation:** decide after the build spike in the first plan of the brand phase. Both options need the same build changes, so the spike is useful either way.
  - Choose the CLI for the cheapest path with the widest payoff.
  - Choose in-process if "a single binary, no second executable" is the goal.

**(b) Batch handling of explicit `--gpu cuda`: "prefer, retry once on CPU", or strict D-04.**
- **Recommendation:** at the batch layer only, treat it as "prefer, retry once on CPU", with a visible notice and a line in the summary.
- Standalone `engage --gpu cuda` stays fatal.
- This amends a locked decision (D-04), so it needs your explicit sign-off.

**(c) ComfyUI over LAN `http:`: strict, or an explicit opt-in.**
- `isAllowedBaseUrl` allows `https`, or `http` on exact loopback only. That rejects ComfyUI on a LAN machine, in WSL or in Docker.
- **Recommendation:** strict by default, with an error that names the rule.
  - Add a dedicated opt-in for LAN http (a flag or env var).
  - Never widen the shared `isAllowedBaseUrl`, which social posting and OAuth also use.
  - Check the URL when arguments are parsed and exit 2.

**(d) `.flv` in brand containers.**
- `BrandContainers` lists `.flv`, but the build has `CONFIG_FLV_MUXER 0`.
- **Recommendation:** drop `.flv`, or enable the muxer in the same rebuild.

**(e) UAT counting rule.**
- The audit tool counts 20 items. The VERIFICATION and HUMAN-UAT files list about 36 at finer granularity.
- **Recommendation:** track the granular items and report both numbers.

**Possible latent bug (verify, not a decision).**
- `faces()` returns boxes in the 480p detection space.
- `reframe.nim:330-338` appears to use them against source width and height with no rescale.
- If this is real, reframe crops are mispositioned on 1080p and 4K sources. Check it first in the ArcFace phase. Confidence: MEDIUM (read, not run).

## Key Findings

### Recommended Stack (see STACK.md)

- **FFmpeg 8.0.1 rebuild**
  - Add the filters `overlay,colorchannelmixer,concat,fps,setsar,ass`.
  - Add `--enable-zlib` for the PNG decoder.
  - Add `--enable-libass` with libass 0.17.5, FreeType 2.15.0, HarfBuzz 15.2.0 and FriBidi 1.0.18, pinned and hash-verified.
  - Build without fontconfig and always stage a font through `fontsdir`.
- **ONNX Runtime 1.30.1 (unchanged version)**
  - Set `gpu_mem_limit`, `arena_extend_strategy=kSameAsRequested` and `cudnn_conv_use_max_workspace=0`. The last one has defaulted to 1 since ORT 1.14 and likely adds to the ~1.2 GB per session.
  - Keep HEURISTIC.
  - Bind `SetIntraOpNumThreads`.
- **ArcFace**
  - Keep the pinned `arcfaceresnet100-8.onnx`.
  - Add 5-point alignment in pure Nim. Landmarks must be carried through both detectors, which drop them today.
  - No OpenCV.
- **GPU probe:** extend the existing `nvidia-smi` call to read `memory.free,memory.total`. No NVML. The batch parent never opens a CUDA session itself.

### Expected Features (see FEATURES.md)

**Must have:**
- `--arcface` actually changes tracking.
  - It falls back to IoU-only tracking and exits 0 if the model is missing.
  - The model download is opt-in only.
  - The face-cache key includes whether ArcFace is on.
  - Reframe follows the track ID, with hysteresis.
- `batch --gpu`, a template `gpu` key and `HONEYCLIP_GPU`.
  - Precedence is flag > env > template > auto.
  - It is resolved once in the parent and checked by `--check`.
- A capped number of CUDA sessions (default around 2, overridable).
  - Workers beyond the cap use the CPU.
  - On OOM the file still finishes.
  - The summary reports any fallbacks.
- A branded batch works with no ffmpeg on PATH, and its output matches the old path.
- `broll -q` keeps face detection.
- The ComfyUI URL is checked.
- `buffer_pool.nim` is removed together with its test import.

**Should have:**
- Embed only new or unmatched detections, plus a periodic refresh.
- A "tracks: N (re-identified M)" summary line.
- `broll --no-faces`.

**Defer:**
- A dynamic cap based on free VRAM.
- A serialized face pre-step.
- Identity across files.
- Gallery embeddings.
- Moving the other ~20 ffmpeg call sites.

### Architecture Approach (see ARCHITECTURE.md)

1. **`src/batch/gpugate.nim` (new).** An atomic GPU-slot gate in `SharedCtx`.
   - Workers denied a slot run with `--gpu cpu`.
   - A failed worker is retried once on CPU, keyed on a `GpuFailureMarker` constant.
2. **Tracking:** `src/tracking/{tracker,embeddings}.nim`, `src/analyze/faces.nim` and `src/facecache.nim`.
   - A `BgrView` overload for the tracker.
   - `trackId` stored in the cache, with a cache version bump.
   - The embedder raises `EmbeddingError` instead of returning `@[]`, and uses `sharedOrtEnv()`.
3. **`src/brand/render.nim` (new, if in-process).** `runFilterPass` builds a multi-input graph, then encodes and muxes.
   - The `ffmpeg` field in `ValidateCtx` is replaced by filter probes.
4. **Batch plumbing:** `src/batch/{templates,validate,runner}.nim` and `src/cmds/batch.nim` get the `gpu` field, flag and env var.

### Critical Pitfalls (29 in total in PITFALLS.md)

1. **Writing brand code before the build has the filters and libass.** It fails at runtime with "No such filter" while `--check` passes.
   - Change the build first.
   - Unit-test every graph against the build.
2. **Rewriting the verified brand pipeline from scratch.**
   - Keep the graph strings.
   - Add an A/B golden test plus fixtures with mismatched inputs.
   - Keep the old path as a fallback until all three OSes pass.
3. **ArcFace done wrong.** The current code has unaligned crops, embeds on every frame, uses `maxAge` tuned for 30 fps while sampling is 1-5 fps, and never re-normalizes the blended embedding.
   - Fix alignment first and add golden vectors.
   - Tune on a labelled two-speaker fixture.
4. **OOM and session limits.** Sessions can't be shared, `gpu_mem_limit` caps only the arena, the embedder swallows errors, and WDDM pages memory instead of failing.
   - Cap sessions and make the fallback sticky.
   - Catch `OrtError` only.
   - Re-run the CPU/CUDA parity check.
5. **ComfyUI and `broll -q` UX.** The URL check breaks LAN setups, and `broll -q` now loads ORT.
   - Add an opt-in for LAN http and `--no-faces`.
   - Delete `buffer_pool.nim` and its test block in the same commit.
6. **UAT hazards.** Live posts are public and irreversible, and API calls cost money.
   - Use private, unlisted or test accounts and spend caps.
   - Record hardware checks as "not run: needs <hw>", never as a pass.

## Implications for Roadmap

Phases continue at 27.

### Phase 27: Small Fixes
- **Rationale:** independent, and it removes risk from the broll GPU path used later.
- **Delivers:**
  - `broll -q` keeps face detection, plus `--no-faces`.
  - The ComfyUI URL is checked when arguments are parsed.
  - `buffer_pool.nim` and its test are removed.
  - The stale line in PERFORMANCE.md is fixed.
- **Avoids:** Pitfalls 15-17.

### Phase 28: Batch GPU Control
- **Rationale:** it must come before ArcFace, because both change the `faces.nim` error paths and ArcFace adds a second CUDA session.
- **Delivers:**
  - Flag, template key and env var, checked by `--check`.
  - The session cap in `gpugate`.
  - ORT memory options, measured first.
  - The retry on CPU from decision (b).
  - A fallback summary line.
- **Avoids:** Pitfalls 7-9, 18, 19.

### Phase 29: ArcFace Re-ID Wiring
- **Delivers:**
  - The face-box coordinate check, and a fix if needed.
  - Landmarks through both detectors.
  - An aligned 112x112 crop.
  - The `BgrView` tracker, called from `faces()`.
  - `trackId` in the cache.
  - Embedding only where needed.
  - Tracker settings tuned to the sample rate.
  - Reframe follows the track ID.
  - The embedder falls back on `OrtError`.
  - A two-speaker fixture and an ID-switch metric.
- **Avoids:** Pitfalls 10-14.

### Phase 30: Brand Steps Off External ffmpeg
- **Rationale:** the largest and riskiest item. Start the build spike early; it can run in parallel with 28 and 29. Merges must be serialized on `validate.nim` and `runner.nim`.
- **Delivers:**
  - The FFmpeg rebuild on three OSes.
  - A filter-availability test and `--check` probes.
  - Decision (a), carried out.
  - Captions routed through the same path.
  - Encoder parity.
  - `.flv` handled per decision (d).
  - Docs that limit the claim to brand steps.
- **Avoids:** Pitfalls 1-6, 20-22, 29.

### Phase 31: Hands-On UAT
- **Rationale:** last, so the checks run against the final code. It includes a gap-closure slot.
- **Delivers:** three lists.
  - Checks an agent can run on Windows or WSL, run and recorded.
  - Visual and audio checks, with a results sheet for you.
  - Mac and live-account checks, recorded as handed to you and pending, with exact commands.
- Record WSL2 CUDA results as WSL2, not bare metal. Expect fixes to the ASSUMED TikTok and Instagram endpoints.
- **Avoids:** Pitfalls 23-26.

### Research Flags
- **Needs phase research:**
  - Phase 30: highest risk (libass on MinGW and macOS, fonts, the in-process vs. CLI choice).
  - Phase 28: measure VRAM and check ORT key names.
  - Phase 29: labelled footage, landmarks from YuNet, ArcFace CPU cost.
- **Standard patterns:**
  - Phase 27.
  - Phase 31: re-check platform terms before any live run.

## Confidence Assessment

| Area | Confidence | Notes |
|------|------------|-------|
| Stack | MEDIUM-HIGH | Read from the local build output. ORT behavior from the official docs. libass on MinGW untested; VRAM unmeasured. |
| Features | MEDIUM-HIGH | Current behavior from the code is HIGH. Thresholds and defaults are judgment calls. |
| Architecture | HIGH | Call paths read at a2c47262. |
| Pitfalls | MEDIUM-HIGH | Points grounded in the code are HIGH. ORT, libass and platform policy points are MEDIUM or LOW. |

### Gaps to Address
- Decisions (a) through (e).
- Check the face-box coordinate issue on a 1080p or 4K clip.
- Measure per-session VRAM and the cost of ArcFace on the RTX 3090 Ti.
- Confirm the arena-shrinkage key name in the pinned ORT header.
- Check that libass finds fonts through `fontsdir` with no font provider.
- Check whether `embeddingThreshold` is actually used in `assignment.nim`.
- Create a two-speaker fixture.
- Confirm that adding the `fps` filter does not change the output of `faces.nim`.

## Sources

- **Primary (HIGH):**
  - Repo source and build output at a2c47262: `honeyclip.nimble`, `src/ml/*`, `src/analyze/faces.nim`, `src/tracking/*`, `src/batch/*`, `src/brand/*`, `src/render/captions.nim`, `src/util/{exe,videocodec}.nim`, `src/http_client.nim`, `src/broll/provider.nim`, `src/cmds/{batch,broll,reframe}.nim`, and the generated `ffmpeg_sources/ffmpeg` config files.
  - The v2.0 audit and the VERIFICATION and HUMAN-UAT files for phases 19-26.
  - ONNX Runtime CUDA EP docs.
  - libass releases.
- **Secondary (MEDIUM):**
  - ONNX Runtime C API docs.
  - Release pages for HarfBuzz, FriBidi and FreeType.
- **Tertiary (LOW):**
  - Social platform UAT restrictions.
  - InsightFace licensing.
  - ArcFace CPU cost.
  - ORT OOM behavior.

*Research completed: 2026-12-15. Ready for roadmap.*
