# Domain Pitfalls: v2.1 Hardening

**Domain:** Closing v2.0 debt in an existing Nim CLI (FFmpeg built from source, ONNX Runtime 1.30.1 loaded at runtime, subprocess batch workers)
**Researched:** 2026-12-15
**Overall confidence:** MEDIUM-HIGH. Code-grounded claims are HIGH (cited file:line or file). ONNX Runtime and libass behaviors that come from general knowledge, not read from docs this session, are marked MEDIUM/LOW.

## Headline finding (read first)

**The in-tree FFmpeg cannot do the brand steps as built.** `honeyclip.nimble:1166-1169` builds libavfilter with `--disable-filters --enable-filter=<whitelist>`. The whitelist is `scale,pad,format,gblur,aformat,abuffer,abuffersink,aresample,atempo,anull,anullsrc,volume,loudnorm,asetrate,astats,afftdn,highpass,equalizer,deesser,ametadata,anullsink,silencedetect,acrossfade` (plus `whisper`). The current brand graphs need filters that are NOT in it:

| Brand step | Filters used today | In whitelist? |
|---|---|---|
| Watermark (`src/brand/watermark.nim:73-76`) | `scale`, `format`, `colorchannelmixer`, `overlay` | scale/format yes; **colorchannelmixer, overlay no** |
| Intro/outro (`src/brand/concat.nim:buildJoinGraph`) | `scale`, `pad`, `setsar`, `fps`, `format`, `aresample`, `aformat`, `anullsrc`, `concat` | **setsar, fps, concat no** |
| Captions (`src/render/captions.nim:345`) | `ass` (needs libass) | **`ass`/`subtitles` no; no libass/freetype/fribidi/harfbuzz/fontconfig package in the nimble** |

Also `--disable-programs` means there is no `ffmpeg` binary in the tree build. The current "external ffmpeg" is whatever `ffmpegBin()` (`src/util/exe.nim:36`) finds: `HONEYCLIP_FFMPEG`, beside the app, or PATH. So "use the built-in libav*" is not a code move only. It is a **build-system change** (filters, libass) plus a rebuild that costs 1-2 hours per platform, on all three OSes.

---

## Critical Pitfalls

### Pitfall 1: Moving brand steps to libav* without enabling the filters and libass first
**What goes wrong:** Code compiles and links, then `avfilter_graph_parse` fails at runtime with `No such filter: 'overlay'` (or `concat`, `fps`, `setsar`, `colorchannelmixer`, `ass`). The failure is per file at run time, not at compile time, and only on a fresh build.
**Why it happens:** The whitelist was curated for analysis and audio. The brand graphs were only ever run through an external full-featured ffmpeg, so nothing exercised the in-tree filter set.
**Consequences:** Batch `--check` passes, then every branded file fails. A rebuild is required on three platforms, and a Windows MinGW build of freetype/fribidi/harfbuzz/libass is the riskiest part.
**Prevention:**
- First plan of the phase is the build change: add `overlay,concat,fps,setsar,colorchannelmixer,ass,subtitles,trim,atrim,setpts,asetpts,color,movie`-class filters as needed (derive the list by parsing the actual graph strings in unit tests, not by guessing), and add libass with its deps (freetype, fribidi, harfbuzz) as `Package` entries with `--enable-libass`.
- Add a unit test that creates each brand graph with `avfilter_graph_parse_ptr` against the real linked libavfilter and asserts success. This catches a missing filter in CI without media.
- Decide the font backend up front (Pitfall 6).
**Detection:** `avfilter_get_by_name("overlay") == nil` at startup. Add this probe to `--check`.
**Phase:** Brand steps phase, plan 1 (build), before any Nim code.

### Pitfall 2: Rewriting brand steps as a library port instead of reusing the pipeline that already works
**What goes wrong:** The subprocess pipeline is verified (v2.0 audit, live branded batch: intro + 2.02 s clip gave 4.03 s). A hand-written decode/filter/encode loop in Nim reintroduces PTS, timebase and flush bugs, and the 28/29 integration score regresses.
**Prevention:** Keep the existing graph strings as the single source of truth and feed them to a thin libav filter-graph runner. Keep `runBrandSteps` step order and the temp-file + `replaceOutput` safety (`brandsteps.nim:46`). Keep an A/B golden test: the same input through the old external ffmpeg and the new path, compared on duration, frame count, resolution, and SSIM/PSNR above a threshold, not bit-exact.
**Phase:** Brand steps phase. Keep the external-ffmpeg path as a fallback until golden tests pass on all three OSes, then remove it.

