# Roadmap: honeyclip Engagement Analysis

## Overview

honeyclip transforms long-form video into engagement-analyzed content with transcript extraction, multi-modal scoring, speaker tracking, and auto-reframing. v1.0 delivered the core engagement platform (Phases 1-10), v1.1 closed tech debt (Phases 11-14), v2.0 added workflow automation, AI features, social publishing and GPU face detection (Phases 15-26), and v2.1 hardens it by closing the debt carried from v2.0 and running the outstanding hands-on UAT (Phases 27-31, no new features).

## Milestones

- ✅ **v1.0 Engagement Analysis** — Phases 1-10 (shipped 2026-02-04)
- ✅ **v1.1 Polish** — Phases 11-14 (shipped 2026-02-05)
- ✅ **v2.0 Workflow, Performance & AI Features** — Phases 15-26 (shipped 2026-12-15)
- 🚧 **v2.1 Hardening** — Phases 27-31 (in progress)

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

<details>
<summary>✅ v2.0 Workflow, Performance & AI Features (Phases 15-26) — SHIPPED 2026-12-15</summary>

- [x] Phase 15: Performance Foundation (3/3 plans) — completed 2026-02-13
- [x] Phase 16: Batch Processing Foundation (3/3 plans) — completed 2026-02-14
- [x] Phase 17: Virality Scoring (3/3 plans) — completed 2026-02-14
- [x] Phase 18: Chapter Detection (3/3 plans) — completed 2026-02-14
- [x] Phase 19: Brand Templates (3/3 plans) — completed 2026-02-15
- [x] Phase 20: Preview Generation (2/2 plans) — completed 2026-02-15
- [x] Phase 21: AI B-Roll Integration (3/3 plans) — completed 2026-05-08
- [x] Phase 22: AI Audio Enhancement (4/4 plans) — completed 2026-10-28
- [x] Phase 23: AI Voice-over (12/12 plans) — completed 2026-12-11
- [x] Phase 24: Social Posting (19/19 plans) — completed 2026-12-11
- [x] Phase 25: Batch and Brand Repair (17/17 plans) — completed 2026-12-11 (gap closure)
- [x] Phase 26: GPU and Memory Wiring (16/16 plans) — completed 2026-12-15 (gap closure)

**Full details:** `.planning/milestones/v2.0-ROADMAP.md`

</details>

### 🚧 v2.1 Hardening (In Progress)

**Milestone Goal:** Close every debt item carried from v2.0 and the outstanding hands-on UAT, with no new features.

- [x] **Phase 27: Small Fixes** - broll face detection flags, ComfyUI URL validation with LAN opt-in, orphan module removal (completed 2026-12-15)
- [x] **Phase 28: Batch GPU Control** - choose, cap and safely fall back the GPU backend in batch runs (completed 2026-12-16)
- [x] **Phase 29: ArcFace Re-ID Wiring** - speakers keep the same track ID across cuts and occlusions in reframe (completed 2026-12-16)
- [x] **Phase 30: Brand Steps Off External ffmpeg** - branded batches run with no ffmpeg on PATH
 (completed 2026-12-17)

- [x] **Phase 31: Hands-On UAT** - run, record and close out every v2.0 UAT item, with a gap-closure slot (completed 2026-12-18)

## Phase Details

### Phase 27: Small Fixes

**Goal**: Five known small defects are gone: broll face detection is controllable and survives `-q`, ComfyUI URLs are validated up front with a safe LAN opt-in, and the orphaned buffer pool is deleted
**Depends on**: Nothing (first phase of v2.1)
**Requirements**: FIX-01, FIX-02, FIX-03, FIX-04, FIX-05
**Research flag**: Standard (no phase research needed)
**Success Criteria** (what must be TRUE):

  1. User runs `broll -q` and face detection still runs and honors `--gpu`; only progress output is suppressed
  2. User runs `broll --no-faces` and face detection is skipped
  3. User passes a ComfyUI URL that is neither https nor loopback http and gets an error naming the rule and exit code 2 before any network probe
  4. User sets the dedicated opt-in flag or env var and a plain-http LAN/WSL/Docker ComfyUI URL is accepted, while social posting and OAuth URL checks stay as strict as before
  5. `nimble test` builds and passes with `src/ml/buffer_pool.nim` and its test block gone

