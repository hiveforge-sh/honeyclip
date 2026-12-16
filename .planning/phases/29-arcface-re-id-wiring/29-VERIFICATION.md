---
phase: 29-arcface-re-id-wiring
verified: 2026-12-15T23:00:00Z
status: passed
score: 6/6 success criteria verified (TRACK-01..06 satisfied)
overrides_applied: 0
gaps: []
---

# Phase 29: ArcFace Re-ID Wiring Verification Report

**Phase Goal:** `reframe --arcface` keeps a speaker on the same track ID across cuts and occlusions, cheaply, with safe fallbacks, and crops land correctly on any source resolution.
**Re-verification:** No, initial verification.
**Method:** read-only. Source, tests and README were read and the orchestrator's run evidence was cross-checked against them. Nothing was compiled or run, per instruction.

## Success Criteria

| # | Criterion | Req | Status | Evidence |
|---|-----------|-----|--------|----------|
| 1 | Fewer ID switches than IoU-only on a two-speaker fixture | TRACK-01 | VERIFIED | `tests/ml/t_reid_fixture.nim:157-161` asserts IoU switches >= 2 (non-vacuous), ArcFace < IoU, not disabled, falseMerges == 0. Run evidence: IoU 6 switches / 8 tracks, ArcFace 0 / 2, on CPU and CUDA. A mock-embedding tracker test (`t_reid_tracker`, 25 OK) covers the logic without ONNX (D-10). Re-ID is a separate appearance stage after the IoU stage, with gallery cap 16 (`src/tracking/tracker.nim:51-53`, D-07). |
| 2 | Crops land on the speaker at 1080p and 4K | TRACK-05 | VERIFIED | The bug was real and is fixed: `DetectHeight` is defined once (`src/ml/facedetect.nim:14`) and used as the `faces()` default (`src/analyze/faces.nim:715`) and by reframe (`src/cmds/reframe.nim:216`). Boxes go through `detectionToSource` then `cropOriginFor` (`src/cmds/reframe.nim:408-414`; helpers at `src/reframe/crop.nim:216,237`). Unit `reframe-scale-*` and E2E ReframeScaleTests (720p/1080p/4K, right-aligned clips) pass (`test_reframe.py` 13 OK). Residual: IN-01, an x-scale of about 2 px at 1080p, is documented and harmless. |
| 3 | Missing model gives a notice, IoU-only and exit 0; no download without opt-in | TRACK-02 | VERIFIED | The model is resolved only when `--arcface` is given (`reframe.nim:231`). Only `auto` can download, and a size notice goes to stderr first (`reframe.nim:234-248`). Any `res.err` gives a warning and `track = tmIou` (`:252-254`), so reframe continues. `--arcface` with `--no-faces` is ignored (`:206`). Run evidence: "Tracks: 8 found, 0 re-identifications (IoU only)" with exit 0. E2E ArcfaceFallbackTests use an empty models dir and a dead URL. |
| 4 | An embedder GPU failure falls back to CPU, not a silent disable | TRACK-03 | VERIFIED | `src/tracking/reid_embed.nim` reopens on CPU for open, warm-up and run failures, with a sticky retry of the same face (`:94-175`). A CPU failure sets `disabled` with a loud notice (`:50`, `:88`). reframe prints one `[gpu-fallback]` line, and the CPU-failure line is separate (`reframe.nim:274-298`, IN-05). `reid_fault.sh` on the RTX 3090 Ti: open/warmup/run faults give backend cpu with 6 re-IDs; a CPU fault gives IoU-only with a loud notice. CR-01 fixed: a degraded run is not cached under the ArcFace key (`trackingCacheable`). |
| 5 | Embeds only new/unmatched/ambiguous detections; at most 30% added to face-stage time | TRACK-04 | VERIFIED | The gate is in `tracker.nim:85-88` (ambiguity), `:211-245` (unmatched and cut cases; min size 40 px, min confidence 0.5, cap 4 embeds per sample), with per-reason counters. `reid_budget.sh`: face720 cpu 6.4% / cuda -4.4%, face2speakers cpu 25.4% / cuda 2.0%, `REID_BUDGET: PASS (bar 30%)`. Model open time is reported separately, per D-05. Caveat: the CPU two-speaker margin is 25.4% against a 30% bar (README quotes 28.2% from a separate run), which is under the bar but not by a wide margin. |
| 6 | Each run reports tracks found and re-identifications | TRACK-06 | VERIFIED | `reframe.nim:507-518` prints `Tracks: N found, M re-identifications (ArcFace on <backend> / IoU only / from cache)`. Counts come from `lastTrackingStats()`, and a cache hit derives them from stored `trackId`/`reid` (`faces.nim:44-45,670-686,767-771`). Run evidence: "Tracks: 2 found, 6 re-identifications (ArcFace on cpu)". E2E TrackReportTests cover the cache hit. |

