---
phase: 25
slug: batch-and-brand-repair
status: planned
nyquist_compliant: true
wave_0_complete: false
created: 2026-12-12
---

# Phase 25 — Validation Strategy

> Per-phase validation contract for feedback sampling during execution.

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | Nim `std/unittest` (unit, `tests/batch/t_*.nim`) + Python `unittest` (E2E, `tests/batch_e2e/test_*.py` via `tests/test_batch.py`) |
| **Config file** | `honeyclip.nimble` `task test` (loop over `tests/batch`, added by 25-09); `tests/test.py` runs `tests/test_batch.py` after the social block |
| **Quick run command** | `G="$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe"; set -o pipefail; nim c -d:ssl -d:sslVersion=3-x64 -d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper --gcc.exe:"$G" --gcc.linkerexe:"$G" --path:src -r tests/batch/t_<module>.nim 2>&1 \| tail -25` |
| **Full suite command** | `nimble test` then `nimble make` then `python tests/test_batch.py` and `python tests/test_social.py` (`python tests/test.py` cannot run on this machine: no PyAV) |
| **Estimated runtime** | unit file ~20-60 s each (compile dominates); E2E batch suite ~5-10 min (captions use whisper) |

---

## Sampling Rate

- **After every task commit:** run that task's `<automated>` command (one `tests/batch/t_*.nim` file or one `-k` E2E filter)
- **After every plan wave:** run all `tests/batch/t_*.nim` files touched so far plus `tests/unit.nim`; from wave 6, `python tests/test_batch.py`
- **Before `/gsd:verify-work`:** `nimble test`, `nimble make`, `python tests/test_batch.py`, `python tests/test_social.py` all green
- **Max feedback latency:** ~60 s per unit task (Nim compile); E2E tasks use `-k` filters

---

## Per-Task Verification Map