**Plans**: 3 plans

Plans:

- [x] 27-01-PLAN.md — (wave 1) Remove orphaned buffer_pool.nim and its unit test block; prove nimble test/make (FIX-05)
- [x] 27-02-PLAN.md — (wave 2) ComfyUI URL policy module (strict + --allow-insecure-comfy / HONEYCLIP_ALLOW_INSECURE_COMFY opt-in) with unit tests (FIX-03, FIX-04)
- [x] 27-03-PLAN.md — (wave 3) broll CLI: -q keeps faces, --no-faces, exit-2 URL gate before any probe, E2E tests, README (FIX-01..04)

### Phase 28: Batch GPU Control

**Goal**: Users control which GPU backend a batch uses, batch never exhausts VRAM with too many CUDA workers, and a GPU failure on one file costs a CPU retry instead of the file
**Depends on**: Phase 27
**Requirements**: GPU-04, GPU-05, GPU-06, GPU-07
**Research flag**: Needs research (touches `faces.nim` error paths; must land before Phase 29, which touches the same paths)
**Decisions recorded**: Explicit `--gpu cuda` failures retry once on CPU at the batch layer only (D-04 relaxed for batch); standalone `engage --gpu cuda` stays fatal.
**Success Criteria** (what must be TRUE):

  1. User picks the batch backend with `batch --gpu`, a template `gpu` key or `HONEYCLIP_GPU`, with precedence flag > env > template > auto, and `batch --check` rejects an invalid value
  2. A batch with more workers than the VRAM-derived cap runs only that many files on CUDA at once; the overflow files run on CPU and the log says so (cap overridable)
  3. A file that fails on the GPU, including with explicit `--gpu cuda`, is retried once on CPU with a visible notice, and the batch summary shows how many files fell back
  4. Standalone `engage --gpu cuda` still fails fatally when CUDA is unavailable
  5. Per-session CUDA VRAM on the RTX 3090 Ti is measured before and after the ORT memory options (figures and noise band recorded, "no measurable change" is an acceptable recorded result); the options ship only if CPU/CUDA detection parity still holds

**Plans**: 5 plans

Plans:

- [x] 28-01-PLAN.md — (wave 1) VRAM sampler + recorded before numbers, selectable ORT CUDA memory options, variant measurements, ship only with parity (GPU-07)
- [x] 28-02-PLAN.md — (wave 2) Pure src/batch/gpugate.nim + [gpu-failure]/[gpu-fallback] markers; Wave 0 t_gpugate.nim and E2E scaffold test_gpu.py (GPU-04..06)
- [x] 28-03-PLAN.md — (wave 3) batch --gpu / template gpu / HONEYCLIP_GPU precedence, --gpu-workers, exit-2 problems, --check GPU line, --gpu into engage argv (GPU-04, GPU-05)
- [x] 28-04-PLAN.md — (wave 4) CUDA slot gate + CPU overflow, one CPU retry on GPU failure, fallback counts and summary, faces.nim two-line marker diff (GPU-05, GPU-06)
- [x] 28-05-PLAN.md — (wave 5) README, real RTX 3090 Ti capped batch run, full suites, validation sign-off (GPU-04..07)

### Phase 29: ArcFace Re-ID Wiring

