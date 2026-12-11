---
phase: 23-ai-voice-over
plan: 04
subsystem: voice-mix
tags: [nim, ffmpeg, mux, sidechaincompress, loudness]
requires: []
provides:
  - "src/voice/mix.nim: MixMode, parseMixMode, duckFilterGraph, buildDuckCmd, buildTrackCmd, buildTrimCmd, normalizeNarration, mixNarration"
affects: [23-09]
tech-stack:
  added: []
  patterns: ["pure quoteShell'd command builders pinned by tests", "retry without subtitle/attachment streams"]
key-files:
  created: [src/voice/mix.nim, tests/voice/t_mix.nim]
  modified: []
key-decisions:
  - "Both tasks landed in one commit since they share two files"
requirements-completed: [VOICE-01]
duration: 10min
completed: 2026-12-11
---

# Phase 23 Plan 04: Narration mix Summary

Narration loudness reuses the Phase 22 two-pass step (D-12). Mixing supports duck (sidechaincompress 0.03/4/15/300 + amix normalize=0, video copied), replace (via muxEnhancedAudio) and track (extra "Voice-over" stream, all originals copied). Videos with no audio fall back to replace with a warning; overlong narration is trimmed to the video duration first.

Commit: 5ec9b8bc (feat(23-04)).

## Deviations from Plan
None. Tasks 1 and 2 were committed together (shared files).

## Verification
`tests/voice/t_mix.nim` passes all suites ("mix mode", "mix commands", "mix runner" with real FFmpeg: duck 1 track, replace 1, track 2, no-audio video, trimmed narration, missing video).

## Known Stubs
None.

## Self-Check: PASSED
