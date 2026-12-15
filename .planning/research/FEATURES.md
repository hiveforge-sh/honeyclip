# Feature Landscape: v2.1 Hardening

**Domain:** Nim video CLI (honeyclip), closing v2.0 debt. No new features.
**Researched:** 2026-12-15
**Scope:** Expected user-visible behavior of each fix, plus the UAT catalog.
**Confidence:** Code and planning-file facts are HIGH (read directly). Behavior recommendations (thresholds, defaults, naming) draw on general CLI and ML conventions, not on external sources checked this session, so they are MEDIUM, and LOW where marked.

---

## 1. ArcFace re-identification in speaker tracking

### Current state (verified in code)
- `FaceTracker.updateTracks` (`src/tracking/tracker.nim:62`) is a complete DeepSORT-style pipeline: Kalman predict, embeddings, IoU+appearance cost matrix, Hungarian, track create and delete. It has no caller in `src/`.
- `reframe --arcface` is parsed and only prints a notice (`src/cmds/reframe.nim:220-224`). The embedder loader (`src/tracking/embeddings.nim`) already uses `loadModelWithProviders` and takes the detector's backend. The 261 MB model is pinned and SHA-256 verified (`modelcache.nim` ArcFaceSpec).
- `updateTracks` extracts embeddings for every detection on every frame, from a raw `ptr AVFrame` assumed to be BGR (`frame.data[0]`, `linesize[0]`). Reframe's face pass runs through the pooled frame queue (`faces.nim`: decode thread, then main thread detect then release), so the tracker has no frame access today.

### Table stakes (users expect this once `--arcface` is accepted)
| Behavior | Why expected | Complexity | Dependency |
|----------|--------------|------------|------------|
| `--arcface auto\|PATH` actually changes tracking, and the log says which backend the embedder ran on (`[gpu] arcface: cuda ...`) | The flag is documented and users saw a notice saying it does nothing | Med | `updateTracks` call site in the reframe path; `lastBackendDecision().backend`; restore the ArcFace backend log removed by WR-11 |
| Same person keeps the same track/speaker ID after a hard cut or a 1-5 s occlusion (turn away, walk off and back) | This is the only reason to pay for embeddings; IoU-only tracking loses identity at any gap | Med | `Track.embedding` (types.nim:14); `computeCostMatrix` appearance term; track max-age (stale deletion) must outlive the typical gap, or lost tracks must go to a gallery |
| Reframe follows the speaker, not the nearest box: after a re-ID the crop continues on the same person with a smooth pan, with no snap and no switch to another face | Reframe's core value is speaker-centered output | Med | reframe strategy code in `src/reframe/compositor.nim` and `cmds/reframe.nim`; must key on track ID, not on per-frame face index |
| Graceful degradation: model missing, download refused, or load fails gives an info line and IoU-only tracking, exit 0 | `tracker.embedderError` already models this; `--arcface` must never make reframe fail on an optional model | Low | `newTracker` already returns `embedderError` |
| No download without opt-in (261 MB): only `--arcface auto` fetches, with a size notice | Current modelcache comment states this; keep it | Low | `ensureModel(ArcFaceSpec, allowDownload)` |
| Deterministic, cacheable results: ArcFace on/off and model id enter the face-cache key | Otherwise a cached IoU-only run is served to an ArcFace request | Low-Med | `toCacheArgs(params, detectorId(det))` in faces.nim |
| Frame ownership is correct: embeddings are computed from a frame the tracker may read, in the same RGB/BGR order the preprocessing expects | A pooled slot may be recycled; wrong channel order silently lowers match quality (`ArcFaceRawInput` is a known pitfall) | Med | framequeue slot lifetime; `embeddings.nim` preprocess |

### Differentiators (optional, only if cheap)
| Feature | Value | Complexity | Notes |
|---------|-------|------------|-------|
| Embed only new or unmatched detections, plus a refresh every N frames | An r100 forward pass per face per frame is the dominant cost; a 4K clip would crawl | Med | Changes `updateTracks` step 2. Strongly recommended. Without it ArcFace is a measurable slowdown, and users will blame `--arcface` |
| Running-average (EMA) embedding per track plus a small lost-track gallery (last N embeddings) | Better re-ID after long occlusion | Med | Needs `Track` changes. Defer unless the fixture clip fails the occlusion test |
| `--arcface-threshold` (cosine) | Tuning knob for unusual footage | Low | Optional. Ship a good default instead |
| Per-run summary: `tracks: 3 (re-identified 2 times)` | Makes the feature observable and gives the UAT something to assert | Low | Cheap, high verification value |

