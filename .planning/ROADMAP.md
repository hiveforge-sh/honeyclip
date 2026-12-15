# Roadmap: honeyclip Engagement Analysis

## Overview

honeyclip transforms long-form video into engagement-analyzed content with transcript extraction, multi-modal scoring, speaker tracking, and auto-reframing. v1.0 delivered the core engagement platform (Phases 1-10), v1.1 closed tech debt (Phases 11-14), and v2.0 adds workflow automation, AI features, and social publishing (Phases 15-24).

## Milestones

- ✅ **v1.0 Engagement Analysis** — Phases 1-10 (shipped 2026-02-04)
- ✅ **v1.1 Polish** — Phases 11-14 (shipped 2026-02-05)
- 🚧 **v2.0 Workflow, Performance & AI Features** — Phases 15-26 (gap closure: 25-26 added after milestone audit)

## Phases

<details>
<summary>✅ v1.0 Engagement Analysis (Phases 1-10) — SHIPPED 2026-02-04</summary>

- [x] Phase 1: Foundation & Build Infrastructure (5/5 plans) — completed 2026-02-01
- [x] Phase 2: Transcript Foundation (4/4 plans) — completed 2026-02-02
- [x] Phase 3: Caption Rendering (5/5 plans) — completed 2026-02-02
- [x] Phase 4: Face Detection Infrastructure (4/4 plans) — completed 2026-02-02
- [x] Phase 5: Engagement Scoring Foundation (4/4 plans) — completed 2026-02-02
- [x] Phase 6: Engagement Clip Detection (4/4 plans) — completed 2026-02-02
- [x] Phase 7: Speaker Tracking & Reframing (6/6 plans) — completed 2026-02-03
- [x] Phase 8: Multi-Aspect Export & Workflow (5/5 plans) — completed 2026-02-03
- [x] Phase 9: NLE Integration & Markers (7/7 plans) — completed 2026-02-03
- [x] Phase 10: CLI Integration (5/5 plans) — completed 2026-02-04

**Full details:** `.planning/milestones/v1.0-ROADMAP.md`

</details>

<details>
<summary>✅ v1.1 Polish (Phases 11-14) — SHIPPED 2026-02-05</summary>

- [x] Phase 11: ML Library Size Optimization (2/2 plans) — completed 2026-02-05
- [x] Phase 12: Custom Hook Patterns (2/2 plans) — completed 2026-02-05
- [x] Phase 13: Tracker Test Coverage (3/3 plans) — completed 2026-02-05
- [x] Phase 14: Media Metadata Management (3/3 plans) — completed 2026-02-05

**Full details:** `.planning/milestones/v1.1-ROADMAP.md`

</details>

### 🚧 v2.0 Workflow, Performance & AI Features (Phases 15-26)

Batch processing, GPU acceleration, AI features, and social publishing.

---

#### Phase 15: Performance Foundation ✅

**Goal:** Users can process 4K+ videos with GPU acceleration without OOM crashes

**Dependencies:** None (foundational)

**Requirements:** GPU-01, GPU-02, GPU-03, MEM-01, MEM-02

**Plans:** 3/3 complete

Plans:

- [x] 15-01-PLAN.md -- GPU runtime detection + ONNX execution provider support
- [x] 15-02-PLAN.md -- Frame buffer pooling + bounded decode queue
- [x] 15-03-PLAN.md -- Unit tests for GPU runtime and buffer pool

**Completed:** 2026-02-13

**Success Criteria:**

1. ✓ User can run face detection with CUDA on Linux without manual configuration
2. ✓ User can run face detection with Metal on macOS without manual configuration
3. ✓ System automatically falls back to CPU when GPU is unavailable (no crashes)
4. ✓ User can process 4K videos without out-of-memory errors
5. ✓ Memory usage remains bounded regardless of input file size

---

#### Phase 16: Batch Processing Foundation ✅

**Goal:** Users can process entire folders with templates and resume failed jobs

