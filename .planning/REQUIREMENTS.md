# Requirements: honeyclip v2.1 Hardening

**Defined:** 2026-12-15
**Core Value:** Surface the most engaging moments from any video with a single command — transcript with engagement scores, suggested clips, and speaker-centered reframing.

Milestone goal: close every debt item carried from v2.0 and the outstanding hands-on UAT, with no new features. Research: `.planning/research/SUMMARY.md`.

## v2.1 Requirements

### Small Fixes

- [x] **FIX-01**: `broll -q` still runs face detection (and honors `--gpu`); `-q` only suppresses progress output
- [x] **FIX-02**: User can turn face detection off in broll explicitly with `--no-faces`
- [x] **FIX-03**: A ComfyUI URL that is not https or loopback http is rejected when arguments are parsed, before any network probe, with an error naming the rule and exit code 2
- [x] **FIX-04**: User can allow a plain-http ComfyUI URL on a LAN, WSL or Docker host through a dedicated opt-in flag or env var, without widening the shared `isAllowedBaseUrl`
- [x] **FIX-05**: Orphaned `src/ml/buffer_pool.nim` is removed together with its unit test block, and `nimble test` still builds and passes

### Batch GPU

- [x] **GPU-04**: User can choose the batch GPU backend with `batch --gpu`, a template `gpu` key, or `HONEYCLIP_GPU` (precedence flag > env > template > auto), and `batch --check` rejects invalid values
- [x] **GPU-05**: Batch caps how many workers use CUDA at once (default derived from free VRAM, overridable); workers over the cap run that file on CPU and log it
- [x] **GPU-06**: When a batch file fails on the GPU (including explicit `--gpu cuda`), batch retries it once on CPU with a visible notice, and the batch summary reports how many files fell back; standalone `engage --gpu cuda` stays fatal (D-04 relaxed for batch only)
- [x] **GPU-07**: ONNX Runtime CUDA memory options are measured before and after on the RTX 3090 Ti (per-session VRAM, with the noise band stated); they ship only if CPU/CUDA detection parity holds, and the real result is recorded even if it is "no measurable change"

### Speaker Tracking (ArcFace)

- [x] **TRACK-01**: `reframe --arcface` uses ArcFace embeddings so a speaker keeps the same track ID across cuts and occlusions, with fewer ID switches than IoU-only tracking on a two-speaker fixture
- [x] **TRACK-02**: When the ArcFace model is missing, reframe falls back to IoU-only tracking with a notice and exits 0; the 261 MB model is never downloaded without opt-in
- [x] **TRACK-03**: A GPU failure in the embedder falls back to CPU embedding instead of silently turning re-identification off
- [x] **TRACK-04**: `--arcface` embeds only new, unmatched or ambiguous detections and adds no more than a stated budget (target ≤30%) to face-stage time
- [x] **TRACK-05**: Reframe crops are positioned correctly on 1080p and 4K sources (the suspected 480p detection-space coordinate bug is verified and fixed if real)
- [x] **TRACK-06**: A reframe run reports how many tracks it found and how many re-identifications happened

### Brand Steps

- [x] **BRAND-05**: A branded batch (watermark, intro/outro, burned captions) completes with no ffmpeg on PATH
- [x] **BRAND-06**: Branded output matches the previous external-ffmpeg path (duration, frame count, visual golden check) on Windows, Linux and macOS
- [x] **BRAND-07**: `batch --check` verifies the filters brand steps need instead of requiring ffmpeg on PATH, and PNG logos work
- [x] **BRAND-08**: `.flv` is removed from brand-supported containers and asking for it gives a clear error
- [x] **BRAND-09**: Docs state exactly which commands still need an external ffmpeg after this change

### Hands-On UAT

- [x] **UAT-01**: Every v2.0 UAT check that can run on this Windows + WSL machine (RTX 3090 Ti) is run and its result recorded
- [x] **UAT-02**: Visual and audio checks have prepared commands and a results sheet, and the user's results are recorded
- [x] **UAT-03**: Mac and live-account checks are recorded as handed to the user with exact commands; any live post uses private, unlisted or test accounts, and paid API runs have a spend cap
- [x] **UAT-04**: Blockers found during UAT are fixed within the milestone; cosmetic findings are deferred; UAT is tracked at the granular item level and reports both counts (audit tool's 20 and the file-level items)

## Future Requirements

Deferred. Tracked but not in this roadmap.

- **GPU-F1**: Fully dynamic, free-VRAM-aware GPU scheduling beyond the derived default cap
- **TRACK-F1**: Speaker identity carried across files in a batch
- **TRACK-F2**: Gallery or EMA embeddings per track (only if the occlusion fixture shows a need)
- **FFMPEG-F1**: Remaining ~20 commands stop needing an external ffmpeg (falls out for free if the curated-CLI path is chosen in Phase 30)

## Out of Scope

| Item | Reason |
|------|--------|
| New user-facing features | v2.1 is a hardening milestone |
| Sharing one CUDA session across batch workers | Workers are subprocesses; sessions are per-process, so capping is the only option |
| Widening the shared `isAllowedBaseUrl` | Social posting and OAuth rely on it; ComfyUI gets its own opt-in |
| Linking OpenCV for face alignment | Not linked on Windows; alignment is done in pure Nim |
| Switching to InsightFace weights | License unresolved; the pinned `arcfaceresnet100-8.onnx` stays |
| Doing both in-process and curated-CLI brand paths | Phase 30 build spike picks one |

## Traceability

| Requirement | Phase | Status |
|-------------|-------|--------|
| FIX-01 | Phase 27 | Complete |
| FIX-02 | Phase 27 | Complete |
| FIX-03 | Phase 27 | Complete |
| FIX-04 | Phase 27 | Complete |
| FIX-05 | Phase 27 | Complete |
| GPU-04 | Phase 28 | Complete |
| GPU-05 | Phase 28 | Complete |
| GPU-06 | Phase 28 | Complete |
| GPU-07 | Phase 28 | Complete |
| TRACK-01 | Phase 29 | Complete |
| TRACK-02 | Phase 29 | Complete |
| TRACK-03 | Phase 29 | Complete |
| TRACK-04 | Phase 29 | Complete |
| TRACK-05 | Phase 29 | Complete |
| TRACK-06 | Phase 29 | Complete |
| BRAND-05 | Phase 30 | Complete |
| BRAND-06 | Phase 30 | Complete |
| BRAND-07 | Phase 30 | Complete |
| BRAND-08 | Phase 30 | Complete |
| BRAND-09 | Phase 30 | Complete |
| UAT-01 | Phase 31 | Complete |
| UAT-02 | Phase 31 | Complete |
| UAT-03 | Phase 31 | Complete |
| UAT-04 | Phase 31 | Complete |

**Coverage:**
- v2.1 requirements: 24 total
- Mapped to phases: 24 ✓
- Unmapped: 0

---
*Requirements defined: 2026-12-15*
*Last updated: 2026-12-15 after milestone research*
