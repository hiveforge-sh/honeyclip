---
phase: 25-batch-and-brand-repair
verified: 2026-12-11T23:45:00Z
status: passed
score: 5/5 must-haves verified
overrides_applied: 0
gaps: []
warnings:
  - "Caption marginBottom fixed at 150 px (src/render/captions.nim:117): on frames under ~300 px high, position=bottom captions land high. Pre-existing preset behavior; not batch-specific."
  - "Corrupt input is reported with the editor's message 'Input file doesn't exist' (src/edit.nim:257, IOError remapped). Batch does surface the real subprocess text, so D-16 (no swallowed/blank error) is met; the wording is misleading."
  - "-j above 8 is clamped to ThreadPoolSize (src/batch/runner.nim:167); the 'Processing N files with W worker(s)' line shows the effective count, but there is no explicit clamp notice."
human_verification: []
---

# Phase 25: Batch and Brand Repair Verification Report

**Goal:** Batch templates and brand settings work end to end: every template field produces a run the editor accepts, brand watermark/intro/outro/caption presets are applied to batch output, and batch runs report progress, retry failures and fail loudly.
**Status:** passed. **Re-verification:** No.

## Observable Truths (ROADMAP success criteria)

| # | Truth | Status | Evidence |
|---|-------|--------|----------|
| 1 | Every template field yields a run the editor accepts, with an E2E test per field | VERIFIED | `toArgs` (src/batch/templates.nim:235-255) emits only editor-valid flags (`--edit`, `--margin`, `--when-silent/normal` normalised, `--engage=N`, `-ex`); runner adds `-o --no-open --progress none -q` (runner.nim `editorArgs`). Engage pre-step via `engageArgs` (noFaces/noTranscript). `.premiere` replaced by the shared table (src/exportkinds.nim:5, premiere -> .xml). tests/batch_e2e/test_fields.py covers edit, margin, actions (new + legacy), speed/volume, outputFormat mp4/mov/premiere/resolve, suffix/outputDir, engage int/string/preset/pre-step, noFaces/noTranscript, validation refusals. |
| 2 | `[brand.*]` tables load; batch with watermark, intro/outro and caption preset produces output containing them | VERIFIED | src/batch/brandsteps.nim runs captions -> watermark -> intro/outro per file (runner.nim calls `runBrandSteps` for non-NLE formats). E2E test_brand.py asserts pixel colour at the watermark corner (red, top-left stays blue), intro green and unmarked, duration about 4 s with audio, and all files branded (BRAND-04). `FullFieldBrandTests.test_brand_all_fields_populated` checks 0.8 opacity, and burned captions via frame diff with every captionStyle field set. Missing logo/intro/font refused with exit 2 and template-relative paths named. |
| 3 | Works with spaces in input/output folders and exe path; failed file shows the real error | VERIFIED | src/batch/exec.nim `runCaptured` uses an argv list (no shell string). test_robust.py: `test_spaces_in_folders_and_template`, `test_exe_with_spaces`, `test_failure_reported` (non-empty error text beside `bad.mp4`, exit 1), `test_brand_step_failure_counts` ("watermark:" step prefix). |
| 4 | Per-file progress with percentage and ETA | VERIFIED | src/batch/progress.nim `fileDone` emits result and `[batch] done/total pct% elapsed ETA` lines, lock-protected, newline-only; wired from `workerLoop` (runner.nim). Dead `startBatch`/`batchSummary` no longer exist (grep: no hits in src). `test_progress_piped` asserts 1/2, 2/2, 50%, 100%, ETA, elapsed and no CR. |
| 5 | `--resume` retries failed files; a batch with failures exits non-zero | VERIFIED | checkpoint.nim:101-113 `pendingFiles` skips only completed files with output present, so failed files are retried (log prints "to retry"); src/cmds/batch.nim ends with `if batchReport.failedCount > 0: quit 1`. `test_resume_retries_failed`, `test_resume_nothing_pending`, `test_failure_reported` (rc 1). |

**Score:** 5/5

## Audit gaps

| Gap | Closed | Evidence |
|-----|--------|----------|
| B1 flags the editor rejects | Yes | `toArgs` rewritten; test tests/batch/t_toargs.nim; per-field E2E |
| B2 unquoted command / swallowed error | Yes | argv-list `runCaptured`, `errorTail`; spaces E2E (folders, template, exe) |
| B4 dead progress | Yes | `fileDone` live path; `formatFailureSummary` in batch.nim |
| W1 resume never retries | Yes | `pendingFiles` + `test_resume_retries_failed` |
| W2 all-fail exits 0 | Yes | `quit 1` on any failure |
| W5 `.premiere` extension | Yes | exportkinds table premiere -> .xml, `test_field_outputformat_premiere` |

## Requirements

BATCH-01..04 and BRAND-01..04: SATISFIED by the evidence above (BATCH-05 untouched, still Phase 16). No orphaned requirements.

## Probes / checks

Orchestrator results cited (not rerun in full): tests/batch/t_*.nim all pass, tests/social t_*.nim pass, unit 410, voice 169, audio 108, broll 62, test_batch.py 57 OK, test_social 44 OK (1 skip), test_voice 33, test_audio 21. Source was read directly for each claim above; honeyclip.exe (22:50) post-dates the last src commit. Debt markers (TBD/FIXME/XXX) not present in the reviewed batch/brand files' touched logic.

## Known issues evaluated

1. Caption fixed 150 px bottom margin: WARNING, non-blocking. Real inputs (720p and up) are fine, and the full-field E2E uses 1280x720 for that reason. Suggest scaling the margin by frame height later.
2. Misleading "doesn't exist" for corrupt input: WARNING, non-blocking. D-16 asks that the real subprocess error not be swallowed, and it is shown. The wording comes from the editor (src/edit.nim:257 maps any IOError to "doesn't exist"). Suggest including the IOError text.
3. `-j` over 8 clamped: INFO. Effective worker count is printed. A one-line notice would be nicer.

## Human verification

None required. Everything is covered by automated E2E with pixel and duration assertions.

## Gaps Summary

No blocking gaps. Phase goal achieved.

---
_Verified: 2026-12-11_
_Verifier: Claude (gsd-verifier)_
