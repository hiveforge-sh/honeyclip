---
phase: 30
slug: brand-steps-off-external-ffmpeg
status: draft
nyquist_compliant: true
wave_0_complete: false
created: 2026-12-16
---

# Phase 30 - Validation Strategy

> Per-phase validation contract for feedback sampling during execution.
> Source: 30-RESEARCH.md "Validation Architecture" and Q5, decisions D-01..D-06 in 30-CONTEXT.md.

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | Nim `std/unittest` (one binary per `tests/batch/t_*.nim`, `tests/ml/t_*.nim`); Python `unittest` E2E via `tests/test_batch.py` (discovers `tests/batch_e2e/test_*.py`, needs `pip install av`) |
| **Config file** | none (flags in `tests/run_nim_test.sh` and `honeyclip.nimble` `task test`) |
| **Quick run command** | `bash tests/run_nim_test.sh tests/batch/t_brand_filters.nim` (one compile at a time) |
| **Full suite command** | `nimble test` then `python tests/test.py` (or `python tests/test_batch.py -k brand`, `-k noffmpeg`, `-k golden`) |
| **Estimated runtime** | quick ~2-4 min on Windows (compile dominated); full ~40-60 min; an FFmpeg rebuild is 1-2 h and runs in the background |

Windows realities: `run_nim_test.sh` deletes the exe, compiles, waits until no `nim.exe` runs, then prints `RUN_NIM_TEST: rc=N`. Never two compiles at once (including during an FFmpeg build). `nimble make` returns early and prints a spurious "Failed to execute task": wait for nim.exe and check the honeyclip.exe mtime. WSL is off-limits. Test-time fixtures and SSIM use an external full ffmpeg (gyan.dev 9.0 here; apt/brew/choco on CI): a test tool, never a product dependency.

---

## Sampling Rate

- **After every task commit:** the touched `tests/batch/t_*.nim` / `tests/ml/t_*.nim` via `run_nim_test.sh`, or the touched E2E subset via `python tests/test_batch.py -k <name>`
- **After every plan wave:** `nimble test` plus `python tests/test_batch.py -k brand` (and `-k noffmpeg`, `-k golden` once a branch plan has landed)
- **Before `/gsd:verify-work`:** full `nimble test`, `python tests/test.py`, Windows GOLDEN lines recorded, and the smoke.yml matrix on the `phase-30` PR (if the user approved the push) with Phase 30 tests green on Linux x64, Linux arm and macOS
- **Max feedback latency:** one test-file compile + run per task (~2-4 min on Windows); the FFmpeg rebuild (30-01, and 30-12 under license option L2) is the only long wait

---

## Per-Task Verification Map

Branch plans run only for the path chosen at the 30-01 checkpoint: Path B = 30-07, 30-08; Path A = 30-09, 30-10, 30-11. The other branch's plans each write a `status: skipped` SUMMARY and commit it as `docs(30-0X): skipped, Path <X> chosen`; 30-12 and 30-13 check these markers.