### Anti-features
| Anti-Feature | Why avoid | Instead |
|--------------|-----------|---------|
| Auto-enable ArcFace by default | 261 MB download and a heavy model by default breaks "works offline, small" | Keep opt-in via `--arcface` |
| Naming or identifying people across files (persistent identity DB) | Privacy and scope creep; PROJECT.md out-of-scope style | IDs stay file-local ("speaker 1") |
| Emotion or attribute inference from embeddings | Listed Out of Scope | n/a |
| Silent no-op flags | The current defect | Fail soft but say what happened |

### Recommended defaults (LOW to MEDIUM confidence, verify on a fixture)
- Appearance match: cosine similarity roughly 0.4-0.5 or higher counts as same person for ArcFace r100 face crops. Pick the value from a fixture, not from this note.
- Max-age for lost tracks: 3-5 s rather than frames, so it works at any fps.
- Fixture required: a clip with two speakers, a cut, and an occlusion. Assert ID continuity. This is also the regression test.

### Existing-code dependencies
`tracker.nim`, `embeddings.nim`, `assignment.nim`, `faces.nim` (frame queue; detection happens off the main thread), `reframe.nim` (flag plus strategy), `modelcache.nim`, `backend.nim`. **Highest-risk item of the milestone:** it needs a design decision on where tracking runs relative to the decode and detect queue. Recommend a dedicated phase with a short design spike.

---

## 2. Batch GPU backend choice, CUDA session sharing and capping, OOM fallback

### Current state
- `batch` has `-j/--jobs N` (default CPU cores), no GPU selection. Each engage worker is a subprocess that opens its own CUDA session at ~1.2 GB (Phase 26: 1262-1354 MiB measured on the RTX 3090 Ti).
- Single-command GPU: `--gpu auto|cuda|coreml|cpu` on engage, reframe, analyze, chapters, clips, broll. Explicit unavailable choice exits non-zero. `auto` never raises. Unknown value exits 1.
- Existing env var convention: `HONEYCLIP_ORT_DIR`, `HONEYCLIP_ORT_CPU`, `HONEYCLIP_ARCFACE_MODEL`.
- Inference-time OOM (after the session opened) does not fall back. Only load-time failure retries on CPU or libfacedetection.

### Table stakes
| Behavior | Why expected | Complexity | Notes |
|----------|--------------|------------|-------|
| `batch --gpu auto\|cuda\|coreml\|cpu` with the same values and error text as the single commands | Parity with every other command | Low | Forward as `--gpu` through `toArgs` to workers; the existing parser is reused |
| Template key `gpu = "auto"` (same name and values as the flag) | TOML templates already mirror CLI flags ("TOML to CLI args" decision) | Low | Add to template schema, `toArgs`, and `--check` validation (reject unknown values up front, exit 2) |
| Env `HONEYCLIP_GPU` | Matches the `HONEYCLIP_*` family; useful for CI and servers | Low | |
| Precedence **flag > env > template > default (auto)**, logged once at start: `[batch] gpu: cuda (from --gpu)` | Standard CLI convention (flag beats env beats config file). Consequence: a template cannot override an operator's env. Document that. | Low | Resolve once in the batch parent, then pass the final value explicitly to workers so all workers agree |
| `--check` validates the GPU choice (explicit `cuda` unavailable fails before any file is processed) | Existing up-front check design | Low-Med | Run `resolveBackend` once in the parent; do not open a session there |
| CUDA sessions bounded at the batch level, not per worker | Unbounded ~1.2 GB x N is the defect | Med | See defaults below |
| Inference OOM falls back to CPU and the file still completes, with one warning line | Users expect a long batch to survive; losing a file hours in is the worst outcome | Med | Catch ORT run failure (not just load), rebuild the detector on CPU, continue from the current frame; results stay within parity tolerance (CPU and CUDA matched, 0 mismatches, cosine 0.9999999) |
| Batch summary mentions fallbacks: `2 files fell back to CPU (CUDA out of memory)` | Silent fallback hides a perf cliff | Low | Exit code stays 0 for a successful fallback |

