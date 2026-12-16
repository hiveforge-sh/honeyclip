---
gsd_state_version: 1.0
milestone: v2.1
milestone_name: Hardening
status: ready_to_plan
stopped_at: Phase 29 complete (8/8) — ready to discuss Phase 30
last_updated: 2026-12-16T05:52:16.148Z
last_activity: 2026-12-16 -- Phase 29 execution started
progress:
  total_phases: 5
  completed_phases: 3
  total_plans: 16
  completed_plans: 163
  percent: 60
---

# Project State

## Project Reference

See: .planning/PROJECT.md (updated 2026-12-15)

**Project:** honeyclip — Extract the sweetest moments from your video
**Core value:** Surface the most engaging moments from any video with a single command — transcript with engagement scores, suggested clips, and speaker-centered reframing.
**Current focus:** Phase 30 — brand steps off external ffmpeg

## Current Position

Phase: 30
Plan: Not started
Status: Ready to plan
Last activity: 2026-12-16

Progress: [░░░░░░░░░░] 0% (v2.1: 0/5 phases)

## Performance Metrics

**Velocity:**

- Total plans completed: 163
- Average duration: 3.6 min
- Total execution time: ~5.1 hours

**Milestones:**

| Milestone | Phases | Plans | Duration | Shipped |
|-----------|--------|-------|----------|---------|
| v1.0 Engagement Analysis | 1-10 | 49 | 4 days | 2026-02-04 |
| v1.1 Polish | 11-14 | 10 | 1 day | 2026-02-05 |
| v2.0 Workflow, Performance & AI | 15-26 | 88 | ~10 months | 2026-12-15 |
| **Total** | **26** | **147** | — | — |

**Recent Plans:**

| Phase-Plan | Duration | Tasks | Files | Completed |
|------------|----------|-------|-------|-----------|
| 16-01 | 123s | 2 | 6 | 2026-02-14 |
| 16-02 | 132s | 2 | 5 | 2026-02-14 |
| 16-03 | 55s | 1 | 1 | 2026-02-14 |
| 17-01 | 859s | 2 | 6 | 2026-02-14 |
| 17-02 | 300s | 2 | 5 | 2026-02-14 |
| 17-03 | 584s | 1 | 2 | 2026-02-14 |
| 18-01 | 102s | 2 | 1 | 2026-02-15 |
| 18-02 | 313s | 2 | 2 | 2026-02-15 |
| 18-03 | 736s | 1 | 1 | 2026-02-15 |
| 19-01 | 122s | 2 | 4 | 2026-02-15 |
| 19-02 | 89s | 2 | 2 | 2026-02-15 |
| 19-03 | 1235s | 1 | 1 | 2026-02-15 |
| 20-01 | 149s | 2 | 3 | 2026-02-15 |
| 20-02 | 1048s | 1 | 2 | 2026-02-15 |
| Phase 22 P01 | n/a | 5 tasks | 11 files |

## Accumulated Context

### Roadmap Evolution

- Phase 25 added: Batch and Brand Repair (v2.0 audit gaps BATCH-01..04, BRAND-01..04)
- Phase 26 added: GPU and Memory Wiring (v2.0 audit gaps GPU-01..03, MEM-01..02; user chose to wire in, not rescope)
- v2.1 Hardening: Phases 27-31 added (Small Fixes, Batch GPU Control, ArcFace Re-ID Wiring, Brand Steps Off External ffmpeg, Hands-On UAT)

### v2.1 Decisions

- Brand path decided after a build spike (Phase 30 plan 1): in-process libav* vs curated ffmpeg CLI beside the binary; user picks
- Batch: explicit `--gpu cuda` failures retry once on CPU at the batch layer only (D-04 relaxed for batch; standalone stays fatal)
- ComfyUI: strict URL check plus a dedicated opt-in for LAN http; shared `isAllowedBaseUrl` untouched
- `.flv` dropped from brand containers
- UAT tracked at granular item level; report both counts
- Phase order: 28 before 29 (both touch faces.nim error paths); Phase 30 spike can run parallel to 28-29; 31 last
- Research flags: 28, 29, 30 need phase research; 27, 31 standard

### Decisions

All decisions logged in PROJECT.md Key Decisions table.
Major architectural decisions across milestones:

**v1.0:**

- Local signals for engagement (no cloud dependencies)
- SRT output format (standard, editor compatible)
- Face detection via ML (libfacedetection, OpenCV, ONNX)
- Kalman + Hungarian tracking (DeepSORT-style without neural overhead)
- ASS subtitle format (advanced styling)

**v1.1:**

- MinSizeRel for ML libraries (size optimization)
- JSON schema for custom hooks (user extensibility)
- Per-module coverage threshold (test quality)
- FFmetadata format (FFmpeg native metadata)

**v2.0:**