**Dependencies:** None (but enables Phase 19)

**Requirements:** BATCH-01, BATCH-02, BATCH-03, BATCH-04, BATCH-05

**Plans:** 3/3 complete

Plans:

- [x] 16-01-PLAN.md -- TOML template parsing, file discovery, batch command skeleton
- [x] 16-02-PLAN.md -- Checkpoint/resume system, parallel runner, progress tracking
- [x] 16-03-PLAN.md -- Unit tests for batch processing modules

**Completed:** 2026-02-14

**Success Criteria:**

1. ✓ User can create TOML template file with processing settings
2. ✓ User can run single command to process entire folder with template
3. ✓ User sees progress reporting (file X/N, percentage, ETA) during batch processing
4. ✓ User can resume failed batch job without reprocessing completed files
5. ✓ Batch processing automatically utilizes multiple CPU cores in parallel

---

#### Phase 17: Virality Scoring ✅

**Goal:** Users see quantified virality scores for each detected clip

**Dependencies:** None (extends existing engagement analysis)

**Requirements:** VIRAL-01, VIRAL-02, VIRAL-03

**Plans:** 3/3 complete

Plans:

- [x] 17-01-PLAN.md -- Virality types, component calculation, and ranking by virality score
- [x] 17-02-PLAN.md -- CLI output, JSON/EDL export, and project file virality fields
- [x] 17-03-PLAN.md -- Unit tests for virality scoring calculations

**Completed:** 2026-02-14

**Success Criteria:**

1. ✓ User sees engagement score (0-100) for each detected clip in output
2. ✓ User sees score breakdown showing hook, flow, value, and trend components
3. ✓ Clips are automatically sorted by virality score in output (highest first)

---

#### Phase 18: Chapter Detection ✅

**Goal:** Users can auto-generate chapters from scene changes and engagement peaks

**Dependencies:** Phase 17 (uses engagement scores for peak detection)

**Requirements:** CHAP-01, CHAP-02, CHAP-03, CHAP-04

**Plans:** 3/3 complete

Plans:

- [x] 18-01-PLAN.md -- Core chapter types, peak detection, generation logic, and export conversion
- [x] 18-02-PLAN.md -- CLI chapters command and main.nim registration
- [x] 18-03-PLAN.md -- Unit tests for chapter detection module

**Completed:** 2026-02-14

**Success Criteria:**

1. ✓ User can auto-detect chapter boundaries from scene changes
2. ✓ User can generate chapters at high-engagement peaks
3. ✓ User can export chapters as MP4 metadata (FFmpeg format)
4. ✓ User can export chapters as NLE markers (FCP, Premiere, Resolve)

---

#### Phase 19: Brand Templates ✅

**Goal:** Users can apply consistent branding across all batch-processed videos

**Dependencies:** Phase 16 (applies in batch processing)

**Requirements:** BRAND-01, BRAND-02, BRAND-03, BRAND-04

**Plans:** 3/3 complete

Plans:

- [x] 19-01-PLAN.md -- BrandConfig types, TOML parsing, watermark/concat/style core modules
- [x] 19-02-PLAN.md -- Batch runner integration with watermark/concat post-processing
- [x] 19-03-PLAN.md -- Unit tests for brand config, watermark, concat, and caption styles

**Completed:** 2026-02-15

**Success Criteria:**

1. ✓ User can define brand template with logo watermark position
2. ✓ User can define intro/outro clips to prepend/append
3. ✓ User can save caption styling presets (font, color, position)
4. ✓ Brand template applies consistently across all files in batch processing

---

#### Phase 20: Preview Generation ✅

**Goal:** Users can generate 720p proxy previews faster than realtime

**Dependencies:** None (independent utility)

**Requirements:** PREV-01, PREV-02

**Plans:** 2/2 plans complete

Plans:

- [x] 20-01-PLAN.md -- Proxy encoding pipeline with hardware encoder selection and preview CLI subcommand
- [x] 20-02-PLAN.md -- Unit tests for proxy generation module