### Pitfall 3: Concat timebase, pix_fmt, SAR and sample-rate mismatches in a hand-built graph
**What goes wrong:** `concat` requires identical size, SAR, timebase-compatible streams and consistent audio parameters. With raw libavfilter (not the ffmpeg CLI) nothing auto-inserts scale/format converters for you. Symptoms: `Input link parameters do not match`, out-of-sync audio after the join, A/V drift, or a green/black first frame.
**Why it happens:** `buildJoinGraph` normalises size, fps, `format=yuv420p`, `setsar=1`, `aresample`, `aformat=fltp` per input. That is correct, but when running through the API you must also:
- Set each `buffer` source's `time_base`, `frame_rate`, `pixel_aspect` and `pix_fmt` from the **decoder stream**, not from `AVCodecContext` defaults. Rotated phone footage needs the display-matrix rotation applied before `scale`.
- Feed `abuffer` with the decoder's real `sample_rate`/`sample_fmt`/`ch_layout`. Nim wrapper for the new `AVChannelLayout` struct is a common mismatch (old `channel_layout` uint64 vs FFmpeg 7+ API). Check `src/av.nim` for which API generation is bound.
- `anullsrc` for inputs with no audio: `d=` duration comes from container duration (`ClipProps.duration`), which can be off by a frame vs stream duration. Use the video stream duration, or trim silence with `atrim`/`apad` to the video length, otherwise audio and video drift by the accumulated difference after the second join.
- Flush: send EOF (a NULL frame) to **every** buffersrc and drain all sinks, or the tail of the last clip is dropped. Concat consumes inputs in order, so draining only after the first EOF stalls (`EAGAIN` forever).
**Consequences:** Output is 1-3 frames short, or audio is a few ms off. Neither crashes, so only a duration/sync assertion catches it.
**Prevention:** Test with deliberately mismatched fixtures: 29.97 vs 25 fps, 1080p vs 720p portrait, 44.1 kHz stereo vs 48 kHz mono, an intro with no audio, a VFR phone clip, an odd-width input. Assert `|out_duration - sum(in_durations)| < 1 frame` and audio/video duration equal within 1 audio frame.
**Phase:** Brand steps phase (concat plan).

### Pitfall 4: libass fonts and `ass`/`subtitles` filter path escaping on Windows
**What goes wrong:** `ass=filename='C:\temp\x.ass'` is parsed by two escaping layers (filtergraph then filter option). `C:` colon, backslashes and apostrophes break it. `escapeFilterPath` (`src/render/captions.nim:~335`) already does `\`->`\\`, `:`->`\:`, `'`->`\'`, but that was tested through an external ffmpeg CLI where the shell layer also applied. In the library path the string is parsed exactly once by `avfilter_graph_parse_ptr`, so the same string may be **over-escaped**.
**Prevention (best):** Do not put a path in the graph string at all. Create the filter with `avfilter_graph_create_filter` and set `filename` via `av_opt_set` (no filtergraph parsing, so no escaping), or pass a relative filename after `chdir`. Prefer converting the path to forward slashes and testing paths with spaces, `C:`, non-ASCII (user names with accents), and apostrophes.
**Fonts (MEDIUM confidence, libass behavior from general knowledge):**
- libass on Windows has no fontconfig by default. If built without it, it falls back to DirectWrite/GDI font providers when built with them, otherwise only `fontsdir` fonts work. In a static MinGW cross-build, verify which font provider got compiled in (check `configure` output for `fontconfig` / `directwrite`).
- The existing `fontsdir=` option (CR-03) is the portable answer: ship/resolve a font and always pass `fontsdir`. Missing glyphs (CJK, emoji) render as boxes with exit code 0.
- Fontconfig on a static Linux/macOS build can try to build a font cache on first run (slow, 10+ s, writes to `~/.cache`). Under batch `-j N` all workers do it simultaneously.
**Detection:** Golden frame test: burn a caption on a fixture, extract a frame, assert the caption region is not identical to the no-caption frame. This catches "font not found, nothing drawn" with exit 0.
**Phase:** Brand steps phase (captions plan); Windows is the first target because dev is on Windows.

### Pitfall 5: Binding drift between the Nim `ffmpeg.nim` bindings and libavfilter
**What goes wrong:** `src/graph.nim` and `src/ffmpeg.nim` already bind part of libavfilter (used for the audio side). Reusing them for video filters assumes struct layouts that are version-pinned. A wrong field offset gives silent corruption instead of an error.
**Prevention:** Check what FFmpeg version is pinned in the nimble, and what `graph.nim` binds, before adding calls. Add a smoke test that runs one trivial video graph (`color` -> `scale` -> `buffersink`) in unit tests. Use `av_opt_set`/accessor functions rather than struct fields where possible.
**Phase:** Brand steps phase, plan 1.

### Pitfall 6: Static-library link order and licensing after adding libass stack
**What goes wrong:** `-lavfilter ... -lstdc++` link lines (see `tests/unit_linkerArgs.txt`) are order-sensitive for static builds. Adding `-lass -lfreetype -lharfbuzz -lfribidi` in the wrong order gives undefined-reference storms, only on Windows MinGW or only on macOS. libass and friends are LGPL/MIT/ISC compatible with the existing `--enable-version3`, but check `--enable-gpl` consequences already accepted for x264/x265.
**Prevention:** Add libs to `passL` for all three platforms in one commit, build Windows first, pkg-config `--static --libs` output as the source of the order.
**Phase:** Brand steps phase, plan 1.

---

