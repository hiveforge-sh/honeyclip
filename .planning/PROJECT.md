# honeyclip — Engagement Analysis

## What This Is

A content intelligence layer for honeyclip that extracts transcripts, scores engagement and virality, detects clip boundaries and chapters, and auto-reframes speakers for vertical output. Since v2.0 it also batch-processes folders with brand templates, adds AI B-roll, audio cleanup and voice-over, and posts clips to YouTube, TikTok and Instagram. Core analysis runs locally (GPU when available); cloud APIs are opt-in fallbacks.

## Core Value

Surface the most engaging moments from any video with a single command — transcript with engagement scores, suggested clips, and speaker-centered reframing.

## Requirements

### Validated

<!-- v1.0 Engagement Analysis (shipped 2026-02-04) -->

- ✓ Extract full transcript with timestamps (SRT output) — v1.0
- ✓ Score segments by engagement level (audio energy + motion + speech content) — v1.0
- ✓ Detect optimal clip boundaries for high-engagement segments — v1.0
- ✓ Track and identify speakers/faces via ML — v1.0
- ✓ Auto-reframe video to center active speaker (vertical output) — v1.0
- ✓ New subcommands for analysis workflow (engage, clips, transcript, caption, reframe) — v1.0
- ✓ Integration with existing edit workflow via --engage flag — v1.0
- ✓ Export to NLE formats (FCP7, FCPXML, EDL, AAF with markers) — v1.0
- ✓ Multi-aspect export (16:9, 9:16, 1:1) with platform presets — v1.0
- ✓ Progress reporting during analysis — v1.0

<!-- v1.1 Polish (shipped 2026-02-05) -->

- ✓ ML library size optimization (MinSizeRel, stripping) — v1.1
- ✓ Custom hook patterns via JSON schema — v1.1
- ✓ Tracker test coverage (80% per-module threshold) — v1.1
- ✓ Media metadata management (templates, standalone command) — v1.1

<!-- Existing capabilities from original codebase -->

- ✓ Open and process media files via FFmpeg — existing
- ✓ Analyze audio levels for silence detection — existing
- ✓ Analyze video for motion/visual changes — existing
- ✓ Extract and process subtitles — existing
- ✓ Build timeline-based clip sequences — existing
- ✓ Export to NLE formats (FCP7, FCP11, Shotcut, Kdenlive, JSON) — existing
- ✓ Render processed video/audio — existing
- ✓ Speech-to-text via whisper.cpp — existing
- ✓ Cross-platform support (Linux, macOS, Windows) — existing
- ✓ AI Audio Enhancement (DeepFilterNet local, ElevenLabs API, FFmpeg-only fallback) — Phase 22
- ✓ AI Voice-over (Piper local TTS, ElevenLabs TTS fallback, ducking/replace/track mixing) — Phase 23
- ✓ Social posting (YouTube, TikTok Direct Post, Instagram Reels; native or queued scheduling; template metadata; batch --post) — Phase 24
- ✓ Template-based batch processing (every template field works, up-front checks and --check, progress with ETA, --resume retries failures, exit 1 on any failure) — Phases 16, 25
- ✓ Brand templates in batch (watermark, intro/outro re-encoded to match, burned caption presets) — Phases 19, 25

<!-- v2.0 Workflow, Performance & AI Features (shipped 2026-12-15) -->

- ✓ Virality score with component breakdown (hook, flow, value, trend); clips ranked by it — v2.0
- ✓ Automatic chapters from scene changes and engagement peaks, exported to MP4 and NLE markers — v2.0
- ✓ 720p proxy previews faster than realtime (8.5× measured on CPU) — v2.0
- ✓ GPU face detection (CUDA on Windows/Linux, CoreML on macOS) with automatic CPU fallback via `--gpu` — v2.0 (CUDA verified on Windows; Linux CUDA and CoreML UAT pending)
- ✓ Bounded decode queue and peak-memory reporting for 4K content — v2.0
- ✓ AI B-roll generation (ComfyUI local or API) at detected insertion points — v2.0

### Active

<!-- Next milestone requirements are defined by /gsd:new-milestone -->

- [ ] Wire ArcFace re-identification into speaker tracking (deferred from v2.0)

### Out of Scope

- Cloud API calls for engagement scoring — want local-only processing for core analysis
- Historical performance data / virality prediction — no training data available
- Real-time processing — batch processing is fine
- Mobile app — CLI tool only
- Natural language search — requires embedding infrastructure
- Emotion detection from facial expressions — model complexity
- Voice tone/sentiment analysis — model complexity
- Team/collaboration features — CLI tool for individual use
- GUI wrapper — remains CLI-first, users wanting GUI use NLEs