**Goal**: `reframe --arcface` keeps a speaker on the same track ID across cuts and occlusions, cheaply, with safe fallbacks, and crops land correctly on any source resolution
**Depends on**: Phase 28
**Requirements**: TRACK-01, TRACK-02, TRACK-03, TRACK-04, TRACK-05, TRACK-06
**Research flag**: Needs research. First plan: verify the 480p detection-space versus source coordinate question (TRACK-05) before building re-ID on top of it.
**Success Criteria** (what must be TRUE):

  1. On a two-speaker fixture, `reframe --arcface` produces fewer track-ID switches than IoU-only tracking across cuts and occlusions
  2. Reframe crops are positioned on the speaker on 1080p and 4K sources, not just 480p
  3. With the ArcFace model missing, reframe prints a fallback notice, tracks with IoU only and exits 0; the 261 MB model is never downloaded without opt-in
  4. If the embedder fails on the GPU, reframe continues with CPU embedding rather than silently disabling re-identification
  5. `--arcface` embeds only new, unmatched or ambiguous detections and adds no more than the stated budget (target 30%) to face-stage time
  6. Each reframe run reports how many tracks it found and how many re-identifications happened

**Plans**: 8 plans

Plans:

- [x] 29-01-PLAN.md — (wave 1) TRACK-05 fix: DetectHeight + detectionToSource/cropOriginFor with unit tests, reframe wired, right-aligned 1080p/4K clips, first reframe E2E (TRACK-05)
- [x] 29-02-PLAN.md — (wave 2) Two-speaker fixture (SHA-pinned public-domain NASA portrait), ground truth, ID-switch scorer, YuNet sanity (TRACK-01)
- [x] 29-03-PLAN.md — (wave 3) TDD re-ID tracker core: two-stage IoU + appearance matching, embed gating, lost-track gallery, counters, mock-embedding tests (TRACK-01, TRACK-04, TRACK-06)
- [x] 29-04-PLAN.md — (wave 4) Embedder fail-safe: OrtError surfaced, margin-square bilinear crop, ReidEmbedder CPU fallback on open/run (TRACK-03)
- [x] 29-05-PLAN.md — (wave 5) faces() tracking before slot release, face cache v2 (trackId/reid), cache key, lastTrackingStats, harness --track/--arcface (TRACK-01, TRACK-03, TRACK-04, TRACK-06)
- [x] 29-06-PLAN.md — (wave 6) reframe --arcface: resolution + fallbacks, follow-the-track selection, Tracks report, [gpu-fallback] marker, README, E2E (TRACK-01, TRACK-02, TRACK-03, TRACK-06)
- [x] 29-07-PLAN.md — (wave 7) Real-model fixture: ID switches IoU vs ArcFace on CPU/CUDA, threshold calibration (TRACK-01)
- [x] 29-08-PLAN.md — (wave 8) 30% budget measurement, embedder VRAM, forced real-GPU fallback, README numbers, full suites, validation sign-off (TRACK-03, TRACK-04, all)

### Phase 30: Brand Steps Off External ffmpeg

**Goal**: Branded batches (watermark, intro/outro, burned captions) run with no ffmpeg on PATH and produce the same output as before, with honest docs on what still needs an external ffmpeg
**Depends on**: Phase 27 (build spike can run in parallel with Phases 28-29)
**Requirements**: BRAND-05, BRAND-06, BRAND-07, BRAND-08, BRAND-09
**Research flag**: Needs research (highest-risk phase)
**Decisions recorded**:

  - Brand path is decided after a build spike. The first plan rebuilds FFmpeg with the overlay, colorchannelmixer, concat, fps, setsar and ass filters, zlib (PNG) and libass + FreeType + HarfBuzz + FriBidi. The user then picks in-process libav* versus a curated ffmpeg CLI shipped beside the binary. Only one path is built.
  - `.flv` is dropped from brand containers.
  - If the curated-CLI path is chosen, FFMPEG-F1 (remaining ~20 commands) falls out for free.