### Pitfall 7: ONNX Runtime CUDA out-of-memory is an error status, not necessarily a crash, but the arena makes it unpredictable
**What goes wrong:** (MEDIUM, ORT general behavior) A failed device allocation inside `Run()` usually returns an `OrtStatus` with an out-of-memory message, which `checkOrt` turns into a catchable `OrtError`. But failures during **session creation** or cuDNN/cuBLAS handle creation can surface as `CUDNN_STATUS_*`/`CUBLAS_STATUS_ALLOC_FAILED` or, with a driver reset, as a hard crash or `Run()` that hangs. A CUDA error that poisons the context ("sticky" error) makes every later call on that device fail, even after you free memory.
**Grounding:** The mid-run fallback already exists for detection: `recoverFromFailure` (`src/ml/detector.nim:204`) and its caller loop (`src/analyze/faces.nim:707-733`) catch `CatchableError`, close the failed session and reopen on CPU. The v2.0 audit's "OOM does not fall back" refers to the batch/`-j` case and the embedder, not this loop. Verify by test before changing it.
**Real gaps to close:**
1. **ArcFace has no fallback.** `extractEmbedding` (`src/tracking/embeddings.nim:181-186`) swallows `OrtError` and every `Exception` and returns `@[]`. When wired in, a CUDA OOM or lost device on the embedder looks like "no embedding", so tracking silently degrades to IoU-only for the rest of the run, with no notice. Worse, `except Exception` also catches `Defect`s and programming errors (index errors in `preprocessFace`).
2. **Explicit `--gpu cuda` is intentionally fatal** (D-04, `recoverFromFailure` returns false). The batch phase must keep that: a worker that falls back to CPU silently when the user asked for CUDA breaks D-04. Only `auto` falls back.
3. **Recovery does not free the CUDA context.** `reset(d.yunet)` releases the session, but the ORT env still holds the arena of its device until released. If the failure was OOM from sibling workers, retrying CUDA in the same process on the next frame will just OOM again, so the fallback must be sticky (once down, never go back up within the process; the code does this by changing `d.kind`).
**Prevention:**
- Give the embedder the same recovery chain: on `OrtError`, reopen the ArcFace session on CPU once, emit a notice, and keep the track embedding state. Do NOT catch `Exception`; catch `OrtError` only, let defects propagate.
- Keep the fallback loop idempotent and bounded (it is: one step per failure). Add a test with an injected session factory that throws on `run` (the `SessionFactory` seam exists) for both detector and embedder.
- Treat a **crash** (non-zero exit, no Nim exception) in a batch worker as a per-file failure and retry that file once with `--gpu cpu` from the parent. A subprocess boundary is the only defence against sticky CUDA errors; `batch/exec.nim` already isolates workers.
**Detection:** `[gpu] backend:` line changes mid-run; test with `CUDA_VISIBLE_DEVICES` unset and a deliberate 4 GB allocation held by another process.
**Phase:** GPU/batch phase.

### Pitfall 8: Trying to share CUDA sessions across `-j` subprocess workers
**What goes wrong:** ORT sessions and CUDA contexts live in one process. Workers are subprocesses (`src/batch/exec.nim:23` `startProcess`), so a session **cannot** be shared. Options tried in practice: CUDA IPC handles, a server process, or threads. All add large complexity for a CLI.
**Why it happens:** The audit item says "share or cap". Sharing means redesigning workers as threads (breaking the "process isolation; one failed file can't take down the run" decision in PROJECT.md) or building an inference server.
**Recommendation (opinionated):** Cap, don't share. Concretely:
- Compute `gpuWorkers = min(jobs, floor(freeVram / perWorkerBudget))` in the parent, where `perWorkerBudget` = measured per-session VRAM (the ~1.2 GB figure) + headroom. Query free VRAM via `nvidia-smi --query-gpu=memory.free` (the parent already has a probe: `detector.nim:65`, which runs `nvidia-smi --query-gpu=name`), or `cudaMemGetInfo` if the CUDA runtime is loaded.
- Workers beyond the cap get `--gpu cpu` (explicit, per-worker argv), so `-j 8` on a 8 GB card becomes N GPU workers + the rest CPU. Or serialise GPU-bound stages using a cross-process lock (named mutex on Windows, `flock` on Linux/macOS) so only K workers hold a session at once. The lock is simpler and deterministic; the cap is simpler to explain. Pick one; do not do both.
- ArcFace adds a second ~hundreds-of-MB session per worker (resnet100 is 261 MB on disk, more in VRAM with workspace), so the per-worker budget must include it when `--arcface` is on. Re-measure; do not reuse the 1.2 GB number.
**Pitfalls inside the cap:**
- The TOCTOU: N workers started together all read the same "free" figure. Reserve sequentially in the parent and pass each worker its mode in argv.
- `nvidia-smi` missing, multi-GPU boxes (device_id is hard-coded `"0"` in `appendCuda`, `onnx.nim:307-308`), and shared/WDDM GPUs where the desktop and games hold VRAM that changes mid-run. A static budget goes stale; the OOM fallback (Pitfall 7) is still required as the safety net.
- Windows WDDM: VRAM exceeding the physical amount pages to system RAM instead of failing, so the run gets slow without any error. "No OOM" is not "healthy". Log per-worker throughput.
**Phase:** GPU/batch phase. Plan order: (1) backend selection plumbing (template field, flag, env), (2) cap/lock, (3) OOM fallback in worker and parent retry.

### Pitfall 9: Arena and cuDNN memory settings that look like fixes but are not
**What goes wrong:** (MEDIUM, ORT CUDA provider option semantics from general knowledge; confirm in the 1.30.1 docs before relying on them)
- The CUDA EP arena grows by `kNextPowerOfTwo` by default and **never returns memory to the OS** during the session. The ~1.2 GB figure is mostly the arena high-water mark plus the cuDNN/cuBLAS workspace, not the 2 MB YuNet weights. Reducing it means setting `arena_extend_strategy=kSameAsRequested` and/or `gpu_mem_limit` in the provider options, which the code does not set (`onnx.nim:307` sets only `device_id`, `use_tf32`, `cudnn_conv_algo_search`).
- `gpu_mem_limit` caps the **arena only**. cuDNN workspace and CUDA context overhead (~300-500 MB) sit outside it, so a "1 GB limit" still uses more. Do not size the budget from `gpu_mem_limit` alone.
- Setting the limit below what the model needs causes the OOM you are trying to avoid, now as an ORT `Failed to allocate memory` `Run()` error mid-file.
- `cudnn_conv_algo_search` is already `HEURISTIC` (good: the ORT default `EXHAUSTIVE` benchmarks algos with large trial workspaces and spikes memory on the first frame). Do not "tune for speed" back to EXHAUSTIVE. Also `cudnn_conv_use_max_workspace` defaults differ across versions; leave unset or set to 0 deliberately.
- Variable input sizes (YuNet gets frames resized to `scaledW x scaledH`) cause re-planning per shape in cuDNN; keep the model input shape fixed per run.
- `use_tf32=0` is already set, which matters for parity (see `src/ml/parity.nim`). Changing provider options changes outputs; re-run the CUDA/CPU parity check after any option change.
**Prevention:** Measure `nvidia-smi` per-process VRAM with and without `kSameAsRequested` on the RTX 3090 Ti before committing to a number. Put the options behind named constants and document why each is set.
**Phase:** GPU/batch phase, measurement plan before the cap plan.