### Concurrency defaults (MEDIUM/LOW; tune on the 3090 Ti)
- YuNet is tiny and the pipeline is decode-bound, so GPU concurrency beyond a few sessions buys nothing. Recommend a **default cap of 2 concurrent CUDA sessions**, regardless of `-j`. Workers beyond the cap run on CPU for that file, with a log line (`[gpu] cuda slots busy, using cpu`), or wait. Prefer CPU fallback over waiting, since CPU detection is proven identical and the decode work proceeds anyway.
- Optional `--gpu-jobs N` (or env `HONEYCLIP_GPU_JOBS`) overrides the cap. 0 means "all workers CPU".
- Sharing a single session across subprocess workers is not possible (ORT sessions are per-process). Real "sharing" would need a threaded design or an inference server. Treat that as out of scope and cap sessions instead. This matches the subprocess-isolation decision in PROJECT.md.
- Implementation shape: a cross-process slot counter (lock files in a batch temp dir, one per slot; works on Windows and POSIX without new dependencies). A crashed worker must not leak a slot, so use OS-released locks or a pid check.
- Apple CoreML: cap likewise (unified memory). Use the same mechanism.

### Differentiators
| Feature | Value | Complexity |
|---------|-------|------------|
| Free-VRAM-aware cap (query device memory, allow floor(free / 1.5 GB)) | Self-tunes across GPUs | High; needs a CUDA query not in ORT's C API. Skip. Static cap is enough |
| Run face pre-step for all files once, serialised, then edit workers | Eliminates contention | Med; changes batch architecture. Skip |

### Anti-features
| Anti-Feature | Why avoid | Instead |
|--------------|-----------|---------|
| Template overrides explicit flag | Violates precedence expectations | flag > env > template |
| Failing the batch on OOM | Loses the whole run | Fall back and report |
| Retrying OOM on the same GPU in a loop | Thrashes | One fallback per file, then stay on CPU for the rest of that file |
| Silent `auto` to CPU switch with no log | Perf cliff invisible | Already logs `[gpu] backend:`; keep |

### Existing-code dependencies
`src/cmds/batch.nim` (flag parse, `jobs` at line 12/46), batch template schema and `toArgs` (`src/batch/*`), `src/ml/backend.nim` (`resolveBackend`, `parseGpuChoice`), `src/ml/detector.nim` (fallback facade; add run-time OOM retry), `src/ml/yunet.nim`, `onnx.nim`. Tests: `t_backend`, `t_detector` already have the fallback-chain pattern to extend.

---

## 3. Brand steps on the built-in FFmpeg

### Current state
Watermark, intro/outro (re-encoded to match) and burned captions run in `brandsteps.nim` via an external `ffmpeg` (beside honeyclip or on PATH). `batch --check` refuses up front with exit 2 when none is found. Setup docs do not say so.

### Table stakes
| Behavior | Why expected | Complexity | Notes |
|----------|--------------|------------|-------|
| A user with only `honeyclip` installed (no ffmpeg on PATH) gets a correctly branded batch | The binary already links FFmpeg; needing a second one is surprising | Med-High | Either use the linked libs (filter graph via libavfilter) or re-invoke honeyclip's own pipeline. Decide in the phase; subprocess-to-self avoids a large libav rewrite |
| Output identical (within encoder determinism) to the old external-ffmpeg path | Existing verified behavior (live branded batch: intro plus 2.02 s clip gave 4.03 s) must not regress | Med | Keep the Phase 25 live batch as the regression test |
| Required filters and codecs exist in the curated build (overlay, scale, concat or movie, subtitles/ass, libx264, aac) | The build deliberately disables codecs and may omit `libass` or `overlay`-class filters | Med | Check `honeyclip.nimble` disabled lists early. This is the main risk |
| `--check` no longer errors on missing ffmpeg; message only if the built-in lacks something | Removes the exit-2 trap | Low | |
| Docs no longer instruct installing ffmpeg for brand templates | Documentation debt called out in the audit | Low | |

### Differentiators
| Feature | Value | Complexity |
|---------|-------|------------|
| Optional escape hatch `HONEYCLIP_FFMPEG=path` for users who want a system ffmpeg | Debuggability | Low; keep only if already present |

### Anti-features
Do not bundle or download a second ffmpeg; do not change the brand-steps-after-edit decision (that is a Revisit item, but the milestone fixes the binary dependency only).

