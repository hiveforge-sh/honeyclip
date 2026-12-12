---
phase: 25-batch-and-brand-repair
plan: 07
subsystem: brand
tags: [ffmpeg, watermark, concat, filter-graph]
requires: []
provides: [buildWatermarkGraph, ClipProps, buildJoinGraph]
affects: [25-11]
key-files:
  modified: [src/brand/watermark.nim, src/brand/concat.nim]
  created: [tests/batch/t_brand_graphs.nim]
decisions:
  - "anullsrc uses cl=<layout>; verified working on ffmpeg 9.0 (A3 retired)"
metrics:
  tasks: 2
  completed: 2026-12-11
---

# Phase 25 Plan 07: Brand filter graphs Summary

Pure FFmpeg graph builders: `buildWatermarkGraph` (scale x main width, even pixels, opacity only when < 1.0) and `ClipProps`/`buildJoinGraph` (normalises intro/outro to the main clip's size, fps, pixel format, sample rate and layout; synthesises silence via anullsrc for inputs without audio).

## Tasks
1. Graph builders + pure tests - 3d07ee49. `positionExpr` factored out so `buildWatermarkFilter` output is unchanged; `buildWatermarkScaleFilter` (scale2ref) deleted; `buildConcatList` now uses `genTempPath`.
2. Real ffmpeg runs - see git log (test(25-07) commit). Mismatched intro (640x360@30, no audio), main (320x240@25, mono 44100), outro (320x240@25, stereo 48000) joined to 320x240, one audio stream, ~4.0 s. Watermark graph (scale 0.2, opacity 0.7) keeps main width. Fixtures live in a temp dir containing a space.

## A3 check
`anullsrc=r=44100:cl=mono:d=1.000` is accepted by the real ffmpeg 9.0 (gyan full build) on PATH. No fallback to `channel_layout=` needed.

## Test results
- tests/batch/t_brand_graphs.nim: 8 tests OK (ffmpeg suite ran, not skipped).
- tests/unit.nim: 410 OK, 0 FAILED (Watermark Filter and Concat List suites green).

## Deviations from Plan
None (only needed `std/math` import for `round`).

## Self-Check: PASSED