### Pitfall 10: ArcFace embedder run per detection per frame is too expensive
**What goes wrong:** `updateTracks` (`src/tracking/tracker.nim:96-109`) calls `extractEmbedding` for **every detection on every frame it is given**, each a separate batch-of-1 `Run()` of ResNet100 (a ~261 MB model, the heaviest in the project, roughly 24 GFLOPs per face). At 30 fps with 3 faces that is 90 inferences/s. On CPU it is slower than real time; on GPU it adds a second session (Pitfall 8) and competes with YuNet.
**Prevention:**
- Embed only when it matters: on **new/unmatched** detections and on a **stride** (every N frames) for matched tracks, not every frame. The IoU gate (0.5) already resolves most matches; appearance is needed only for re-identification after occlusion or when two tracks are close.
- Skip the embed when the face is too small (below ~40 px the ArcFace result is noise) or low confidence or blurry; that also protects the smoothed track embedding.
- Reuse the analysis sampling rate. The analysis loop (`faces.nim`) samples at the engagement `analysisRate`, not source fps; make sure the tracker's `maxAge=90` ("3 s @ 30 fps", `tracker.nim:30`) is converted to the real sampling rate. At 5 fps sampling, 90 frames is 18 s of memory, which keeps stale identities far too long and merges different people. This is a unit mismatch hiding in the defaults.
- Batch multiple faces in one `Run` (dynamic batch dimension) only if the pinned model supports it. Check the exported input shape; many arcface exports are fixed batch 1.
**Detection:** Time the analysis stage with and without `--arcface` on the same clip; fail the phase if overhead exceeds a stated budget (set one before coding, e.g. under 30% of stage time on CPU).
**Phase:** ArcFace phase.

### Pitfall 11: ArcFace crop and alignment are wrong, so similarity is meaningless
**What goes wrong:** ArcFace is trained on faces **aligned to 5 landmarks** (similarity transform to a 112x112 template). `preprocessFace` (`embeddings.nim:63-123`) takes the detector's bounding box and does a nearest-neighbour resize (`srcX = x0 + (outX*cropW) div 112`) of an unaligned, non-square crop. Consequences: aspect distortion (a 60x80 box squashed to 112x112), head-tilt not corrected, YuNet boxes include more or less forehead than the training crops, and nearest-neighbour aliasing on 4K frames. Cosine similarity between the same person in different poses can fall below the 0.7 threshold, and different people can score above it.
**Other defects visible in this code:**
- The loop reads `stride` and BGR byte order from `frame.data[0]` (tracker.nim:101-102). The caller must supply a BGR24 buffer. The `AVFrame` the engagement loop has is whatever the decoder emits (YUV420P) or the pooled BGR slot (`slotData(q, idx)`). Passing the wrong `ptr AVFrame` gives garbage embeddings, not an error. Note `updateTracks` takes `ptr AVFrame`, but the face detector works on pooled BGR slots from `framequeue`; there is no AVFrame there. Expect an API mismatch when wiring; change the signature to take a BGR pointer + stride + dims (as `extractEmbedding` does) rather than inventing an AVFrame.
- The pixel offset is computed in `srcY * stride + srcX * 3` with `srcX` up to `x0 + cropW - 1`. The clamp at lines 83-86 keeps it in bounds, but when detections are in **scaled** coordinates (`scaledW x scaledH` in faces.nim) and the buffer is the scaled buffer, correct; if detections are scaled but the buffer is full-res (or vice versa) the crop lands on the wrong region with no error. Pin this with a test using a synthetic image with a known coloured square.
- `ArcFaceRawInput`: the pinned model normalises internally (comment at line 114). Double-normalising (feeding `(x-127.5)/128` to a graph that already subtracts) shifts the distribution and degrades similarity, silently. A single constant guards it; add a golden test: embedding of a fixed crop equals a reference vector computed offline.
- Expand the box (typically 10-20% margin) and square it before resize. Use bilinear/area, not nearest.
**Prevention:** Use YuNet's 5 landmarks (the model outputs them, check `yunet_decode.nim` for whether they are kept) to do a similarity-transform alignment; fall back to the margin-expanded square crop when landmarks are absent. Validate on real data: same person across poses vs different people, plot the similarity distributions, then set the threshold from the data, not from "0.7 per research" (`embeddings.nim:198`).
**Phase:** ArcFace phase, plan 1 (preprocessing and golden vectors) before wiring.