### Dependencies
`src/brand/*`, `brandsteps.nim`, `src/av.nim` (bindings), `honeyclip.nimble` codec flags. **Research flag:** confirm filter availability in the built FFmpeg before planning. This could grow to High complexity if libass or the concat path is missing.

---

## 4. Small fixes

| Fix | Expected behavior | Complexity | Notes |
|-----|-------------------|------------|-------|
| `broll -q` keeps face detection | `-q` suppresses progress output only. `--gpu` works under `-q`. Faces on unless an explicit off switch. `broll` has no `--no-faces` today, so `-q` was the only (accidental) off | Low | `broll.nim:215` passes `useFaceDetection=false`; change to true. Do not add a `--no-faces` flag unless trivially consistent with other commands (they use `--no-faces`; adding it is a reasonable table stake for parity, Low) |
| ComfyUI base URL checked with `isAllowedBaseUrl` | `https` always allowed; plain `http` only for loopback. **UX trap:** `http://192.168.x.x:8188` (a ComfyUI box on the LAN) will be rejected, and the default `http://127.0.0.1:8188` passes. Error must name the rule and the offending URL, not just "invalid" | Low-Med | Decide: strict (consistent with ElevenLabs, TikTok, etc.) with a clear message, or an explicit opt-in such as `--allow-insecure-url`. Recommend strict plus the opt-in only if users report LAN setups. Validate at startup, before any work, with exit 2 |
| Remove orphaned `src/ml/buffer_pool.nim` | No behavior change; build and tests still pass | Low | Remove its tests and imports. Also fix stale PERFORMANCE.md line 341 ("CUDA is for result parity and ArcFace") and decide that text after item 1 lands |

Carried info items (optional, not in scope unless trivial): bare `batch` prints one-line help with exit 0; corrupt input reports "Input file doesn't exist" (edit.nim:257).

---

## 5. UAT catalog

The brief says 20 checks across 7 files. Reading the files gives more granular items, so counts below are by item as written in the files. The grouping that gets close to 20 is the "verification-file human items" (3+4+4 for phases 19-21, 3 each for 22-23, and 3 sections for 26, with phase 24 as one file of 14). Pin the final count when writing the UAT plan.

**Machine key:** WIN = this Windows PC (RTX 3090 Ti), WSL = WSL2 Ubuntu on the same PC (CUDA passthrough exists, so a Linux CUDA run is possible but is WSL2, not bare metal; note that in the record), MAC = needs a Mac, ACCT = live account or paid key.

### Phase 19: `19-VERIFICATION.md` (3 items)
| # | Check | Where | Notes |
|---|-------|-------|-------|
| 19-1 | Watermark position, scale, opacity on output | WIN | Needs human eyes on the video. Must run after fix 3 so it tests the built-in FFmpeg |
| 19-2 | Intro/outro order (intro, main, outro) | WIN | Playback check. Duration already measured, order is visual |
| 19-3 | Caption preset font/size/color/position | WIN | Visual. Caption bottom margin is fixed at 150 px (known) |

### Phase 20: `20-VERIFICATION.md` (6 items)
| # | Check | Where | Notes |
|---|-------|-------|-------|
| 20-1 | Proxy created at `video_proxy.mp4` | WIN | Scriptable |
| 20-2 | Speed 2-3x realtime | WIN (done) | Measured 2026-12-15: 8.5x on CPU. Record as measured, and mark PREV-02 Complete in REQUIREMENTS.md |
| 20-3 | Live progress with speed factor | WIN | Needs a real terminal, not a pipe |
| 20-4 | Hardware encoder selection (nvenc / videotoolbox / libx264) | WIN (libx264 log, and nvenc if the built FFmpeg has it; on Windows the doc says libx264) / WSL (nvenc) / MAC (videotoolbox) | Split by platform. Mac part is MAC |
| 20-5 | `-o /custom/path/preview.mp4` | WIN | Scriptable |
| 20-6 | `-q` quiet mode | WIN | Scriptable |

### Phase 21: `21-VERIFICATION.md` (4 items)
| # | Check | Where | Notes |
|---|-------|-------|-------|
| 21-1 | `broll --help` lists all 7 flags, exit 0 | WIN | Scriptable |
| 21-2 | `python tests/test_broll.py` after `nimble make` (3 OK, 1 skipped) | WIN | Scriptable |
| 21-3 | Live render with ComfyUI (`--workflow wf.json --render`), original audio kept, sidecar written | WIN (local ComfyUI on the 3090 Ti; no account) | Needs ComfyUI installed and a workflow JSON. Free but heavy setup. Re-run `broll -q` after fix 4 |
| 21-4 | Veo run (`--backend veo --yes`) and no key text in output or logs | ACCT (Gemini key with Veo access, paid) | Key leakage check: grep captured output and logs for the key |
| (21-0) | No backend: `broll --backend auto` exits non-zero naming ComfyUI/GEMINI_API_KEY | WIN | In frontmatter, scriptable |