| Task | Plan | Wave | Requirement | Test Type | Automated Command | Status |
|------|------|------|-------------|-----------|-------------------|--------|
| 30-01-T1 | 01 | 1 | BRAND-07 | unit (Wave 0, red) | `bash tests/run_nim_test.sh tests/batch/t_brand_filters.nim` (red recorded) | pending |
| 30-01-T2 | 01 | 1 | BRAND-07 | build + unit | filter_list.c / config.h / config_components.h greps; `t_brand_filters.nim` rc=0 | pending |
| 30-01-T3 | 01 | 1 | BRAND-06 | calibration | `python tests/batch_e2e/calibrate_goldens.py --ref-ffmpeg ... --new-ffmpeg ...`; THRESHOLDS bounds check | pending |
| 30-01-T4 | 01 | 1 | D-01 | checkpoint:decision | user answer recorded in 30-01-SUMMARY "Decisions" | pending |
| 30-02-T1 | 02 | 1 | BRAND-08 | unit | `t_brandsteps.nim`, `t_validate.nim` | pending |
| 30-02-T2 | 02 | 1 | BRAND-08 | docs + manual CLI | README ASCII check; `batch --check` .flv refusal recorded | pending |
| 30-03-T1 | 03 | 1 | BRAND-05 (D-03) | unit | `bash tests/run_nim_test.sh tests/ml/t_face_fps_gate.nim` | pending |
| 30-03-T2 | 03 | 1 | BRAND-05 (D-03) | regression | `t_facecache.nim`, `t_reid_tracker.nim`, `t_reframe_follow.nim` (+ opt-in `t_reid_fixture.nim`) | pending |
| 30-04-T1 | 04 | 2 | BRAND-05, BRAND-07 | E2E (red until branch) | `python tests/test_batch.py -k noffmpeg` | pending |
| 30-04-T2 | 04 | 2 | BRAND-06 | E2E golden (red until branch) | `python tests/test_batch.py -k golden` | pending |
| 30-05-T1 | 05 | 3 | BRAND-05, BRAND-06 (D-04) | unit | `bash tests/run_nim_test.sh tests/batch/t_bundledfont.nim` | pending |
| 30-05-T2 | 05 | 3 | BRAND-05, BRAND-06 (D-04) | unit + E2E | `tests/unit.nim` (no-font case expects fontsdir + Liberation Sans); `t_bundledfont.nim`; `python tests/test_batch.py -k Font` | pending |
| 30-06-T1 | 06 | 4 | BRAND-07 | unit | `bash tests/run_nim_test.sh tests/batch/t_validate.nim` | pending |
| 30-06-T2 | 06 | 4 | BRAND-07 | unit + E2E | `t_batch_cli.nim`; `python tests/test_batch.py -k noffmpeg_check`; `-k refuse` | pending |
| 30-07-T1 (B) | 07 | 5 | BRAND-05 (D-02) | unit | `bash tests/run_nim_test.sh tests/batch/t_brandffmpeg.nim` | pending |
| 30-07-T2 (B) | 07 | 5 | BRAND-05 | unit + E2E | `t_brandsteps.nim`; `python tests/test_batch.py -k noffmpeg` | pending |
| 30-08-T1 (B) | 08 | 6 | BRAND-05 (D-02) | build | ffmpeg-hc.exe beside honeyclip.exe lists the 6 brand filters; build.yml parses | pending |
| 30-08-T2 (B) | 08 | 6 | BRAND-05/06/07 | unit + E2E | `t_validate.nim`; `-k noffmpeg`; `-k golden` | pending |
| 30-09-T1 (A) | 09 | 5 | BRAND-05 | unit | `t_brandsteps.nim` (argv unchanged) | pending |
| 30-09-T2 (A) | 09 | 5 | BRAND-05 | unit | `bash tests/run_nim_test.sh tests/batch/t_brand_render.nim` | pending |
| 30-09-T3 (A) | 09 | 5 | BRAND-05 | unit + CLI | `t_brand_render.nim`; `honeyclip --help` hides brand-pass | pending |
| 30-10-T1 (A) | 10 | 6 | BRAND-05, BRAND-07 | unit | `t_brand_render.nim` (watermark PNG/JPEG, logo repeat) | pending |
| 30-10-T2 (A) | 10 | 6 | BRAND-05, BRAND-06 | unit | `t_brand_render.nim` (ordered join, audio encode, webm) | pending |
| 30-11-T1 (A) | 11 | 7 | BRAND-05 | unit | `t_brandsteps.nim` (both modes) | pending |
| 30-11-T2 (A) | 11 | 7 | BRAND-05/06/07 | E2E | `-k noffmpeg`; `-k golden`; `-k brand`; `-k Font` | pending |
| 30-12-T1 | 12 | 8 | BRAND-05 | build | config.h license lines match the chosen option; `t_brand_filters.nim` | pending |
| 30-12-T2 | 12 | 8 | BRAND-05 | docs | THIRD_PARTY_NOTICES.md (FreeType citation, ASCII); build.yml parses | pending |
| 30-12-T1 (gate) | 12 | 8 | D-01 | marker check | all five 30-07..30-11 SUMMARYs exist; only the non-chosen branch is `status: skipped` | pending |
| 30-13-T1 | 13 | 9 | BRAND-06, BRAND-05 | E2E + full suite | `-k golden`, `-k noffmpeg`, `nimble test`, `python tests/test.py` | pending |
| 30-13-T2 | 13 | 9 | BRAND-06 | code + E2E | Path A keep-switch comments; delete-switch deferred to 30-14 (switch stays in src); `-k noffmpeg` | pending |
| 30-13-T3 | 13 | 9 | BRAND-09 | docs | section heading + every Q6 command inside it; HONEYCLIP_BRAND_FFMPEG documented iff in src; ASCII-only | pending |
| 30-14-T1 | 14 | 10 | BRAND-06 | CI config | smoke.yml parses with two "Phase 30 brand" steps (`if: !cancelled()`); 2026-12-15 failure table recorded | pending |
| 30-14-T2 | 14 | 10 | BRAND-06 (D-05) | checkpoint:human-action | user answer "push" / "no push" | pending |
| 30-14-T3 | 14 | 10 | BRAND-06 (D-05) | CI + code | `gh pr list --head phase-30`; per-OS table incl. the brand step; thresholds never loosened (misses = gaps; reference ffmpeg differs: apt 6.1, brew, gyan 9.0 calibration); Path A delete-switch: one commit removing code, golden test and README lines after CI goldens pass or after a declined push | pending |