**Success Criteria:**

1. User can generate 720p proxy preview of any input video
2. Preview generation runs at 2-3x realtime speed (faster than playback)

---

#### Phase 21: AI B-Roll Integration ✅

**Goal:** Users can auto-insert generated B-roll at detected timeline points

**Dependencies:** None (independent AI feature)

**Requirements:** BROLL-01, BROLL-02, BROLL-03, BROLL-04

**Plans:** 3/3 plans complete

Plans:

- [x] 21-01-PLAN.md -- Wave 0/1 foundations: HTTP client abstraction, test fixtures, src/config.nim, topic-shift detector + selection
- [x] 21-02-PLAN.md -- Providers (ComfyUI/Veo/Flash), variable-duration fitting, render mux, honeyclip broll CLI subcommand
- [x] 21-03-PLAN.md -- E2E Python harness, marker JSON snapshot, audio-sync smoke, README documentation

**Success Criteria:**

1. User can auto-detect B-roll insertion points in timeline
2. User can generate B-roll locally via ComfyUI integration
3. User can generate B-roll via API (Gemini or similar) when configured
4. Generated B-roll automatically inserts at detected points without manual editing

---

#### Phase 22: AI Audio Enhancement ✅

**Goal:** Users can enhance audio quality with local models or API fallback

**Dependencies:** None (independent AI feature)

**Requirements:** AUDIO-01, AUDIO-02, AUDIO-03

**Plans:** 4/4 plans complete

Plans:

- [x] 22-01-PLAN.md -- Wave 0+1 foundations: FFmpeg filter allowlist + multipart HTTP seam + fixtures + ElevenLabs config + auto-detect analyzer
- [x] 22-02-PLAN.md -- Wave 2: DeepFilterNet local + ElevenLabs HTTP client + AudioProvider variant
- [x] 22-03-PLAN.md -- Wave 3: FFmpeg chain orchestrator + chunking + resample + render mux + honeyclip enhance CLI
- [x] 22-04-PLAN.md -- Wave 4: Python E2E harness + README Audio Enhancement section

**Success Criteria:**

1. User can enhance audio quality (noise reduction, normalization) with single flag
2. Audio enhancement works with local models when available
3. Audio enhancement falls back to API (ElevenLabs/Artlist) when configured and local unavailable

---

#### Phase 23: AI Voice-over ✅

**Goal:** Users can generate voice-over narration from transcript text

**Dependencies:** None (independent AI feature)

**Requirements:** VOICE-01, VOICE-02, VOICE-03

**Plans:** 12/12 plans complete

Plans:
**Wave 1**

- [x] 23-01-PLAN.md -- Wave 1: HTTP header seam on get/post, exported helpers, [voiceover] config, voice paths
- [x] 23-02-PLAN.md -- Wave 1: Script parsers (txt/SRT/VTT/transcript JSON), media-file rejection, unit splitting
- [x] 23-03-PLAN.md -- Wave 1: Pure placement planner (1.25x cap, push-back warning, silence fill) + PCM assembly
- [x] 23-04-PLAN.md -- Wave 1: Narration loudness + duck/replace/track video mixing

**Wave 2** *(blocked on Wave 1 completion)*

- [x] 23-05-PLAN.md -- Wave 2: Piper engine wrapper (detection, stdin synthesis, knobs) + fake Piper fixture
- [x] 23-06-PLAN.md -- Wave 2: Piper voice catalog, --list-voices formatting, md5-verified on-request download
- [x] 23-07-PLAN.md -- Wave 2: ElevenLabs TTS (per-character cost gate, synth, voice listing/resolution)

**Wave 3** *(blocked on Wave 2 completion)*

- [x] 23-08-PLAN.md -- Wave 3: VoiceProvider auto/local/elevenlabs selection + per-backend knob validation

**Wave 4** *(blocked on Wave 3 completion)*

- [x] 23-09-PLAN.md -- Wave 4: Narration pipeline (synth -> place -> atempo -> assemble -> loudness -> deliver)