- TOML templates for batch processing (16-01: template-based configuration with type-safe field mapping)
- GPU acceleration via CUDA/Metal (emerging decision)
- Local-first AI with API fallback (emerging decision)
- Runtime GPU detection with CPU fallback (15-01: file existence check for CUDA, platform-aware detection)
- Execution provider support for ONNX Runtime (15-01: backend parameter, graceful fallback)
- Backend parameter as string vs enum (15-01: string for simplicity, no module dependency)
- Frame buffer pooling for memory efficiency (15-02: pre-allocated buffers, acquire/release semantics)
- Bounded decode queue for OOM prevention (15-02: maxQueueFrames parameter)
- Template to CLI args conversion (16-01: defer validation to existing CLI parsing, avoid duplication)
- [Phase 15]: Added info() logging proc to log.nim for consistency with debug/warning/error pattern
- [Phase 16]: Subprocess-based parallel execution for process isolation
- [Phase 16]: Chunk-based checkpoint saves for resume granularity
- [Phase 17]: Four-component virality model (hook, flow, value, trend) with research-backed weights
- [Phase 17-03]: Export virality calculation procs for unit testing access
- [Phase 17-03]: Use checkApprox helper for float tolerance comparisons
- [Phase 18-01]: Default 30s minimum spacing between chapters for usable navigation
- [Phase 18-01]: Combined mode prefers engagement markers over scene markers during deduplication
- [Phase 18-01]: Chapter titles use engagement labels (High/Medium/Low) for context
- [Phase 18-02]: Auto-set --no-transcript for scene-only mode when no model specified
- [Phase 18-02]: Create dummy timeline with zero segments for scene-only mode
- [Phase 18-02]: Use execCmd for FFmpeg chapter embedding (simpler than libav process)
- [Phase 18-03]: Test fixture pattern with makeTimeline helper for clean test data creation
- [Phase 18-03]: Systematic edge case testing (empty, single, plateau, limits, spacing)
- [Phase 19]: Post-processing approach: Apply brand operations after main honeyclip subprocess completes
- [Phase 19]: Processing order: edit -> watermark -> intro/outro concat
- [Phase 19-03]: Temp directory cleanup via try/except CatchableError for test reliability
- [Phase 19-03]: Edge case test coverage pattern (empty, invalid, disabled, defaults)
- [Phase 20-01]: Backend-specific bitrate modes: Hardware encoders use VBR 2M, CPU uses CRF 28
- [Phase 20-01]: fast_bilinear scaling for proxy generation (fastest algorithm, quality secondary to speed)
- [Phase 20-01]: Progress parsing from FFmpeg stderr (time= and speed= patterns for live updates)
- [Phase 20]: Platform-agnostic path assertions using endsWith and contains instead of exact string equality
- [Phase 22-01]: Hum band levels via Goertzel on decoded PCM; noise floor via >8kHz residual; ffmpeg resolved from HONEYCLIP_FFMPEG, build/ffmpeg, then PATH
- [Phase 22]: [22-02] resolveProvider has a dfAvailable-injectable overload for deterministic tests
- [Phase 22-03]: [Phase 22-03] apFfmpeg provider kind (--backend=ffmpeg) gives an FFmpeg-only chain without DeepFilterNet or API key; main.nim dispatches subcommands by name

### Pending Todos

None currently.

### Blockers/Concerns

- ⚠️ v2.0 debt carried forward: ArcFace re-identification not wired; `broll -q` turns off face detection; batch can't choose the GPU backend (one CUDA session, ~1.2 GB, per worker); brand steps need an external ffmpeg on PATH (undocumented); ComfyUI URL not allow-listed; audio HTTP client created eagerly. See milestones/v2.0-MILESTONE-AUDIT.md.
- ⚠️ [Phase 22] Chunking uses a fixed -30 dB silencedetect on pre-cleanup audio, so noisy long files get hard cuts at 600 s multiples
- ⚠️ [Phase 22] Short noisy speech normalizes to -17.4 LUFS, not -16

## Deferred Items

Items acknowledged and deferred at milestone close on 2026-12-15:

| Category | Item | Status |
|----------|------|--------|
| uat_gap | 23-HUMAN-UAT.md (real Piper + voice download, audible ducking, live ElevenLabs) | partial |
| uat_gap | 24-HUMAN-UAT.md (real YouTube/TikTok/Instagram posting, OS-scheduled queue) | pending |
| uat_gap | 26-HUMAN-UAT.md (CoreML on Apple Silicon, Intel Mac, Linux CUDA) | pending |
| verification_gap | 08-VERIFICATION.md (v1.0, superseded) | gaps_found |
| verification_gap | 19-VERIFICATION.md | human_needed |
| verification_gap | 20-VERIFICATION.md | human_needed |
| verification_gap | 21-VERIFICATION.md | human_needed |
| verification_gap | 22-VERIFICATION.md | human_needed |
| verification_gap | 23-VERIFICATION.md | human_needed |
| verification_gap | 24-VERIFICATION.md | human_needed |
| verification_gap | 26-VERIFICATION.md | human_needed |
| context_question | 21-CONTEXT.md research questions (answered during research) | open |
| context_question | 22-CONTEXT.md research questions (answered during research) | open |
| context_question | 23-CONTEXT.md research questions (answered during research) | open |

## Session Continuity

Last session: 2026-12-15
Stopped at: v2.1 roadmap created
Next: /gsd:plan-phase 27

**Project Status: v2.0 SHIPPED 2026-12-15** — 3 milestones, 26 phases, 147 plans. Archive: milestones/v2.0-ROADMAP.md, milestones/v2.0-REQUIREMENTS.md, milestones/v2.0-MILESTONE-AUDIT.md.
