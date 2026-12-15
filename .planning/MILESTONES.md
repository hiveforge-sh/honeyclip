# Project Milestones: honeyclip

## v2.0 Workflow, Performance & AI Features (Shipped: 2026-12-15)

**Delivered:** Batch processing with templates and brand settings, virality scores and chapters, fast previews, AI B-roll, audio cleanup and voice-over, direct posting to YouTube, TikTok and Instagram, and GPU face detection with CPU fallback.

**Phases completed:** 15-26 (12 phases, 88 plans; 25 and 26 added to close gaps from the first audit)

**Key accomplishments:**

- Batch processing — TOML templates where every field works, parallel workers, `--check`, progress with ETA, `--resume` that retries failures, exit 1 when any file fails, and paths with spaces
- Brand templates — watermark, intro/outro re-encoded to match, and burned caption presets applied to batch output
- Virality scoring (hook, flow, value, trend) and chapter detection (scene, engagement or combined), exported to MP4 metadata and NLE markers
- 720p proxy previews at 8.5× realtime on the CPU (target 2–3×), with NVENC/VideoToolbox when present
- AI features — B-roll (ComfyUI or API), audio cleanup (DeepFilterNet, ElevenLabs or FFmpeg-only), voice-over (Piper or ElevenLabs, duck/replace/track mixing)
- Social posting — YouTube, TikTok Direct Post and Instagram Reels, with PKCE login, scheduling, a post log against double posting, and `batch --post`
- GPU face detection — YuNet on ONNX Runtime 1.30.1 with `--gpu auto|cuda|coreml|cpu`, falling back to CPU and then libfacedetection; CUDA matches the CPU on an RTX 3090 Ti; ML now works on Windows; bounded decode queue for 4K

**Stats:**

- 481 files changed, +72,580 / −2,541 lines (224 files and +29,036 in src/ and tests/)
- ~35,100 lines of Nim in src/
- 501 commits
- 2026-02-13 → 2026-12-15

**Git range:** `feat(15-01)` (069b7134) → `docs(v2.0)` milestone audit (848939ab)

**Known deferred items at close:** 14 (see STATE.md Deferred Items). ArcFace re-identification in tracking is not wired (accepted override). Also: `broll -q` turns off face detection, batch can't choose the GPU backend, brand steps need an external ffmpeg on PATH that the docs don't mention, ComfyUI URL not checked against the allow-list, and hands-on UAT for phases 19–24 and 26 is still pending.

**What's next:** to be decided with `/gsd:new-milestone`

---

## v1.1 Polish (Shipped: 2026-02-05)

**Delivered:** Tech debt closure addressing ML library size, custom hook patterns, tracker test coverage, and media metadata management.

**Phases completed:** 11-14 (10 plans total)

**Key accomplishments:**

- ML Library Size Optimization — MinSizeRel builds, 10 OpenCV modules and 5 3rdparty deps disabled, platform-specific stripping with debug symbol preservation
- Custom Hook Patterns — JSON schema for user-defined engagement patterns with CLI --hooks flag
- Tracker Test Coverage — 62 new unit tests, 80% per-module threshold enforcement, CI integration with LCOV
- Media Metadata Management — JSON templates with variable substitution, standalone `meta` command, export --meta-template integration
- All v1.0 tech debt items resolved

**Stats:**

- 54 files created/modified
- ~8,000 lines added (21,522 total Nim LOC)
- 4 phases, 10 plans, ~40 tasks
- 1 day from start to ship

**Git range:** `feat(14-01)` → `feat(13-03)`

**What's next:** v2.0 features (advanced analysis, enhanced workflow) or production hardening

---

## v1.0 Engagement Analysis (Shipped: 2026-02-04)

**Delivered:** Full engagement analysis platform with ML-powered transcript extraction, multi-modal engagement scoring, speaker tracking with auto-reframing, and multi-aspect-ratio export with NLE integration.

**Phases completed:** 1-10 (48 plans total)

**Key accomplishments:**

- ML Library Build Infrastructure — libfacedetection, OpenCV, ONNX Runtime with cross-platform support
- Transcript Foundation — Word-level timestamps, SRT/VTT/JSON export, speaker diarization via pyannote.audio
- Caption Rendering — ASS subtitle generation, burn-in support, NLE caption track export
- Face Detection Infrastructure — Multi-frame consensus, adaptive frame sampling (1-5fps), persistent caching
- Engagement Scoring — Multi-modal signals (audio, motion, speech, faces, hooks), percentile normalization
- Engagement Clip Detection — Scene boundary detection, overlap-aware ranking, batch export
- Speaker Tracking & Reframing — Kalman filter + Hungarian algorithm, ArcFace embeddings, cubic-bezier easing
- Multi-Aspect Export — Platform presets (TikTok, YouTube, etc.), preview generation, clip adjustment
- NLE Integration — FCP7/FCPXML/EDL/AAF markers, score visualization
- CLI Integration — Named presets, --engage flag, analyze command, progress reporting

**Stats:**

- ~200 files created/modified
- ~15,000 lines of Nim
- 10 phases, 48 plans
- 4 days from start to ship

**Git range:** `feat(01-01)` → `feat(10-05)`

**What's next:** v1.1 Polish (tech debt closure)

---