### Phase 22: `22-HUMAN-UAT.md` (3 items; 2 already resolved)
| # | Check | Status | Where |
|---|-------|--------|-------|
| 22-1 | Local DeepFilterNet backend | passed 2026-10-28 (measured, not listened to) | WIN (done) |
| 22-2 | ElevenLabs Voice Isolator plus cost prompt | skipped (no key) | ACCT |
| 22-3 | Listening test and long-file chunking | passed 2026-12-11 for the ffmpeg backend (synthetic). Neural backend listening still open, and a real >1 h file | WIN. Needs the DeepFilterNet venv rebuilt. Open observations (fixed -30 dB silence threshold; -17.4 vs -16 LUFS) are documented, not blockers |

### Phase 23: `23-HUMAN-UAT.md` (3 items, all pending)
| # | Check | Where | Notes |
|---|-------|-------|-------|
| 23-1 | Piper install, `--download-voice en_US-lessac-medium` (size shown, md5 verified), listed, audible WAV | WIN | Local and free. Needs a listen |
| 23-2 | Ducking: original dips under narration, recovers | WIN | Listen |
| 23-3 | ElevenLabs live TTS plus cost prompt (wait before answering, tests keep-alive socket reuse WR-01) | ACCT | Same key as 22-2. Do both in one session |

### Phase 24: `24-HUMAN-UAT.md` (14 items, all pending)
| # | Check | Where |
|---|-------|-------|
| 24-1 | YouTube login | ACCT (Google Cloud project, own client id/secret) |
| 24-2 | YouTube private upload with metadata; `--dry-run` first | ACCT. Dry run alone is WIN |
| 24-3 | YouTube scheduled publish (`--at`, time zone) | ACCT |
| 24-4 | TikTok login (OAuth endpoints ASSUMED) | ACCT (TikTok developer app) |
| 24-5 | TikTok Direct Post and link format (ASSUMED) | ACCT |
| 24-6 | TikTok unknown-status message (hard to force) | ACCT; optional |
| 24-7 | Instagram login and `/me/accounts` discovery (ASSUMED) | ACCT (Business/Creator account plus Facebook Page, Meta app) |
| 24-8 | Instagram publish rules and Reel permalink; delete afterwards | ACCT |
| 24-9 | Queue: `--at`, `post list`, `queue run`, cancel, past time rejected | WIN. Logic runnable with a mock or any one live account; fully mock-testable |
| 24-10 | OS scheduler end to end (Task Scheduler every 5 min, late run reporting) | WIN plus one live account (or a mock endpoint) |
| 24-11 | Clean-machine HTTPS (only exe plus listed DLLs plus `cacert.pem`; rename cacert to test the hint) | WIN. A clean folder on this PC approximates a second PC; PATH must hide Git/Nim. Login reaching the Google consent page needs only a client id |
| 24-12 | Phase 21-23 HTTPS features with fresh `nimble make` binary (ElevenLabs list, Gemini/Veo request, Piper voice download) | Piper download is WIN. ElevenLabs/Gemini are ACCT (a rejected auth is acceptable per the check) |
| 24-13 | POSIX token file mode 600 and `python tests/test_social.py` POSIX test | WSL (POSIX semantics on ext4; do not use `/mnt/c`). Mac not required |
| 24-14 | Logout and revoke at Google | ACCT (follows 24-1) |

Items 24-4, 24-5, 24-7, 24-8 carry ASSUMED endpoints/fields. Expect code or doc corrections, so plan a fix-up allowance in the UAT phase.