### Pitfall 12: Embedding drift, smoothing and threshold semantics in the tracker
**What goes wrong:**
- **Cost definition vs threshold.** `embeddingThreshold = 0.7` is declared (`tracker.nim:49`) but the cost matrix is `1 - cosine` (assignment.nim:50). Check that the declared threshold is actually used anywhere; a field that nobody reads is the common state of unwired code. If the gate is only `hungarianAssignment(threshold = 1e5)` (tracker.nim:119), appearance never rejects a match and it only re-ranks IoU matches.
- **Drift.** The 0.9/0.1 exponential smoothing (tracker.nim:139-149) is applied **without re-normalising**. After blending, the norm drops below 1, so `1 - cosineSimilarity` (which assumes unit vectors, embeddings.nim:192) is biased low for tracks with many updates. Re-normalise after each blend.
- **Polluting updates.** A bad match (swap during crossing faces) blends the wrong identity into the track at 10% per frame, and then the track "owns" two people. Only update the embedding when the match is high-confidence (IoU high AND cosine high), skip it for small/blurry/profile faces, and keep a small gallery (e.g. best-k) instead of a single mean if swaps still occur.
- **Frame sampling.** The weight 0.1 per update assumes ~30 updates/s; at 5 fps sampling the embedding adapts 6x slower in wall time, and at 1 fps it never converges. Tie alpha to elapsed time.
- **First embedding on a track** is taken from one detection (tracker.nim:143), which may be the worst frame. Delay "confirmed" until `minHits` and seed with the mean of the first few.
- **Mixed cost scales.** IoU cost, appearance cost and the 1e5 "impossible" sentinel are combined; verify weights in `computeCostMatrix` after the first real run. Two speakers with the same IoU region (podcast, side by side with overlapping boxes) is the case that justifies this whole feature, so test on it specifically.
**Prevention:** Build a labelled two-speaker fixture with a crossing/occlusion and assert identity continuity (ID switches = 0) with ArcFace on and, as the control, ID switches > 0 with it off. Without a failing baseline the feature has no evidence that it works.
**Phase:** ArcFace phase, plan 3 (tuning with data). Needs a real-footage fixture; none exists in `resources/`, per the project docs mention only generic test media.

### Pitfall 13: ArcFace model load cost and download path
**What goes wrong:** First `--arcface auto` downloads 261 MB (`resolveArcfaceModel`, D-20). In batch, N workers racing to download the same file corrupt it or all download at once.
**Prevention:** Resolve/download once in the parent before spawning workers (as other up-front checks do) and pass the path; keep SHA-256 verification (it exists). Write to a temp name then atomically rename (check `modelcache.nim` does). Honour the `isAllowedBaseUrl` rule for any override (`modelcache.nim:66` already does).
**Phase:** ArcFace phase, batch integration.

### Pitfall 14: Wiring the embedder into reframe changes behavior of every existing reframe user
**What goes wrong:** `reframe --arcface` is accepted today but does nothing (`reframe.nim:221`). Making it live affects only users who pass it; but wiring it into the *default* tracker path (e.g. `newTracker(modelPath=...)` always) would add a 261 MB model load and ONNX session to every `reframe`/`engage`. Keep it opt-in.
**Prevention:** Keep default off. Keep the IoU-only path byte-identical when `--arcface` is absent (golden test of existing reframe output before/after). Update the "documented no-op" in help text and docs in the same commit.
**Phase:** ArcFace phase.

---

## Moderate Pitfalls

### Pitfall 15: ComfyUI URL allow-list breaks the default local workflow
**What goes wrong:** `isAllowedBaseUrl` (`src/http_client.nim:58`) accepts `https`, or `http` only to exactly `localhost`/`127.0.0.1`/`::1`. ComfyUI is almost always `http://127.0.0.1:8188` (passes) but is also commonly run on another machine on a LAN (`http://192.168.x.x:8188`), in WSL, in Docker (`http://host.docker.internal:8188`) or behind a tunnel. All of those but the https one will now be rejected, a breaking change for existing broll users. The audit lists this as a security fix; the cost is a UX regression.
**Also:** `resolveProvider` (`src/broll/provider.nim:47`) calls `isComfyReachable` on the user URL. Validate before the first request, otherwise the reachability probe itself is the SSRF.
**Prevention:** Validate once at argument parsing, with a clear error that names the rule and the escape hatch. Decide the escape hatch deliberately: an explicit `--allow-insecure-comfy` flag/env for LAN http, not a silent widening of `isAllowedBaseUrl` (shared by social/oauth, where widening is dangerous). Test: `http://localhost.evil.com`, `http://127.0.0.1@evil.com`, `http://[::1]:8188`, `http://127.0.0.1.nip.io`, uppercase scheme, trailing path, credentials in URL (already rejected by the helper).
**Also check:** Redirect following. The client "never follows redirects" for `request`; confirm `get`/`post` in the ComfyUI client do not, or an allowed host can redirect to an internal address. Image/video download URLs returned by ComfyUI in its JSON (`/view?...`) must be built from the validated base, not taken from the response.
**Phase:** Small-fixes phase.

### Pitfall 16: `broll -q` fix flips behavior and cost for current `-q` users
**What goes wrong:** `-q` currently sets face detection off (audit: `broll.nim:215`), which was making `--gpu` a no-op and also making `-q` runs fast. Enabling faces under `-q` means quiet runs now load ORT/YuNet, download the YuNet model (network access in a quiet script, D-20 intends downloads only on explicit actions) and may print backend notices that "quiet" should suppress.
**Prevention:** Decouple "quiet" (output verbosity) from "faces" (analysis); add an explicit `--no-faces` flag for users who relied on the fast path (the audit notes broll has none). Make sure notices (`[gpu] backend:`) respect quiet. A regression test that `-q` output contains no progress/notice lines yet face detection ran.
**Phase:** Small-fixes phase.

