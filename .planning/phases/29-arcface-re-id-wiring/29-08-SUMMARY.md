---
phase: 29-arcface-re-id-wiring
plan: 08
subsystem: tracking
tags: [arcface, budget, vram, fault-injection, validation, TRACK-03, TRACK-04]
requires: [29-07]
provides:
  - tests/ml/reid_budget.sh (30% budget runner, bar hard-coded)
  - tests/ml/reid_fault.sh (real-GPU forced fallback runner)
  - measured cost, VRAM and fallback numbers; README note; 29-VALIDATION signed off
key-files:
  created:
    - tests/ml/reid_budget.sh
    - tests/ml/reid_fault.sh
  modified:
    - README.md
    - .planning/phases/29-arcface-re-id-wiring/29-VALIDATION.md
key-decisions:
  - "No gating tuning was needed: defaultReidConfig and src/ are unchanged in this plan"
metrics:
  tasks: 3
  commits: 2
---

# Phase 29 Plan 08: Budget, VRAM, fallback and sign-off Summary

The ArcFace face-stage overhead is within the 30% bar on both clips and both backends (worst case 28.2%, CPU, two-speaker clip), the embedder costs about 534 MiB of VRAM, and forced CUDA failures keep re-ID running on CPU on the real GPU.

## Commits

- 55f6780d test(29-08): ArcFace face-stage budget runner (30% bar hard-coded)
- 725d203f test(29-08): real-GPU forced ArcFace fallback runner
- docs commit: README, 29-VALIDATION.md, this SUMMARY

## Task 1: budget (D-05)

Harness rebuilt fresh. Median of 3 runs after one discarded warm-up, cache bypassed; model_open_ms (open, hash, warm-up inference) reported apart.

| Clip | Backend | IoU ms | ArcFace ms | Overhead | model_open ms (iou/arc) | embedCalls | samples | cutSamples | backend | Verdict |
|---|---|---|---|---|---|---|---|---|---|---|
| face720_10s | cpu | 1070 | 1210 | 13.1% | 0 / 648 | 1 | 10 | 0 | cpu | PASS |
| face720_10s | cuda | 1412 | 1315 | -6.9% | 0 / 860 | 1 | 10 | 0 | cuda | PASS |
| face2speakers_28s | cpu | 2071 | 2654 | 28.2% | 0 / 622 | 8 | 28 | 3 | cpu | PASS |
| face2speakers_28s | cuda | 2142 | 2167 | 1.2% | 0 / 851 | 8 | 28 | 3 | cuda | PASS |

`REID_BUDGET: PASS (bar 30%)`. capSkipped 0 and skippedSmall 0 on all rows. The CPU two-speaker row is the tight one (28.2% against 30%); run-to-run it varies by a few points (an earlier single run in 29-05 gave 29%). Negative CUDA overheads are noise (cuda IoU-only run was the slower one).

Real-motion clip: every clip in resources/ is a short lavfi/synthetic clip (testsrc, 2 s; multi-track.mov is black). No resources clip has faces. The moving testsrc.mp4 pattern was used as the no-face cost row:

| Clip | Backend | IoU ms | ArcFace ms | Overhead | embedCalls | cutSamples | Verdict |
|---|---|---|---|---|---|---|---|
| testsrc.mp4 (no faces, 2 s) | cpu | 558 | 588 | 5.4% | 0 | 0 | PASS (informational) |
| testsrc.mp4 (no faces, 2 s) | cuda | 1119 | 919 | -17.9% | 0 | 0 | PASS (informational) |

Found 0 faces on both backends, so this row only measures the no-face cost (embedder open/warm-up excluded).

## Task 2: VRAM and forced fallback (RTX 3090 Ti, whole-GPU memory.used)

| Row | n | min | median | max (MiB) |
|---|---|---|---|---|
| p29-idle (15 s) | 61 samples | 2271 | - | 2298 (band 27) |
| p29-iou-cuda (delta) | 5 | 278 | 283 | 284 |
| p29-arcface-cuda (delta) | 5 | 815 | 817 | 853 |