**Wave 5** *(blocked on Wave 4 completion)*

- [x] 23-10-PLAN.md -- Wave 5: honeyclip voiceover CLI, registration, nimble test wiring

**Wave 6** *(blocked on Wave 5 completion)*

- [x] 23-11-PLAN.md -- Wave 6: Python E2E (fake Piper, ElevenLabs and catalog mocks, cost gate)
- [x] 23-12-PLAN.md -- Wave 6: README Voice-over section + codebase maps

**Success Criteria:**

1. User can generate voice-over narration from text or transcript
2. Voice-over uses local TTS engine by default
3. User can select voice style/model for generation via CLI flag

---

#### Phase 24: Social Posting ✅

**Goal:** Users can upload clips directly to social platforms with scheduling

**Dependencies:** All previous phases (operates on final output)

**Requirements:** SOCIAL-01, SOCIAL-02, SOCIAL-03, SOCIAL-04, SOCIAL-05

**Plans:** 19/19 plans complete

Plans:

**Wave 1**

- [x] 24-01-PLAN.md -- Wave 1: -d:ssl in all builds, tests/social nimble registration, HttpClientLike.request (headers, no redirects)
- [x] 24-02-PLAN.md -- Wave 1: shared social types + [youtube]/[tiktok]/[instagram]/[post] config resolvers
- [x] 24-03-PLAN.md -- Wave 1: --at schedule parsing, chunk planners/retry/redaction/session-URL checks, file lock

**Wave 2** *(blocked on Wave 1 completion)*

- [x] 24-04-PLAN.md -- Wave 2: [post] template section + metadata rendering (placeholders, tags/hashtags, caps, privacy rules)
- [x] 24-05-PLAN.md -- Wave 2: D-17 platform limit checks
- [x] 24-06-PLAN.md -- Wave 2: owner-only token store with named accounts
- [x] 24-07-PLAN.md -- Wave 2: post log (dedupe) + scheduled-post queue
- [x] 24-08-PLAN.md -- Wave 2: OAuth core (PKCE, state, authorize URL, loopback listener, paste parsing)
- [x] 24-09-PLAN.md -- Wave 2: YouTube resumable upload client (publishAt scheduling)
- [x] 24-10-PLAN.md -- Wave 2: TikTok Direct Post client
- [x] 24-11-PLAN.md -- Wave 2: Instagram Reels client (Facebook Login Graph path, rupload)

**Wave 3** *(blocked on Wave 2 completion)*

- [x] 24-12-PLAN.md -- Wave 3: token exchange/refresh/revoke, ensureAccessToken, login flow

**Wave 4** *(blocked on Wave 3 completion)*

- [x] 24-13-PLAN.md -- Wave 4: posting orchestrator (plan, dry-run, confirm, isolate, log, queue)

**Wave 5** *(blocked on Wave 4 completion)*

- [x] 24-14-PLAN.md -- Wave 5: post queue run / list / cancel

**Wave 6** *(blocked on Wave 5 completion)*

- [x] 24-15-PLAN.md -- Wave 6: honeyclip post CLI, media probe adapter, registration

**Wave 7** *(blocked on Wave 6 completion)*

- [x] 24-16-PLAN.md -- Wave 7: Python E2E harness + login, YouTube and post-flow E2E

**Wave 8** *(blocked on Wave 7 completion)*

- [x] 24-17-PLAN.md -- Wave 8: batch --post integration + E2E
- [x] 24-18-PLAN.md -- Wave 8: TikTok, Instagram and queue E2E

**Wave 9** *(blocked on Wave 8 completion)*

- [x] 24-19-PLAN.md -- Wave 9: README Social posting section

**Success Criteria:**

1. User can upload clips directly to YouTube via API authentication
2. User can upload clips directly to TikTok via API authentication
3. User can upload clips directly to Instagram Reels via API authentication
4. User can schedule posts for future publishing (date/time)
5. Upload includes metadata (title, description, tags) from batch template