### Pitfall 17: Deleting `buffer_pool.nim` breaks the unit-test build, not the product
**What goes wrong:** `src/ml/buffer_pool.nim` has zero product callers but **`tests/unit.nim:1053` imports it** (`import ../src/ml/buffer_pool`), and `unit.exe` links it (`tests/unit_linkerArgs.txt`). Deleting the file without editing the test breaks `nimble test` entirely (all unit tests, not only the pool tests), and CI turns red for an "info" item. Also: the `ml/` coverage threshold (80% per module, v1.1) may move when a covered module disappears.
**Prevention:** Remove the file and its test block together; grep `docs/`, `README`, `honeyclip.nimble` and `.planning` for references. Run `nimble test` afterwards. Stale `*.exe` and `*_linkerArgs.txt` in `tests/` suggest build artifacts are committed or untracked; do not "fix" them in this milestone, but do not confuse them for references when grepping.
**Phase:** Small-fixes phase.

### Pitfall 18: Batch GPU backend selection plumbing diverges from the CLI parser
**What goes wrong:** Templates are converted to CLI args (`toArgs`, "reuses the existing CLI parser", PROJECT.md decision). Adding a template field `gpu` must go through `toArgs` and emit only flags `main.nim` accepts (B1 was exactly this bug). A flag added to batch but not to every subcommand the worker runs (edit, engage, reframe, broll) is rejected by the child or ignored. Also precedence: template field vs `--gpu` flag vs `HONEYCLIP_GPU` env needs a documented order and a test for each pairing. Env var inheritance into subprocesses means a user env var silently beats nothing or everything depending on order.
**Prevention:** Single resolution function in the parent; pass the **resolved** value to children by argv only (not env), print the resolved choice once in the batch header. `--check` should validate the backend (CUDA available?) up front and exit 2, as it does for other prerequisites. Include the resume case: a `--resume` run on a different machine/GPU state must not reuse a recorded backend.
**Phase:** GPU/batch phase, plan 1.

### Pitfall 19: Subprocess worker environment for CUDA DLL search
**What goes wrong:** `prepareCudaSearchPath` mutates `PATH` in-process on Windows (`onnx.nim:282-297`) and `hardenDllSearch` disables CWD search. Workers are separate processes started by `startProcess` with the parent's env; that is fine, but adding a parent-level capability probe (Pitfall 8) that loads the CUDA runtime in the **parent** puts a ~1 GB CUDA context into the parent and then competes with its own children. Probe with `nvidia-smi` (no context), not by creating a session.
**Prevention:** The parent must never create an ORT CUDA session. Add a test/assertion that parent RSS/VRAM stays low.
**Phase:** GPU/batch phase.

### Pitfall 20: Subtitle and audio resampling details for intro/outro
**What goes wrong:** Intro/outro with a different sample rate, layout, or no audio (covered in Pitfall 3) plus:
- Burned captions step runs **before** the intro/outro join (brandsteps.nim order 1-2-3), so caption timing is relative to the main clip and unaffected, which is correct. Do not reorder to "join then caption" without shifting the ASS times by the intro duration.
- `aresample` with `async`/first-PTS compensation: a clip whose audio starts at a non-zero PTS (common after cut) gets a silent gap or a pop at the join. Insert `asetpts=PTS-STARTPTS` and `setpts=PTS-STARTPTS` per input before `concat`.
- Intro/outro with video-only streams or audio-only differences are handled with `anullsrc`; an **outro with audio but a main with none** takes the layout from defaults (48000/stereo, concat.nim:23-24); intended, but test it.
- Re-encoding changes bitrate/quality of the main clip even when no intro is present; skip the step when nothing to do (`anyBrandSteps` exists).
- Subtitle streams and chapters/metadata from the main clip are dropped by a filter-graph re-encode (the old external ffmpeg also dropped them via `-map`). v2.0 chapters are exported "to MP4". If brand steps run after chapter embedding, chapters are lost. Verify order and `-map_chapters` equivalents (copy chapters/metadata explicitly in the libav muxer setup).
**Phase:** Brand steps phase.

### Pitfall 21: Windows-specific hazards in replacing the output file
**What goes wrong:** Library path keeps files open (muxer, AVIOContext). On Windows, `moveFile(tmp, final)` after `avformat_free_context` but with a leaked handle (an error path that skipped `avio_closep`) fails with a sharing violation and the existing `replaceOutput` restore logic then runs on a half-written file. Antivirus/indexers also hold new mp4 files briefly.
**Prevention:** Use `defer`/RAII wrappers for every `AVFormatContext`/`AVFilterGraph`/`AVFrame` (Nim `=destroy` hooks, like `OrtEnv` already does), close everything before `replaceOutput`, and retry the move with a short backoff on Windows. Test error paths (inject failure after muxer open) and assert no temp files remain (`cleanTmp`).
**Phase:** Brand steps phase.

### Pitfall 22: Memory/FFI hazards when calling libav from Nim
**What goes wrong:** Nim ARC/ORC with raw `ptr AVFrame`: frames not unref'd per loop iteration, packets not unref'd after `avcodec_send_packet`, `av_buffersink_get_frame` frames reused without `av_frame_unref`. A leak per frame at 4K is ~12 MB, so a 1-minute 30fps clip leaks 20 GB. The v2.0 "peak memory reporting" feature will show it, use it as the regression gauge. Hardware-accelerated encoders (`videoEncodeArgs`, hardware encoders for proxies) have the external CLI choosing the encoder; in-process you must choose encoder, bitrate/CRF, pix_fmt, profile and `global_header` flag (needed for MP4/MOV, otherwise players show no video or `avcC` is missing) yourself. `videoEncodeArgs(tmp)` encodes container-dependent choices (WR-13); port those exactly and add a ffprobe-based assertion for codec, profile, pix_fmt, and faststart (`+faststart` moves moov; losing it is a regression for social upload).
**Prevention:** Port `videoEncodeArgs`/`audioEncodeArgs` outputs into a struct and test parity against it. Run peak-memory check on the 4K fixture.
**Phase:** Brand steps phase.