## Requirement / Success-Criterion Map

| ROADMAP criterion | Req | Behavior | Test Type | Automated Command | Pass bar |
|-------------------|-----|----------|-----------|-------------------|----------|
| SC1 | BRAND-05 | branded batch (watermark, intro/outro, captions) and `caption burn` complete with no ffmpeg reachable | E2E | `python tests/test_batch.py -k noffmpeg` (app copy, tripwire PATH, HONEYCLIP_FFMPEG/HONEYCLIP_BRAND_FFMPEG unset) | rc 0, expected pixels/durations, tripwire marker absent |
| SC1 | BRAND-05 | fps filter added without changing face analysis (D-03) | unit + regression | `tests/ml/t_face_fps_gate.nim`, Phase 28/29 ml tests | exact chain; unchanged numbers |
| SC2 | BRAND-06 | output matches the external-ffmpeg path in duration, frame count, SSIM | E2E | `python tests/test_batch.py -k golden` | THRESHOLDS from 30-01 calibration (start 0.98 watermark/join, 0.97 caption); duration <= 1/fps video, <= 1024/sr audio; frames exact (watermark, caption), +/-1 (join) |
| SC2 | BRAND-06 | same on Linux x64, Linux arm, macOS | CI | smoke.yml "Phase 30 brand" step (runs even if `nimble test` fails) on the `phase-30` PR (consent required) | Phase 30 tests green; GOLDEN lines recorded per OS against unchanged thresholds (the switch, if deleted, is removed only after this run) |
| SC3 | BRAND-07 | every brand filter, PNG decoder and encoder present; every brand graph parses | unit | `tests/batch/t_brand_filters.nim` | all checks |
| SC3 | BRAND-07 | validation reports missing components by field; no ffmpeg needed for `--check` | unit + E2E | `tests/batch/t_validate.nim` (libvpx-vp9 under `when defined(enable_vpx)`); `-k noffmpeg_check` (watermark + intro/outro, no captions; captions variant gated on a whisper model) | exact problems; rc 0 and "Brand:" line without ffmpeg |
| SC3 | BRAND-07 | PNG logo watermark visible without external ffmpeg | E2E | `-k noffmpeg_watermark_png` | red logo region |
| SC4 | BRAND-08 | .flv refused with the supported-container list | unit | `t_brandsteps.nim`, `t_validate.nim` | message from BrandContainers |
| SC5 | BRAND-09 | docs list commands needing external ffmpeg | docs review + grep | 30-13 Task 3 section check | every Q6 command listed; ASCII-only README edits |

---

## Wave 0 Requirements

- [ ] `tests/batch/t_brand_filters.nim`: filter, decoder and encoder probes plus `avfilter_graph_parse2` of every brand graph (red until the 30-01 rebuild)
- [ ] `tests/batch_e2e/golden.py`: `ssim`, `psnr`, `frame_count`, `stream_summary`, `compare`, calibrated `THRESHOLDS`
- [ ] `tests/batch_e2e/calibrate_goldens.py`: cross-build calibration tool
- [ ] `tests/batch_e2e/test_brand_noffmpeg.py` and `test_brand_golden.py` (30-04; red until a branch plan lands)
- [ ] Threshold calibration note in 30-01-SUMMARY

---

## Manual-Only Verifications

| Behavior | Requirement | Why Manual | Test Instructions |
|----------|-------------|------------|-------------------|
| Path / license / switch decision | D-01 | user decision | 30-01 checkpoint:decision |
| Push consent for cross-OS CI | D-05 | pushing needs explicit user approval | 30-14 checkpoint:human-action |
| Docs accuracy | BRAND-09 | prose review | compare README table with 30-RESEARCH.md Q6 |

---

## Validation Sign-Off

- [ ] All tasks have `<automated>` verify or a checkpoint
- [ ] Sampling continuity: no 3 consecutive tasks without automated verify
- [ ] Wave 0 covers all MISSING references
- [ ] No watch-mode flags
- [ ] Feedback latency within one compile + run per task
- [ ] `nyquist_compliant: true` set in frontmatter

**Approval:** pending