Embedder VRAM = 817 - 283 = about 534 MiB (noise band 27 MiB).

`bash tests/ml/reid_fault.sh` (fault harness built with `-d:embedFaultInject`, deleted by the EXIT trap):

```
reference: IoU-only switches=6, CPU ArcFace switches=0
case unforced: rc=0 ok switches=0 reids=6 backend=cuda recovered=False disabled=False
case open: rc=0 ok switches=0 reids=6 backend=cpu recovered=True disabled=False
  notices: ArcFace: CUDA session failed (injected fault: open); embedding on CPU
case warmup: rc=0 ok switches=0 reids=6 backend=cpu recovered=True disabled=False
  notices: ArcFace: CUDA session failed (warm-up: injected fault: warmup); embedding on CPU
case run: rc=0 ok switches=0 reids=6 backend=cpu recovered=True disabled=False
  notices: ArcFace: CUDA embedding failed (injected fault: run); retrying on CPU
case cpu: rc=0 ok switches=6 reids=0 backend= recovered=True disabled=True
  notices: ... ArcFace: embedding failed on CPU (injected fault: open); continuing with IoU-only tracking
REID_FAULT: PASS
```

All four forced cases have embedCalls 8 / found 2 (cpu fault: found 8, embedCalls 0). The cpu-fault notice is also asserted on stderr.

## Task 3: README, suites, sign-off

README (cp1252, ASCII addition) now states the measured overhead (13.1% / 28.2% CPU, -6.9% / 1.2% CUDA), the 534 MiB VRAM and the one-time 0.6 s (CPU) / 0.9 s (CUDA) model open.

Full suite (all with model/GPU env exported; HONEYCLIP_TEST_GPU unset so CPU for t_reid_fixture): every binary rc=0, 0 failed:
unit 447, unit_audio 108, unit_voice 169, unit_broll 83 (run_nim_test), social: t_auth 27, t_batchpost 12, t_config_social 13, t_filelock 10, t_http_request 7, t_instagram 12, t_limits 7, t_metadata 22, t_oauth_core 16, t_post_cli 16, t_queuerun 20, t_runner 25, t_schedule 7, t_store 13, t_template_post 5, t_tiktok 18, t_tokens 10, t_transfer 8, t_types 4, t_youtube 10; batch: t_batch_cli 8, t_brand_graphs 8, t_brandsteps 11, t_checkpoint 10, t_editparse 5, t_exec 12, t_exportkinds 6, t_extract 7, t_gpugate 57, t_presets 8, t_progress 7, t_runner 19, t_templates 12, t_toargs 7, t_validate 25; ml: t_backend 16, t_cuda_parity 0 (skips), t_cudamem 6, t_detector 26, t_embedder 22, t_facecache 15, t_fixtures 2, t_framequeue 7, t_libfd 1, t_modelcache 13, t_modelcache_live 0 (skips), t_ort_load 10, t_parity 8, t_peakmem 3, t_reframe_follow 9, t_reid_fixture 2, t_reid_score 9, t_reid_tracker 20, t_yunet_cpu 4, t_yunet_decode 14. Python: test_reframe.py 11 OK, test_batch.py 76 OK.

29-VALIDATION.md: statuses green, Wave 0 ticked, `nyquist_compliant: true`, `wave_0_complete: true`, measurement summary added.

## Deviations from Plan

- Two copies of the full-suite helper ran concurrently for a while (my launch mistake: the first nohup launch kept running after its shell returned). Both were killed, stray nim.exe killed, and the whole sweep re-run once; the reported numbers are from that clean second run.
- No real-motion/face clip exists in resources/; recorded as the plan allows (no-face cost row on testsrc.mp4).
- No src/ changes were needed, so honeyclip.exe (20:40) was not rebuilt.

## Known Stubs

None.

## Self-Check: PASSED

Commits 55f6780d, 725d203f present; both scripts exist; build/faces_harness_fault.exe deleted; no nim.exe, honeyclip.exe or harness running.
