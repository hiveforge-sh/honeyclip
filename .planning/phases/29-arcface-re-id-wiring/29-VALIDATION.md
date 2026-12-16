---
phase: 29
slug: arcface-re-id-wiring
status: complete
nyquist_compliant: true
wave_0_complete: true
created: 2026-12-15
---

# Phase 29 — Validation Strategy

> Per-phase validation contract for feedback sampling during execution.
> Source: 29-RESEARCH.md "Validation Architecture", decisions D-01..D-10 in 29-CONTEXT.md.

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | Nim `std/unittest` (one binary per `tests/ml/t_*.nim`, plus `tests/unit.nim`); Python `unittest` E2E `tests/test_reframe.py` (new in 29-01) |
| **Config file** | none (flags in `tests/run_nim_test.sh` and `honeyclip.nimble`) |
| **Quick run command** | `bash tests/run_nim_test.sh tests/ml/t_reid_tracker.nim` (pure, mock embeddings, no ONNX) |
| **Full suite command** | every `tests/ml/t_*.nim`, `tests/batch/t_*.nim`, `tests/social/t_*.nim`, `tests/unit*.nim` via `run_nim_test.sh` one at a time, then `python tests/test_reframe.py -v` and `python tests/test_batch.py` |
| **Estimated runtime** | quick ~2-4 min on Windows (compile dominated); full ~30-40 min |

Windows realities: `run_nim_test.sh` deletes the exe, compiles, waits until no `nim.exe` runs, then prints `RUN_NIM_TEST: rc=N ok=N failed=N`. Never two compiles at once. `nimble make` returns early and prints a spurious "Failed to execute task": wait for nim.exe and check the honeyclip.exe mtime. Real-model and GPU runs need, in the same Git Bash shell: `CUDA_PATH` (CUDA v12.9), `HONEYCLIP_CUDA_DIR='C:\Users\Preston\cudnn9\nvidia\cudnn\bin'`, `HONEYCLIP_ORT_DIR="$PWD/build/lib/ort"`, `HONEYCLIP_FACE_MODEL=tests/fixtures/yunet/face_detection_yunet_2026may.onnx`, `HONEYCLIP_ARCFACE_MODEL="$LOCALAPPDATA/honeyclip/models/arcfaceresnet100-8.onnx"`.

---

## Sampling Rate

- **After every task commit:** the single touched test file via `run_nim_test.sh` (or `python tests/test_reframe.py -v` for E2E tasks)
- **After every plan wave:** `tests/unit.nim` plus every `tests/ml/t_*.nim` touched so far, one at a time, plus `python tests/test_reframe.py -v` once honeyclip.exe is rebuilt
- **Before `/gsd:verify-work`:** full suite green plus the recorded measurements: ID switches IoU-only vs ArcFace (CPU and CUDA), face-stage overhead % per clip x backend, embedder VRAM, forced `[gpu-fallback]` runs, chosen re-ID threshold/margin
- **Max feedback latency:** one test file compile + run per task (~2-4 min on Windows)

---

## Per-Task Verification Map