---

## UAT Pitfalls (phase 5 of the milestone)

### Pitfall 23: Live social posting is public and irreversible
**What goes wrong:** Running real UAT against YouTube, TikTok and Instagram from the owner's real accounts publishes content to the owner's audience, may trigger spam/automation flags, and cannot be fully undone (TikTok/Instagram deletion via API is limited; Instagram Reels needs a public video URL, which may leave test media hosted publicly).
**Prevention (platform specifics, MEDIUM/LOW, verify current API terms before running):**
- YouTube: upload with `privacyStatus=private` (or unlisted) and delete afterwards through the API/Studio. Unverified API projects can be forced to private anyway. Quota: an upload costs about 1600 quota units of the default 10,000/day (verify), so UAT of scheduling and retries can exhaust a day.
- TikTok: Direct Post from an **unaudited** app can only post as private (`SELF_ONLY`) to the developer's own account and is limited; this is a safe default, record it as the expected result, not a failure. Do not attempt to get the app audited as part of this milestone.
- Instagram: needs a Business/Creator account linked to a Facebook Page and a publicly reachable video URL; there is no private/draft mode via the API, so UAT will publish. Use a throwaway test account, or **record as not run** and hand to the user. Rate limits are per-account per 24 h.
- Use a dedicated test account/channel for all three. Never run posting UAT against production tokens in `~/.honeyclip`/the token store; use a separate config dir.
- Add a `--dry-run`/mock-endpoint pass (mocks exist in `tests/social_e2e/`) and make the live run a separate, manual, one-shot checklist item, not an automated test.
- Never leave scheduled posts queued after UAT; list and cancel them in the checklist.
**Phase:** UAT phase. Mark live-posting checks `record for user` by default, per the milestone goal ("run what can run, record the rest").

### Pitfall 24: Real AI API UAT costs money and leaks content
**What goes wrong:** Veo B-roll, ElevenLabs enhancement and TTS, and any cloud audio fallback bill per call; a retry loop or a UAT of "cost gate" paths that actually proceeds can spend real money. Test clips uploaded to a vendor leave the machine (privacy), and ElevenLabs voice cloning/TTS has per-character quotas.
**Prevention:** Use the cost gates themselves as the test (the gate should stop before spend: assert the prompt appears and abort). Cap UAT spend explicitly (provider-side budget limit or a tiny prompt: 1 short clip, 4-second B-roll, a one-sentence TTS). Use scrap media with no personal content. Record the actual cost in the UAT file. Keys come from env vars, never committed to `.planning/` UAT notes; scrub logs before commit.
**Phase:** UAT phase.

### Pitfall 25: Hardware UAT that cannot run here is easy to mark "pass" by accident
**What goes wrong:** Mac CoreML, Intel Mac notice, and Linux CUDA cannot be run on this Windows box. The temptation is to mark them verified from code reading (the audit did "verified in code").
**Prevention:** Each hardware check gets an explicit status: `ran on <machine>`, `not run: needs <hw>`, with exact commands and expected `[gpu] backend:` line for the user to run. Reuse the CI runners only if a Linux GPU runner exists (none documented; the self-hosted runners are CPU WSL). Linux CUDA via WSL2 on this very Windows machine is possible only with the WSL CUDA driver and a Linux build of honeyclip + ORT; record as "possible via WSL2, not the same as native Linux CUDA".
**Also:** The CPU/CUDA parity tolerance (`parity.nim`, "Tunable after the first CUDA run") is a UAT item that can change a threshold; keep thresholds in one place and re-run parity if provider options change (Pitfall 9).
**Phase:** UAT phase.

### Pitfall 26: UAT discovering bugs in a phase with no fix budget
**What goes wrong:** Hands-on UAT of phases 19-24 and 26 will find defects (the v2.0 re-audit did). A verification-only phase has no slack, so findings either get ignored or balloon the milestone.
**Prevention:** Run UAT **last** but leave a gap-closure plan slot (`/gsd:plan-phase --gaps` style) and triage rule up front: blocker (wrong/destructive output) fixed in-milestone; cosmetic recorded to the next milestone. Order UAT so the checks affected by v2.1 changes (GPU, brand steps, broll) run after those phases, not before, or they must be redone.
**Phase:** Roadmap structure (UAT last, with a gap-closure slot).

---

## Minor Pitfalls

### Pitfall 27: `except Exception` swallowing and "silent no-op" legacy
`extractEmbedding` returns `@[]` on any `Exception`; `runBrandSteps` returns a notice string for skipped steps. When moving to libav, an unhandled `avfilter` error code must become a visible `fail(step, msg)` with `av_strerror` text, not a notice. Prevention: map every negative `AVERROR` to a message; test with a corrupt input (v2.0 debt: corrupt input reports "Input file doesn't exist", `edit.nim:257`; do not copy that pattern).

### Pitfall 28: Nim DLL/lib copy rules on Windows for ONNX Runtime
`nimble make` copies ORT DLLs beside `honeyclip.exe` and prints a spurious "Failed to execute task" even on success (CLAUDE.md). Do not treat that message as a signal in new CI checks, check the output files instead.