**Success Criteria** (what must be TRUE):

  1. User runs a branded batch (watermark, intro/outro, burned captions) on a machine with no ffmpeg on PATH and it completes
  2. Branded output matches the previous external-ffmpeg result in duration, frame count and a visual golden check on Windows, Linux and macOS
  3. `batch --check` verifies the filters brand steps need instead of requiring ffmpeg on PATH, and a PNG logo works as a watermark
  4. Asking for `.flv` in a brand step gives a clear error
  5. Docs list exactly which commands still need an external ffmpeg after this change

**Plans**: 14 plans (2 Path B or 3 Path A branch plans run; the other branch records itself as skipped)

Plans:

- [x] 30-01-PLAN.md — (wave 1) Build spike: libass/FreeType/HarfBuzz/FriBidi/zlib + brand filters, nim.cfg link line, Wave 0 filter test, golden calibration; checkpoint A vs B + license (BRAND-07, BRAND-06)
- [x] 30-02-PLAN.md — (wave 1) Drop .flv from brand containers with a clear error (BRAND-08)
- [x] 30-03-PLAN.md — (wave 1) Gate the face-analysis fps prefilter off (D-03) (BRAND-05)
- [x] 30-04-PLAN.md — (wave 2) No-ffmpeg E2E harness and golden A/B tests vs the external-ffmpeg path (BRAND-05/06/07)
- [x] 30-05-PLAN.md — (wave 3) Bundle Liberation Sans Bold, pinned + hash-checked, always via fontsdir (D-04) (BRAND-05/06)
- [x] 30-06-PLAN.md — (wave 4) batch --check capability probes instead of ffmpeg on PATH (BRAND-07)
- [x] 30-07-PLAN.md — (wave 5, Path B) ffmpeg-hc brand-only resolver and wiring (BRAND-05)
- [x] 30-08-PLAN.md — (wave 6, Path B) Ship ffmpeg-hc, validate it, Windows E2E (BRAND-05/06/07)
- [x] 30-09-PLAN.md — (wave 5, Path A) In-process render core + hidden brand-pass subcommand (BRAND-05)
- [x] 30-10-PLAN.md — (wave 6, Path A) Multi-input watermark and ordered join (BRAND-05/06/07)
- [x] 30-11-PLAN.md — (wave 7, Path A) Wire batch and caption burn, revert probe flags, Windows E2E (BRAND-05/06/07)
- [x] 30-12-PLAN.md — (wave 8) Apply license option, third-party notices (BRAND-05)
- [x] 30-13-PLAN.md — (wave 9) Windows goldens + full suite, Path A switch decision, docs on external ffmpeg (BRAND-09, BRAND-06, BRAND-05)
- [x] 30-14-PLAN.md — (wave 10) Always-run brand step in smoke.yml, ask-then-push PR, per-OS results (BRAND-06)

### Phase 31: Hands-On UAT