| Task | Plan | Wave | Requirement | Test Type | Automated Command | Status |
|------|------|------|-------------|-----------|-------------------|--------|
| 29-01-T1 | 01 | 1 | TRACK-05 | unit | `bash tests/run_nim_test.sh tests/unit.nim` (`reframe-scale-*`) | ✅ green |
| 29-01-T2 | 01 | 1 | TRACK-05 | E2E | `python tests/test_reframe.py -v` (ReframeScaleTests: 720p, 1080p right, 4K right) | ✅ green |
| 29-02-T1 | 02 | 2 | TRACK-01 | unit | `bash tests/run_nim_test.sh tests/ml/t_reid_score.nim` | ✅ green |
| 29-02-T2 | 02 | 2 | TRACK-01 | fixture sanity | `bash tests/ml/make_test_media.sh` + harness face counts per segment (recorded) | ✅ green |
| 29-03-T1/T2 | 03 | 3 | TRACK-01, TRACK-04, TRACK-06 | unit (mock) | `bash tests/run_nim_test.sh tests/ml/t_reid_tracker.nim`; regression `tests/unit.nim` | ✅ green |
| 29-04-T1 | 04 | 4 | TRACK-03 | unit | `bash tests/run_nim_test.sh tests/ml/t_embedder.nim` (golden crop) | ✅ green |
| 29-04-T2 | 04 | 4 | TRACK-03 | unit | `bash tests/run_nim_test.sh tests/ml/t_embedder.nim` (factory-injected open/run failures) | ✅ green |
| 29-05-T1 | 05 | 5 | TRACK-01, TRACK-06 | unit | `bash tests/run_nim_test.sh tests/ml/t_facecache.nim` | ✅ green |
| 29-05-T2 | 05 | 5 | TRACK-01, TRACK-03, TRACK-04 | unit + integration | `bash tests/run_nim_test.sh tests/ml/t_facecache.nim` (foldCutScore; faces() tmIou found == 1, cache hit, cutSamples == 3 on the fixture, tmOff ids -1); `nimble make` | ✅ green |
| 29-05-T3 | 05 | 5 | TRACK-04, TRACK-06 | harness | `build/faces_harness.exe ... --track iou` JSON assertions | ✅ green |
| 29-06-T1 | 06 | 6 | TRACK-01 | unit | `bash tests/run_nim_test.sh tests/ml/t_reframe_follow.nim` | ✅ green |
| 29-06-T2 | 06 | 6 | TRACK-02, TRACK-03, TRACK-06 | build + smoke | `nimble make`; reframe --arcface smoke prints Tracks line | ✅ green |
| 29-06-T3 | 06 | 6 | TRACK-02, TRACK-06 | E2E | `python tests/test_reframe.py -v` (ArcfaceFallbackTests, TrackReportTests) | ✅ green |
| 29-07-T1/T2 | 07 | 7 | TRACK-01 | integration (real model, opt-in) | `bash tests/run_nim_test.sh tests/ml/t_reid_fixture.nim` (CPU and `HONEYCLIP_TEST_GPU=cuda`) | ✅ green |
| 29-08-T1 | 08 | 8 | TRACK-04 | measurement | `GPUS="cpu cuda" bash tests/ml/reid_budget.sh` -> `REID_BUDGET: PASS (bar 30%)` (bar hard-coded); plus one real-motion resources/ clip with cutSamples/embedCalls recorded | ✅ green |
| 29-08-T2 | 08 | 8 | TRACK-03 | measurement (GPU) | `bash tests/ml/reid_fault.sh` -> `REID_FAULT: PASS` (open/run/cpu faults + unforced CUDA); `tests/ml/vram_before_after.sh` rows | ✅ green |
| 29-08-T3 | 08 | 8 | all | full suite | all suites + README check + this file signed off | ✅ green |

## Requirement / Success-Criterion Map

| ROADMAP criterion | Req | Behavior | Test Type | Automated Command | Pass bar |
|-------------------|-----|----------|-----------|-------------------|----------|
| SC2 | TRACK-05 | `detectionToSource`: 480/720/1080/4K numbers, odd sizes, sub-480 sources, clamping | unit | `tests/unit.nim` `reframe-scale-*` | exact values |
| SC2 | TRACK-05 | speaker inside the crop on 720p, 1080p and 4K output (right-aligned clips fail on the old code) | E2E | `python tests/test_reframe.py -v` ReframeScaleTests | crop contains face centre, within W/4 unless clamped |
| SC1 | TRACK-01 | fewer ID switches with embeddings than IoU-only on a scripted cut/swap/occlusion/close-up scenario | unit (mock) | `tests/ml/t_reid_tracker.nim` | IoU-only >= 2 switches; ArcFace < IoU-only (0 expected) |
| SC1 | TRACK-01 | same on the real two-speaker fixture with the real model, CPU and CUDA | integration (opt-in) | `tests/ml/t_reid_fixture.nim` | IoU-only >= 2; ArcFace < IoU-only (D-10) |
| SC1 | TRACK-01 | reframe follows the speaker by track id with a 0.5 s hold | unit | `tests/ml/t_reframe_follow.nim` | all cases |
| SC3 | TRACK-02 | no `--arcface`: no model activity, no Tracks line; missing path / failed auto download / junk model: one notice, IoU only, exit 0, no files in an empty models dir | E2E | `python tests/test_reframe.py -v` ArcfaceFallbackTests | rc 0 + exact notice texts |
| SC3 | TRACK-02 | `resolveArcfaceModel` never downloads for "" or a path | unit | `tests/ml/t_embedder.nim` (existing) | existing checks |
| SC4 | TRACK-03 | CUDA open/run failure -> CPU embedding, recovered, notice; CPU failure -> loud disable | unit | `tests/ml/t_embedder.nim` | exact notices, sticky |
| SC4 | TRACK-03 | forced CUDA failure on the real GPU keeps re-ID on CPU | measurement | `bash tests/ml/reid_fault.sh` (29-08) | REID_FAULT: PASS |
| SC1/SC5 | TRACK-01, TRACK-04 | cut between two 1 fps samples is flagged (running-max cut score, dedicated threshold with verified scale; fixture cuts at 6.4/20.4/24.4 s) | integration | `tests/ml/t_facecache.nim` faces() suite | cutSamples == 3 |
| SC5 | TRACK-04 | gating: no embed for a clear match; embed on unmatched/ambiguous/cut; small faces skipped; cap respected | unit (mock) | `tests/ml/t_reid_tracker.nim` | exact counters |
| SC5 | TRACK-04 | steady-state face-stage overhead (D-05 definition; model open, hash and warm-up inference reported separately) | measurement | `tests/ml/reid_budget.sh` | <= 30% (hard-coded) on {face720, face2speakers} x {cpu, cuda}; real-motion resources clip recorded |
| SC6 | TRACK-06 | `Tracks: N found, M re-identifications (...)`, also from cache | E2E | `python tests/test_reframe.py -v` TrackReportTests | exact line, same counts on cache hit |
| SC6 | TRACK-06 | confirmed vs created counts; countTracks from cached results | unit | `tests/ml/t_reid_tracker.nim` | exact counts |
| cache | TRACK-01/06 | v2 round trip with trackId/reid; v1 file is a miss; key differs only when tracking is on | unit | `tests/ml/t_facecache.nim` | all cases |
| regression | — | 19 legacy tracker tests, embedder tests, all prior suites | unit | `tests/unit.nim`, `t_embedder.nim`, full suite | green |