### Pitfall 29: Docs not updated with behavior changes
The audit lists "setup docs don't mention external ffmpeg". After moving brand steps in-process, remove the external-ffmpeg requirement from docs and `--check`, but keep `HONEYCLIP_FFMPEG` working for the other callers (`clips.nim`, `meta.nim`, `reframe.nim`, `caption.nim` all still use `ffmpegBin()`): the **external ffmpeg dependency does not go away** for those commands, so do not tell users it is no longer needed unless those are migrated too. Scope the claim to brand steps.

---

## Phase-Specific Warnings

| Phase topic | Likely pitfall | Mitigation |
|-------------|---------------|------------|
| Brand steps on libav* | Filters/libass not in the build (P1, headline), concat params (P3), `ass` path escaping and fonts on Windows (P4), link order (P6), output file replace on Windows (P21), frame leaks and encoder parity (P22), chapters lost (P20) | Build plan first; filter-availability unit test; golden A/B vs external ffmpeg; mismatched-input fixtures; keep fallback until all 3 OSes pass |
| ArcFace wiring | Crop/alignment (P11), per-frame cost (P10), drift/threshold/normalisation (P12), AVFrame vs BGR signature (P11), opt-in default (P14), model download race (P13) | Golden embedding vectors; stride + new-detection-only embedding; two-speaker crossing fixture with an ID-switch metric; threshold from data |
| Batch GPU backend + sessions | Cannot share across processes (P8), arena/cuDNN settings (P9), OOM semantics and sticky errors (P7), template vs flag vs env plumbing (P18), parent must not hold CUDA (P19) | Cap or lock, not share; parent probes via nvidia-smi; explicit `--gpu cuda` stays fatal; retry failed worker on CPU from parent |
| OOM fallback | Embedder swallows errors silently (P7) | Same recovery chain as detector; catch `OrtError` only |
| `broll -q` | Behavior/cost change for quiet users (P16) | Add `--no-faces`; decouple quiet from faces |
| ComfyUI allow-list | Breaks LAN/WSL/Docker users, probe-before-validate (P15) | Validate at parse; explicit opt-in escape hatch; do not widen shared `isAllowedBaseUrl` |
| Remove `buffer_pool.nim` | `tests/unit.nim:1053` imports it (P17) | Delete file and test block together; run `nimble test` |
| UAT | Public irreversible posting (P23), API cost (P24), hardware not available (P25), findings with no budget (P26) | Private/unlisted/test accounts; spend caps; explicit "not run" status; UAT last with a gap slot |

## Recommended ordering implication for the roadmap

1. Small fixes first (cheap, independent; P15-P17).
2. GPU/batch (P7-P9, P18-P19) before ArcFace, because ArcFace adds a second CUDA session and needs the cap and fallback in place.
3. ArcFace (P10-P14), starting with offline golden vectors and a labelled fixture.
4. Brand steps on libav* (P1-P6, P20-P22) is the largest and riskiest: it starts with a rebuild of FFmpeg on three platforms. Run it in parallel with 2-3 if possible, or start the build change first so rebuild time (1-2 h per platform) is not on the critical path. It needs deeper phase-level research (libass static build on MinGW).
5. UAT last, with a gap-closure slot (P26).

## Research flags
- Brand steps: **needs deeper research** (libass static build on MinGW/macOS, font provider, FFmpeg version/binding state of `graph.nim`).
- GPU cap: **needs a measurement spike** (per-session VRAM with ArcFace, `arena_extend_strategy`/`gpu_mem_limit` effect on ORT 1.30.1). Confirm option names in the 1.30.1 docs.
- ArcFace: **needs data** (labelled footage, 5-landmark alignment availability in the YuNet decode).
- Small fixes, UAT: standard, no research.

## Confidence

| Area | Confidence | Basis |
|------|------------|-------|
| Filter whitelist / libass absence | HIGH | `honeyclip.nimble:1166-1186`, grep for libass found nothing, `buildWatermarkGraph`/`buildJoinGraph`/`buildASSFilter` read |
| Existing OOM fallback and gaps | HIGH | `detector.nim:204`, `faces.nim:707`, `embeddings.nim:181` read |
| ArcFace preprocessing/tracker defects | HIGH | `embeddings.nim`, `tracker.nim` read; threshold use in `assignment.nim` only partially read, verify |
| ORT arena/gpu_mem_limit/cuDNN semantics, OOM behavior | MEDIUM | General knowledge, not re-verified against 1.30.1 docs this session |
| libass font providers on Windows, concat/libavfilter API behavior | MEDIUM | General FFmpeg knowledge; verify in phase research |
| Social platform UAT restrictions (quotas, private-only, IG no private mode) | LOW-MEDIUM | General knowledge; platform policies change, verify before the run |

## Sources
- Code read: `honeyclip.nimble`, `src/batch/brandsteps.nim`, `src/batch/exec.nim`, `src/brand/concat.nim`, `src/brand/watermark.nim`, `src/render/captions.nim`, `src/util/exe.nim`, `src/ml/{onnx,detector,buffer_pool}.nim`, `src/analyze/faces.nim`, `src/tracking/{tracker,embeddings}.nim`, `src/http_client.nim`, `tests/unit.nim`, `.planning/PROJECT.md`, `.planning/milestones/v2.0-MILESTONE-AUDIT.md`
- No external documentation was fetched in this pass; ORT, libass and platform-API claims are flagged by confidence above.