| Task ID | Plan | Wave | Requirement | Threat Ref | Secure Behavior | Test Type | Automated Command | File Exists | Status |
|---------|------|------|-------------|------------|-----------------|-----------|-------------------|-------------|--------|
| 25-01-01 | 01 | 1 | BRAND-03 | T-25-01 | malformed whisper output raises, never crashes | unit | quick cmd on `tests/batch/t_extract.nim` | ❌ W0 (created by task) | ⬜ pending |
| 25-01-02 | 01 | 1 | BRAND-03 | T-25-01 | N/A | e2e (CLI) | `honeyclip.exe transcript <6.6 s looped speech clip> <model> ... -o <dir>`; awk on sp.srt prints FIRST_WORD (real word inside the clip) | ✅ binary | ⬜ pending |
| 25-02-01 | 02 | 1 | BATCH-01 | T-25-03 | errorRaises reset; editor still exits 1 | unit | quick cmd on `tests/batch/t_editparse.nim` | ❌ W0 | ⬜ pending |
| 25-02-02 | 02 | 1 | BATCH-01 | T-25-04 | engage flag cannot replace input path | e2e (CLI) | `honeyclip.exe <in> --engage=50 -o o.mp4 ...` -> ENGAGE_ORDER_OK | ✅ binary | ⬜ pending |
| 25-03-01 | 03 | 1 | BATCH-01 | T-25-05 | only whitelisted extensions | unit | quick cmd on `tests/batch/t_exportkinds.nim` | ❌ W0 | ⬜ pending |
| 25-03-02 | 03 | 1 | BATCH-01 | T-25-05 | N/A | unit (anti-drift) | quick cmd on `tests/batch/t_exportkinds.nim` + grep `nleExt(` in edit.nim | ❌ W0 | ⬜ pending |
| 25-04-01 | 04 | 2 | BRAND-03 | T-25-06 | unknown preset is an error | unit | quick cmd on `tests/batch/t_presets.nim` | ❌ W0 | ⬜ pending |
| 25-04-02 | 04 | 2 | BRAND-03 | T-25-06 | unknown preset rejected by the CLI | unit + CLI | quick cmd on `t_presets.nim` + unit.nim UNIT_OK (rc 0, `[OK]` > 0, no `[FAILED]`) + `nimble make` then `caption burn --style bogus` rc != 0 | ✅ unit.nim | ⬜ pending |
| 25-05-01 | 05 | 1 | BRAND-01..04, BATCH-01 | T-25-07 | strict decode keeps rejecting unknown keys | unit | quick cmd on `tests/batch/t_templates.nim` + `tests/social/t_template_post.nim` | ❌ W0 | ⬜ pending |
| 25-05-02 | 05 | 1 | BRAND-01..04 | T-25-08 | brand paths absolute, template-relative | unit | quick cmd on `tests/batch/t_templates.nim` | ❌ W0 | ⬜ pending |
| 25-06-01 | 06 | 1 | BATCH-02 | T-25-09, T-25-10, T-25-11 | argv list, no shell, no PATH lookup | unit | quick cmd on `tests/batch/t_exec.nim` | ❌ W0 | ⬜ pending |
| 25-06-02 | 06 | 1 | BATCH-03, BATCH-05 | — | no `\r` when not a TTY | unit | quick cmd on `tests/batch/t_progress.nim` | ❌ W0 | ⬜ pending |
| 25-07-01 | 07 | 1 | BRAND-01, BRAND-02 | T-25-12 | only typed values in filter graphs | unit | quick cmd on `tests/batch/t_brand_graphs.nim` | ❌ W0 | ⬜ pending |
| 25-07-02 | 07 | 1 | BRAND-01, BRAND-02 | T-25-12 | N/A | unit + ffmpeg | quick cmd on `t_brand_graphs.nim` + unit.nim UNIT_OK (rc 0, `[OK]` > 0, no `[FAILED]`) | ❌ W0 | ⬜ pending |
| 25-08-01 | 08 | 1 | BATCH-04 | T-25-13 | corrupt checkpoint falls back, no crash | unit | quick cmd on `tests/batch/t_checkpoint.nim` | ❌ W0 | ⬜ pending |
| 25-08-02 | 08 | 1 | BATCH-04 | — | N/A | unit | `tests/unit.nim` UNIT_OK + `[OK] pendingFiles retries...` | ✅ unit.nim | ⬜ pending |
| 25-09-01 | 09 | 1 | BATCH-01, BATCH-02 | T-25-15, T-25-16 | no network, argv-only subprocesses | e2e harness | `python -c "import batch_e2e.harness"` + `python tests/test_batch.py -k nothing` | ❌ W0 | ⬜ pending |
| 25-09-02 | 09 | 1 | BATCH-01, BATCH-02 | T-25-16 | N/A | e2e | `python tests/test_batch.py -k Harness` | ❌ W0 | ⬜ pending |
| 25-10-01 | 10 | 2 | BATCH-01, BRAND-04 | T-25-17 | no brand/analysis flags reach the editor | unit | quick cmd on `tests/batch/t_toargs.nim` + grep (no brand flags) | ❌ W0 | ⬜ pending |
| 25-10-02 | 10 | 2 | BATCH-01 | T-25-17 | N/A | unit | `tests/unit.nim` UNIT_OK, all toArgs `[OK]` | ✅ unit.nim | ⬜ pending |
| 25-11-01 | 11 | 2 | BRAND-01..04 | T-25-20, T-25-21 | backup-then-move; unique temps | unit | quick cmd on `tests/batch/t_brandsteps.nim` | ❌ W0 | ⬜ pending |
| 25-11-02 | 11 | 2 | BRAND-01..04 | T-25-18, T-25-19 | argv-only ffmpeg; failure reported | unit + ffmpeg | quick cmd on `tests/batch/t_brandsteps.nim` | ❌ W0 | ⬜ pending |
| 25-12-01 | 12 | 3 | BATCH-01 | T-25-25 | errorRaises always reset; own outputs/temps never rediscovered (filterBatchInputs) | unit | quick cmd on `tests/batch/t_validate.nim` | ❌ W0 | ⬜ pending |
| 25-12-02 | 12 | 3 | BRAND-01..04 | T-25-22, T-25-23, T-25-24 | whitelists, fileExists, output != input, no separators/'..' in outputSuffix | unit | quick cmd on `tests/batch/t_validate.nim` | ❌ W0 | ⬜ pending |
| 25-13-01 | 13 | 4 | BATCH-02, BRAND-04 | T-25-26, T-25-27 | absolute exe, argv lists | unit + integration | `nimble make` first; BINARY_FRESH mtime check; quick cmd on `tests/batch/t_runner.nim` | ❌ W0 | ⬜ pending |
| 25-13-02 | 13 | 4 | BATCH-03, BATCH-04, BATCH-05 | T-25-28 | single locked writer | unit + integration | quick cmd on `tests/batch/t_runner.nim` | ❌ W0 | ⬜ pending |
| 25-14-01 | 14 | 5 | BATCH-01, BRAND-04 | T-25-31, T-25-33 | usage errors exit 2; nothing runs on invalid template | unit | quick cmd on `tests/batch/t_batch_cli.nim` | ❌ W0 | ⬜ pending |
| 25-14-02 | 14 | 5 | BATCH-02, BATCH-04 | T-25-32 | post log blocks re-posts | e2e smoke | `nimble make`; corrupt+good folder -> mixed_rc=1 naming bad.mp4; all-good -> good_rc=0; bad template `--check` -> badcheck_rc=2 | ✅ binary | ⬜ pending |
| 25-14-03 | 14 | 5 | BATCH-01..03 | — | N/A | e2e smoke | spaced-folder batch -> SMOKE_OK, `--check` rc 0, README grep | ✅ binary | ⬜ pending |
| 25-15-01 | 15 | 6 | BATCH-01 | T-25-35 | source never overwritten | e2e | `python tests/test_batch.py -k EditFieldTests` | ❌ W0 (25-09 harness) | ⬜ pending |
| 25-15-02 | 15 | 6 | BATCH-01, BATCH-02 | — | invalid templates exit 2 with nothing processed | e2e | `python tests/test_batch.py -k test_fields` | ❌ W0 | ⬜ pending |
| 25-16-01 | 16 | 6 | BRAND-01, BRAND-02, BRAND-04 | T-25-37 | missing brand files refuse before ffmpeg | e2e | `python tests/test_batch.py -k BrandTests` | ❌ W0 | ⬜ pending |
| 25-16-02 | 16 | 6 | BRAND-03, BRAND-04 | T-25-38 | N/A | e2e (needs model; frames sampled at first word) | `python tests/test_batch.py -k CaptionBrandTests` | ❌ W0 | ⬜ pending |
| 25-16-03 | 16 | 6 | BRAND-01, BRAND-03 | T-25-37 | template-relative font path | e2e (needs model + system TTF, skipUnless) | `python tests/test_batch.py -k FullFieldBrandTests` | ❌ W0 | ⬜ pending |
| 25-17-01 | 17 | 6 | BATCH-02, BATCH-03 | — | spaced exe/folders via argv | e2e | `python tests/test_batch.py -k RobustTests` | ❌ W0 | ⬜ pending |
| 25-17-02 | 17 | 6 | BATCH-04, BATCH-05 | T-25-29 | in-place resume never reprocesses outputs/temps | e2e | `python tests/test_batch.py -k test_robust` | ❌ W0 | ⬜ pending |
| 25-17-03 | 17 | 6 | BATCH-02, BATCH-04 | T-25-39, T-25-40 | no re-post on resume; loopback mocks only | e2e | `python tests/test_social.py -k test_e2e_batch` | ✅ (extended) | ⬜ pending |