## Context

**Current State (v2.0 shipped 2026-12-15):**

honeyclip is a Nim CLI tool that builds FFmpeg from source and processes video. v1.0 added engagement analysis (transcripts, multi-modal scoring, speaker tracking, reframing, multi-aspect and NLE export). v1.1 closed tech debt. v2.0 added:

- Batch processing with TOML templates, brand settings, progress, resume and parallel workers
- Virality scoring and chapter detection
- 720p proxy previews (hardware encoders when present)
- AI B-roll, audio cleanup and voice-over, local-first with API fallback behind cost gates
- Direct posting to YouTube, TikTok and Instagram Reels with scheduling
- YuNet face detection on ONNX Runtime 1.30.1 (loaded at runtime) with CUDA/CoreML/CPU backends; ML now works on Windows

**Known debt carried from v2.0:** ArcFace re-identification is not wired into tracking; `broll -q` turns off face detection; batch can't choose the GPU backend (one CUDA session per worker); brand steps need an external ffmpeg on PATH; ComfyUI URL isn't allow-listed; hands-on UAT pending for phases 19–24 and 26 (Mac CoreML, Linux CUDA, real platform posting, real AI APIs).

**Codebase:**
- ~35,100 lines of Nim in src/
- 147 plans executed across 26 phases
- Cross-platform: Linux, macOS, Windows (ML face detection on all three)

## Constraints

- **Stack**: Must remain Nim + FFmpeg — no Node.js or Python in core runtime
- **Processing**: Local-only for core features; cloud APIs only as opt-in fallbacks (AI features, social posting)
- **Output**: SRT format for transcript/engagement annotations
- **Face Detection**: YuNet on ONNX Runtime (GPU or CPU), libfacedetection as fallback
- **Platform**: Must maintain cross-platform support (Linux, macOS, Windows)

## Key Decisions

| Decision | Rationale | Outcome |
|----------|-----------|---------|
| Local signals for engagement | No cloud dependencies, faster processing, works offline | ✓ Good — shipped in v1.0 |
| SRT output format | Standard format, works with all video editors | ✓ Good — shipped in v1.0 |
| Face detection via ML | Motion-only tracking insufficient for speaker centering | ✓ Good — shipped in v1.0 |
| Percentile normalization | Outlier robustness for engagement scoring | ✓ Good — shipped in v1.0 |
| Multi-frame consensus | Reduces face detection false positives | ✓ Good — shipped in v1.0 |
| ASS subtitle format | Advanced styling and karaoke support for captions | ✓ Good — shipped in v1.0 |
| Kalman + Hungarian tracking | DeepSORT-style tracking without neural network overhead | ✓ Good — shipped in v1.0 |
| MinSizeRel for ML libs | Reduces binary size 15-25% vs Release | ✓ Good — shipped in v1.1 |
| JSON schema for hooks | User extensibility without code changes | ✓ Good — shipped in v1.1 |
| Per-module coverage threshold | Ensures no module drags down average | ✓ Good — shipped in v1.1 |
| TOML templates for batch, converted to CLI args | Reuses the existing CLI parser instead of duplicating validation | ✓ Good — shipped in v2.0 (every field verified end to end in Phase 25) |
| Subprocess-based parallel batch workers | Process isolation; one failed file can't take down the run | ✓ Good — shipped in v2.0 |
| Four-component virality model | Hook, flow, value and trend give an explainable breakdown | ✓ Good — shipped in v2.0 |
| Brand steps as post-processing after the main edit | Keeps the edit pipeline untouched | ⚠️ Revisit — needs an external ffmpeg on PATH |
| Local-first AI with API fallback behind cost gates | Core use stays offline; paid APIs only when asked | ✓ Good — shipped in v2.0 |
| Bring-your-own-app PKCE login for social posting | No shared client secret; tokens stay on the user's machine | ✓ Good — shipped in v2.0 (live UAT pending) |
| ONNX Runtime 1.30.1 loaded at runtime by absolute path | One build serves CPU and GPU; no DLL-search hijack | ✓ Good — shipped in v2.0 |
| YuNet as primary detector, libfacedetection as last fallback | GPU-capable model with a CPU path that always works | ✓ Good — CUDA parity verified |
| ArcFace re-identification deferred | Tracker has no caller for embedding updates yet | — Pending |

## Next Milestone Goals

Not yet defined. Start with `/gsd:new-milestone`. Candidates: the v2.0 debt above and the outstanding hands-on UAT.

---
*Last updated: 2026-12-15 after v2.0 milestone*