---

#### Phase 25: Batch and Brand Repair ✅

**Goal:** Batch templates and brand settings work end to end: every template field produces a run the editor accepts, brand watermark/intro/outro/caption presets are applied to batch output, and batch runs report progress, retry failures and fail loudly

**Dependencies:** Phases 16, 19 (gap closure from the v2.0 milestone audit)

**Requirements:** BATCH-01, BATCH-02, BATCH-03, BATCH-04, BRAND-01, BRAND-02, BRAND-03, BRAND-04

**Plans:** 17/17 plans complete

Plans:
**Wave 1**

- [x] 25-01-PLAN.md — Transcript parser accepts FFmpeg whisper NDJSON (unblocks captions)
- [x] 25-02-PLAN.md — Raising error seam, editparse module, editor --engage input-clobber fix
- [x] 25-03-PLAN.md — Shared export-kind/extension table (premiere -> .xml)
- [x] 25-05-PLAN.md — Template loading: [brand.*] headers, captionStyle.enabled, defaults, template-relative paths, engage integer
- [x] 25-06-PLAN.md — Argv-list subprocess runner with real errors; progress/ETA formatter
- [x] 25-07-PLAN.md — Watermark and intro/outro join filter-graph builders (re-encode to match)
- [x] 25-08-PLAN.md — Checkpoint: resume retries failed files, safe load
- [x] 25-09-PLAN.md — Batch E2E harness, nimble and test.py wiring

**Wave 2** *(blocked on Wave 1 completion)*

- [x] 25-04-PLAN.md — One caption preset list (traditional, modern, tiktok); strict --style
- [x] 25-10-PLAN.md — Editor-valid toArgs, legacy syntax notices, unit test rewrite
- [x] 25-11-PLAN.md — Per-file brand pipeline: captions -> watermark -> join

**Wave 3** *(blocked on Wave 2 completion)*

- [x] 25-12-PLAN.md — Up-front template validator (all fields by name) and plannedOutput

**Wave 4** *(blocked on Wave 3 completion)*

- [x] 25-13-PLAN.md — Runner rewrite: engage pre-step, exact -j workers, per-file progress/checkpoint, BatchReport

**Wave 5** *(blocked on Wave 4 completion)*

- [x] 25-14-PLAN.md — batch command: --check, exit codes, failure summary, resume-safe post, README

**Wave 6** *(blocked on Wave 5 completion)*

- [x] 25-15-PLAN.md — E2E: every template field (SC1)
- [x] 25-16-PLAN.md — E2E: brand watermark/intro-outro/captions in output (SC2)
- [x] 25-17-PLAN.md — E2E: spaces, real errors, progress, resume, parallel, partial post (SC3-5)

**Success Criteria:**

1. Every template field (edit, actions, margin, engage, noFaces, noTranscript, outputFormat, brand.*) produces a batch run that succeeds, proven by an E2E test per field
2. `[brand.watermark]` / `[brand.introOutro]` / `[brand.captionStyle]` tables load, and a batch with a watermark, intro/outro and caption preset produces output containing them
3. Batch works on input/output folders and an exe path containing spaces, and a failed file shows the real error
4. Batch shows per-file progress with percentage and ETA
5. `--resume` can retry failed files, and a batch with failures exits non-zero

---

#### Phase 26: GPU and Memory Wiring

**Goal:** The Phase 15 GPU and memory work is actually used: face detection and tracking run ONNX inference through the GPU provider loader with CPU fallback, and the 4K frame path uses the buffer pool and a bounded queue

**Dependencies:** Phase 15 (gap closure from the v2.0 milestone audit)

**Requirements:** GPU-01, GPU-02, GPU-03, MEM-01, MEM-02

**Plans:** 16/16 plans complete

Plans:
**Wave 1**

- [x] 26-01-PLAN.md — Wave 0: git whitelist, nimble tests/ml loop, YuNet + face-frame fixtures, 720p/4K clip generator