### Phase 26: `26-HUMAN-UAT.md` (3 sections, 13 steps)
| # | Check | Where | Notes |
|---|-------|-------|-------|
| 26-1 | CoreML on Apple Silicon (5 steps: fetchort, `--gpu coreml`, `compare_backends.sh`, timings, `--gpu auto`) | MAC (Apple Silicon) | Cannot run here. Record as handed to user |
| 26-2 | Intel Mac notice (fetchort message, libfacedetection fallback, `--gpu coreml` exits non-zero) | MAC (Intel) | Cannot run here. Lower priority; Intel Macs are legacy |
| 26-3 | Linux with NVIDIA: build, `--gpu cuda`, `compare_backends.sh`, `GPU=cuda peakmem_4k.sh`, libfacedetection fallback | WSL (CUDA 12.8+, cuDNN 9 inside WSL) as a stand-in; bare-metal Linux preferred | Steps 1-4 plausible on WSL2 with NVIDIA's WSL driver. Step 5 (`engage` with whisper, `HONEYCLIP_ORT_DIR=/nonexistent` fallback) runs on WSL with no GPU needed. Note: a full FFmpeg source build in WSL takes 1-2 hours |

### Summary of who can run what
| Bucket | Items |
|--------|-------|
| Runnable now on WIN, scripted | 20-1, 20-5, 20-6, 21-1, 21-2, 24-9 (mock), 24-11, 24-2 dry run |
| WIN but needs a human to look or listen | 19-1, 19-2, 19-3, 20-3, 23-1, 23-2, 22-3 neural listen |
| WIN, extra local setup | 21-3 (ComfyUI), 22-3 (DeepFilterNet venv) |
| WSL (Linux on the 3090 Ti) | 26-3, 24-13, 20-4 (nvenc, if enabled in the build) |
| Done already | 20-2, 22-1, 22-3 (ffmpeg part) |
| MAC required | 26-1, 26-2, 20-4 (videotoolbox) |
| Live accounts / paid keys | 21-4 (Gemini/Veo), 22-2 and 23-3 (ElevenLabs), 24-1..8, 24-10 (live), 24-12 (APIs), 24-14 |

Recommended UAT phase shape: three sub-lists. (a) Agent-runnable on WIN/WSL, run and record. (b) Visual/audio checks, prepare commands and a results sheet for the user. (c) Mac and account checks, recorded as "handed to user, pending" with exact commands. Run 19-x, 21-3 and the brand checks after fix 3 and fix 4 land, so UAT tests the final code.

---

## Feature Dependencies

```
Fix 4a (broll -q keeps faces) -> 21-3 live broll UAT, --gpu under -q
Fix 3 (built-in FFmpeg)       -> 19-1/19-2/19-3 brand UAT, batch --check changes
Fix 2 (batch GPU)             -> independent of ArcFace; reuse backend.nim, detector.nim
Fix 1 (ArcFace)               -> after fix 2 only if both change detector.nim/faces.nim (sequence to avoid merge conflicts)
Fix 4c (remove buffer_pool)   -> trivial, any time
All fixes                     -> UAT phase last
```

## MVP Recommendation (phase order)
1. Small fixes (4a, 4b, 4c): low risk, quick wins, unblock UAT.
2. Brand steps on built-in FFmpeg (3), after a codec/filter availability spike.
3. Batch GPU backend, session cap and OOM fallback (2).
4. ArcFace re-identification (1), with a design spike on frame access.
5. UAT phase (hands-on), including re-running brand and broll checks on the final binary.

Defer: free-VRAM-aware cap, serialised face pre-step, persistent cross-file identity, EMA/gallery embeddings (unless the occlusion fixture fails).

## Open questions
- Final UAT count (20 per the brief versus ~36 granular items) needs the user's counting rule.
- Does the curated FFmpeg include the filters brand steps need (overlay, ass/subtitles, concat)? Verify before planning fix 3.
- Where should tracking run relative to the decode/detect queue in `faces()`? Decide in the ArcFace phase.
- Strict versus LAN-friendly ComfyUI URL policy.

## Sources
- `.planning/PROJECT.md`, `.planning/milestones/v2.0-MILESTONE-AUDIT.md` (HIGH)
- `.planning/phases/26-gpu-and-memory-wiring/26-VERIFICATION.md`, `26-HUMAN-UAT.md` (HIGH)
- `.planning/phases/19,20,21-*/NN-VERIFICATION.md`; `22,23,24-*/NN-HUMAN-UAT.md` (HIGH)
- `src/tracking/tracker.nim`, `src/tracking/embeddings.nim`, `src/cmds/reframe.nim`, `src/cmds/batch.nim`, `src/http_client.nim` (HIGH)
- Threshold, cap and precedence recommendations: convention and judgment, not externally verified this session (MEDIUM/LOW)