*Status: ⬜ pending · ✅ green · ❌ red · ⚠️ flaky*

---

## Wave 0 Requirements

Each test file is created by the first task that needs it (test-first inside the task), and the shared E2E harness is its own wave-1 plan:

- [ ] `tests/batch_e2e/harness.py`, `tests/batch_e2e/__init__.py`, `tests/test_batch.py` — E2E harness, fixtures (spaced temp dir, colour clips, 6.6 s looped speech clip, first_caption_time, logo, corrupt file, seeded engage JSON, pixel sampling) — plan 25-09
- [ ] `honeyclip.nimble` `task test` loop over `tests/batch/t_*.nim`; `tests/test.py` hook — plan 25-09
- [ ] `src/transcript/extract.nim` NDJSON parser fix (blocks captions and engage-with-transcript) — plan 25-01
- [ ] `src/main.nim` `--engage` input clobber fix + `src/log.nim` raising seam + `src/util/editparse.nim` (blocks validator) — plan 25-02
- [ ] `tests/batch/t_extract.nim`, `t_editparse.nim`, `t_exportkinds.nim`, `t_templates.nim`, `t_exec.nim`, `t_progress.nim`, `t_brand_graphs.nim`, `t_checkpoint.nim` — wave 1 plans 25-01..25-08
- [ ] Rewrite of stale assertions in `tests/unit.nim` (pendingFiles 25-08; toArgs/Brand Config 25-10)

---

## Manual-Only Verifications

All phase behaviors have automated verification. Caption tests (25-16 Task 2) skip automatically when `~/.cache/whisper/ggml-base.en.bin` is absent; on this machine the model exists, so they must run.

---

## Validation Sign-Off

- [x] All tasks have `<automated>` verify or Wave 0 dependencies
- [x] Sampling continuity: no 3 consecutive tasks without automated verify (every task now has a runtime check; unit.nim gates require a positive `[OK]` count)
- [x] Wave 0 covers all MISSING references
- [x] No watch-mode flags
- [ ] Feedback latency < 25s (not achievable: each Nim unit file needs a ~20-60 s compile; E2E tasks use `-k` filters)
- [x] `nyquist_compliant: true` set in frontmatter

**Approval:** pending