**Wave 2** *(blocked on Wave 1 completion)*

- [x] 26-02-PLAN.md — Backend resolution for --gpu (auto/cuda/coreml/cpu) with injectable probes (TDD)
- [x] 26-03-PLAN.md — Thread-safe frame pool / bounded decode queue + peak-memory reader (TDD)
- [x] 26-04-PLAN.md — Model cache: pinned URL + SHA-256 download (YuNet automatic, ArcFace on request) (TDD)
- [x] 26-05-PLAN.md — YuNet preprocess/decode/NMS (pure) + backend parity tolerance (TDD)
- [x] 26-06-PLAN.md — Build plumbing: nimble fetchort (ORT 1.30.1), DLLs beside honeyclip.exe, libfacedetection on MinGW

**Wave 3** *(blocked on Wave 2 completion)*

- [x] 26-07-PLAN.md — ONNX Runtime FFI rewrite: dynamic load, CUDA_V2/CoreML via API table, wide paths
- [x] 26-09-PLAN.md — Face pipeline decode thread + bounded queue, exact memory log, peak memory, timestamp fix

**Wave 4** *(blocked on Wave 3 completion)*

- [x] 26-08-PLAN.md — YuNet ORT detector + FaceDetector facade with fallback chain; opt-in CUDA parity test

**Wave 5** *(blocked on Wave 4 completion)*

- [x] 26-10-PLAN.md — Detector wired into faces(), detector id in cache key, --gpu through analyzeEngagement, harness

**Wave 6** *(blocked on Wave 5 completion)*

- [x] 26-11-PLAN.md — --gpu on engage/reframe/analyze/chapters/clips/broll + CLI smoke matrix

**Wave 7** *(blocked on Wave 6 completion)*

- [x] 26-12-PLAN.md — ArcFace via loadModelWithProviders, reframe --arcface auto, preprocessing fix
- [x] 26-13-PLAN.md — Linux proof in a throwaway Docker container (CPU fallback, queue, timestamp fix)

**Wave 8** *(blocked on Wave 7 completion)*

- [x] 26-14-PLAN.md — 4K peak-memory report (engage/reframe) + backend comparison tooling

**Wave 9** *(blocked on Wave 8 completion)*

- [x] 26-15-PLAN.md — Docs: Windows decision, --gpu, models, memory; HUMAN-UAT (CoreML, Intel mac)

**Wave 10** *(blocked on Wave 9 completion)*

- [x] 26-16-PLAN.md — CUDA proof on the RTX 3090 Ti after the user installs CUDA 12.8+/cuDNN 9 (checkpoint)

**Success Criteria:**

1. Face detection and embedding inference load models via `loadModelWithProviders` (CUDA on Linux, CoreML/Metal on macOS) and log the backend in use
2. With no GPU, the same commands fall back to CPU automatically with identical results
3. The face pipeline acquires and releases frames through the buffer pool, and the frame queue is bounded by `maxQueueFrames`
4. A 4K clip runs through `engage`/`reframe` without unbounded memory growth (measured peak memory reported)
5. Behaviour on Windows, where ML face detection is currently stubbed out, is decided and documented

---

## Progress

**Execution Order:**

- v1.0: Phases 1-10 (complete)
- v1.1: Phases 11-14 (complete)
- v2.0: Phases 15-26 (gap closure in progress)

| Milestone | Phases | Plans | Status | Shipped |
|-----------|--------|-------|--------|---------|
| v1.0 Engagement Analysis | 1-10 | 49 | Complete | 2026-02-04 |
| v1.1 Polish | 11-14 | 10 | Complete | 2026-02-05 |
| v2.0 Workflow, Performance & AI Features | 15-26 | 72 | 11/12 phases complete; Phase 26 (GPU & memory wiring) remaining | TBD |
| **Total** | **26** | **131** | **In Progress** | — |

---
*Roadmap updated: 2026-12-12 after Phase 25 completion*