*Status: ⬜ pending · ✅ green · ❌ red · ⚠️ flaky*

---

## Wave 0 Requirements

- [x] `tests/test_reframe.py` — first reframe E2E (TRACK-05 in 29-01; TRACK-02/06 in 29-06)
- [x] `tests/ml/make_test_media.sh` — `face1080r_10s.mp4`, `face4kr_10s.mp4` (29-01); `face2speakers_28s.mp4` + ground-truth JSON with the SHA-pinned public-domain second portrait (29-02)
- [x] `tests/ml/reid_score.nim` + `tests/ml/t_reid_score.nim` — ID-switch scorer (29-02)
- [x] Fixture sanity: YuNet detects both portraits per segment (29-02)
- [x] `tests/ml/t_reid_tracker.nim` — mock-embedding tracker tests (29-03, written before the implementation)
- [x] `tests/ml/t_facecache.nim` — cache v2 tests (29-05, before the format change)
- [x] `faces_harness.nim` `--track` / `--arcface`, trackId and timing fields (29-05)
- [x] `tests/ml/t_reid_fixture.nim` — opt-in real-model proof (29-07)
- [x] `tests/ml/reid_budget.sh` — budget runner (29-08)
- [x] `tests/ml/reid_fault.sh` — forced-fallback runner (29-08)
- [x] `git add -f` for any new file `git check-ignore` reports as ignored

---

## Manual-Only Verifications

| Behavior | Requirement | Why Manual | Test Instructions |
|----------|-------------|------------|-------------------|
| Second portrait licence and source | TRACK-01 (D-10) | licence status is a human judgement | Check the provenance block in 29-02-SUMMARY.md: NASA photo S69-31741 "Neil Armstrong pose.jpg", https://commons.wikimedia.org/wiki/File:Neil_Armstrong_pose.jpg, public domain (US federal government work), SHA-256 2acf38e1ed3f9502daedb95cecdd4f69f1626f62241e4ce42a2ba3979b93dee0 |
| Visual quality of the reframed fixture | TRACK-01, TRACK-05 | crop smoothness is subjective | Optional: watch `<tmp>/fx.mp4` from 29-07 Task 2; the crop should stay on the same person after the swap cut |

All phase behaviours that gate success criteria have automated verification; the rows above are informational.

---

## Measurement Summary (29-08, 2026-12-15, RTX 3090 Ti)

| Item | Result |
|------|--------|
| ID switches face2speakers_28s, IoU-only vs ArcFace | CPU 6 vs 0; CUDA 6 vs 0 (29-07) |
| Re-ID threshold / margin | 0.40 / 0.05, tag `r1:0.40:0.05:10:16` (29-07) |
| Face-stage overhead, bar 30% (median of 3) | face720_10s CPU 13.1%, CUDA -6.9%; face2speakers_28s CPU 28.2%, CUDA 1.2%; `REID_BUDGET: PASS (bar 30%)` |
| Real-motion resources clip (testsrc.mp4, no faces) | no-face cost CPU +5.4%, CUDA -17.9%; embedCalls 0, cutSamples 0 |
| Embedder VRAM on CUDA | 817 MiB (ArcFace run) - 283 MiB (IoU-only) = about 534 MiB; idle noise band 27 MiB |
| Forced fallback on the real GPU | `REID_FAULT: PASS` (open, warmup, run recovered to CPU, 6 re-IDs, 0 switches; cpu fault disabled, 6 switches = IoU-only; unforced CUDA no recovery) |
| Full suite | every Nim binary rc=0 with 0 failed; unit_broll ok=83; test_reframe 11 OK; test_batch 76 OK |

---

## Validation Sign-Off

- [x] All tasks have `<automated>` verify or Wave 0 dependencies
- [x] Sampling continuity: no 3 consecutive tasks without automated verify
- [x] Wave 0 covers all MISSING references
- [x] No watch-mode flags
- [x] Feedback latency: one compile + run per task
- [x] Measurements recorded (ID switches, overhead %, VRAM, forced fallback, threshold)
- [x] `nyquist_compliant: true` set in frontmatter

**Approval:** approved 2026-12-15 (29-08)
