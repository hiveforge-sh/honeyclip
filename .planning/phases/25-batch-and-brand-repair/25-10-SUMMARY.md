---
phase: 25-batch-and-brand-repair
plan: 10
subsystem: batch
tags: [templates, toArgs, legacy-syntax]
requires: [25-03, 25-05, 25-08]
provides: [normaliseAction, legacyNotices, editor-valid toArgs]
key-files:
  modified: [src/batch/templates.nim, tests/unit.nim]
  created: [tests/batch/t_toargs.nim]
decisions:
  - toArgs emits only --edit, --margin, --when-silent, --when-normal, --engage=N and -ex for NLE kinds
metrics:
  completed: 2026-12-11
---

# Phase 25 Plan 10: editor-valid toArgs Summary

toArgs now emits only argv the editor accepts, with cut()/nil() normalised to cut/nil and a notice per field via legacyNotices.

## Tasks

1. Task 1 (3f7720cd): normaliseAction, legacyNotices, trimmed toArgs and validateTemplate, plus tests/batch/t_toargs.nim (7 tests pass).
2. Task 2: rewrote the Batch Template and Brand Config toArgs tests in tests/unit.nim to assert the new contract. 410 OK, 0 FAILED.

## Verification

- t_toargs: all pass. tests/unit.nim: 0 failures.
- t_template_post and t_templates compiled and ran with no FAILED or error lines.
- No `--watermark/--intro/--outro/--caption-/--no-faces/--no-transcript` strings remain in templates.nim.

## Deviations from Plan

None. The existing watermark-without-image warning and [post] checks were kept.

## Self-Check: PASSED