**Goal**: Every v2.0 UAT item is run, handed off with exact commands, or recorded as deferred with a reason, and blockers found are fixed
**Depends on**: Phases 27, 28, 29, 30 (UAT runs against the hardened build)
**Requirements**: UAT-01, UAT-02, UAT-03, UAT-04
**Research flag**: Standard (no phase research needed)
**Decisions recorded**: UAT is tracked at the granular item level and reports both counts (the audit tool's 20 and the file-level items). Includes a gap-closure slot for blockers found.
**Success Criteria** (what must be TRUE):

  1. Every UAT check that can run on this Windows + WSL machine (RTX 3090 Ti) has been run and its result recorded
  2. Visual and audio checks have prepared commands and a results sheet, and the user's results are recorded in it
  3. Mac and live-account checks are recorded as handed to the user with exact commands; live posts use private, unlisted or test accounts and paid API runs have a spend cap
  4. Blockers found are fixed within the milestone and cosmetic findings are listed as deferred
  5. The UAT report states both the granular item count and the file-level count, and the two reconcile

**Plans**: 10 plans

Plans:
**Wave 1**

- [x] 31-01-PLAN.md — (wave 1) Fresh nimble make + build stamp; 31-UAT.md with all 37 rows; check_uat.py (20/37/11 reconciliation, per-class checks, secret scan); evidence convention (UAT-01, UAT-04)
- [x] 31-02-PLAN.md — (wave 1) Facts sheet and six user decisions DEC-1..DEC-6: accounts, spend cap, ComfyUI, Piper/DeepFilterNet, WSL Linux build, Task Scheduler (UAT-01, UAT-03)

**Wave 2** *(blocked on Wave 1 completion)*

- [x] 31-03-PLAN.md — (wave 2) Blocking package-legitimacy check, then install only the approved tools outside the repo (UAT-01, UAT-02)

**Wave 3** *(blocked on Wave 2 completion)*

- [x] 31-04-PLAN.md — (wave 3) Class-a preview and broll items 20-1/2/4/5/6, 21-0..21-3, PREV-02 re-measure, free 21-4 cost gate (UAT-01)

**Wave 4** *(blocked on Wave 3 completion)*

- [x] 31-05-PLAN.md — (wave 4) 19-2 brand order with no ffmpeg on PATH, 22-1, 26-3 Windows CUDA stand-in (UAT-01)

**Wave 5** *(blocked on Wave 4 completion)*

- [x] 31-06-PLAN.md — (wave 5) Social on loopback mocks: 24-2 dry run, 24-9 queue, 24-10 Task Scheduler per DEC-6, 24-11 clean-folder HTTPS, 24-12 (UAT-01)

**Wave 6** *(blocked on Wave 5 completion)*

- [x] 31-07-PLAN.md — (wave 6) 24-13 and 26-3 on a Linux WSL build per DEC-5, or hand-off (UAT-01, UAT-03)

**Wave 7** *(blocked on Wave 6 completion)*

- [x] 31-08-PLAN.md — (wave 7) Visual/audio package: 6 class-b outputs, objective pre-checks, run script and results sheet; one shared voice download (UAT-02)

**Wave 8** *(blocked on Wave 7 completion)*

- [x] 31-09-PLAN.md — (wave 8) Mac and live/paid hand-off sheet: 14 class c/d items (+24-13/26-3 if handed off) with accounts, caps, cleanup (UAT-03)

**Wave 9** *(blocked on Wave 8 completion)*

- [x] 31-10-PLAN.md — (wave 9) Record user results, triage findings (open blockers route to /gsd:plan-phase 31 --gaps), mirror into source UAT files with secret scan, final reconciled counts (UAT-02, UAT-03, UAT-04)

## Progress

| Milestone | Phases | Plans | Status | Shipped |
|-----------|--------|-------|--------|---------|
| v1.0 Engagement Analysis | 1-10 | 49 | Complete | 2026-02-04 |
| v1.1 Polish | 11-14 | 10 | Complete | 2026-02-05 |
| v2.0 Workflow, Performance & AI Features | 15-26 | 88 | Complete | 2026-12-15 |
| v2.1 Hardening | 27-31 | 0/TBD | In progress | — |

**v2.1 phase progress** (execution order 27 → 28 → 29 → 30 → 31; the Phase 30 build spike may run in parallel with 28-29):

| Phase | Plans Complete | Status | Completed |
|-------|----------------|--------|-----------|
| 27. Small Fixes | 3/3 | Complete    | 2026-12-15 |
| 28. Batch GPU Control | 5/5 | Complete    | 2026-12-16 |
| 29. ArcFace Re-ID Wiring | 8/8 | Complete    | 2026-12-16 |
| 30. Brand Steps Off External ffmpeg | 14/14 | Complete    | 2026-12-17 |
| 31. Hands-On UAT | 15/15 | Complete    | 2026-12-18 |

---
*Roadmap updated: 2026-12-15 — v2.1 Hardening phases 27-31 added*