## Decisions D-01..D-10

| D | Status | Evidence |
|---|--------|----------|
| D-01 TRACK-05 first, pure helper, shared constant | Honoured | `crop.nim:213-237`, `facedetect.nim:14` |
| D-02 tracking and follow only with `--arcface`; plain reframe is unchanged | Honoured | `reframe.nim:354-375` (`track != tmOff` branch, else largest-face) |
| D-03 embedder GPU failure falls back to CPU even under explicit `--gpu cuda` | Honoured | `reid_embed.nim:94-175`, `reid_fault.sh` |
| D-04 model fallback, opt-in download with a size notice | Honoured | `reframe.nim:227-265` |
| D-05 budget on steady-state `faces()`, load time separate, gating and caps | Honoured | `reid_budget.sh`, `tracker.nim:51-53` |
| D-06 tracks found = confirmed tracks; report line format | Honoured | `reframe.nim:518`, `faces.nim:604` |
| D-07 gallery of 16, separate appearance stage, maxAge in samples | Honoured | `tracker.nim:51-53` (galleryCap 16, reidThreshold, reidMargin) |
| D-08 cache version bump, trackId/reid stored, key includes tracking mode and model identity | Honoured | `faces.nim:645-649,670-686`; arcfaceId from SHA or file fingerprint, `reframe.nim:257-264` |
| D-09 margin-expanded square crop, bilinear, no landmark alignment | Honoured | t_embedder golden crop (22 OK) |
| D-10 synthesized fixture, IoU >= 2 switches, mock test | Honoured | `t_reid_fixture.nim:157`, `make_test_media.sh`, `t_reid_score` |

## Anti-patterns and debt markers

No TBD/FIXME/XXX in the phase source or test files scanned (`src/tracking`, `src/analyze/faces.nim`, `src/cmds/reframe.nim`, `src/reframe`, the t_reid*/t_embedder tests and `test_reframe.py`). The review (CR-01, WR-01..04, IN-02/03/05) was fixed and tested; no stubs found in the wiring.

## Residual items (not gaps)

- IN-01 (x scale from srcH/480, about 2 px at 1080p) and IN-04 (unused config fields, trackId clamped to int16) were deliberately left, and both are documented in 29-REVIEW-FIX.md. IN-04 means a track id above 32767 would clamp in the cache; that is unreachable for realistic clips.
- Known deviation, already recorded in 29-05: the shipped FFmpeg lacks scdet, so a native per-frame cut score is used. Cut handling is therefore tracker-side. The adaptive sampler never sees scene changes (pre-existing, out of scope).
- Bookkeeping, not code: ROADMAP.md Phase 29 plan checkboxes and the REQUIREMENTS.md TRACK-01..06 rows still read Pending/unchecked. Tick them when closing the phase.
- The orchestrator's full-suite result is not included here and was not run by this verifier.

## Human verification

None required. Crop placement and the fixture scores are asserted by tests rather than judged visually.

## Verdict

The goal is achieved. All six success criteria are backed by code, tests and run evidence. The one soft spot is the CPU two-speaker budget at 25.4% against a 30% bar, which passes but has limited headroom.

---

_Verified: 2026-12-15_
_Verifier: Claude (gsd-verifier)_
