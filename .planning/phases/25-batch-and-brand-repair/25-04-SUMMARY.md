---
phase: 25-batch-and-brand-repair
plan: 04
subsystem: captions
tags: [captions, presets, d-08]
requires: [25-02]
provides: [CaptionPresetNames, isKnownCaptionPreset, CaptionOverrides outline/shadow/backgroundBox]
key-files:
  modified: [src/render/captions.nim, src/cmds/caption.nim, src/brand/styles.nim]
  created: [tests/batch/t_presets.nim]
requirements: [BRAND-03]
completed: 2026-12-11
---

# Phase 25 Plan 04: Shared caption presets Summary

One caption preset list (traditional, modern, tiktok) now backs `caption --style` and, via `brand/styles.nim`, batch; unknown styles are an error naming the choices.

## Tasks
1. Shared list and strict `--style` - commit 0459ae69. `getPreset` is now case/whitespace-insensitive; help text lists tiktok.
2. styles.nim wiring - committed with this summary's task commit (see git log, "feat(25-04): wire brand/styles"). Re-exports the list; `CaptionOverrides` gained `outline/shadow/backgroundBox` (applied only when true).

## Verification
- tests/batch/t_presets.nim: 8/8 OK.
- tests/unit.nim: exit 0 (Caption Style Presets unchanged).
- Rebuilt honeyclip.exe (115 MB, newer than caption.nim). `caption burn ... --style bogus` exits 1 with "Unknown caption style: bogus. Choices: traditional, modern, tiktok".

## Deviations
- The plan's CLI check used only `-i resources/testsrc.mp4`; caption burn loads the transcript before parsing style, so that errors earlier with "transcript extraction not supported". Verified with a minimal transcript JSON via `-t` instead.
- nimble make exceeded the foreground limit and was moved to background; waited for it to finish (no processes left).

## Self-Check: PASSED
