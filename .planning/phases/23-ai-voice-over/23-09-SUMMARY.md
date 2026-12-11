---
phase: 23-ai-voice-over
plan: 09
subsystem: voice
tags: [nim, pipeline, tts, timeline, ffmpeg]
requires: ["23-02", "23-03", "23-04", "23-08"]
provides: [narration pipeline]
affects: [23-10]
key-files:
  created: [src/voice/pipeline.nim, tests/voice/t_pipeline.nim]
decisions:
  - "NarrationResult carries an extra warn field with the D-02 moved-lines text so tests can assert it"
requirements-completed: [VOICE-01, VOICE-02]
metrics:
  completed: 2026-12-11
---

# Phase 23 Plan 09: Narration Pipeline Summary

`generateNarration` turns units into one placed, atempo-adjusted (cap 1.25), loudness-normalized narration WAV on either engine (no cross-backend fallback, stops at the first failed unit). `deliverNarration` writes audio (wav/mp3) or mixes into a video (duck/track/replace) with a clipped-lines warning; `defaultOutputPath` and `clippedWarning` are exported.

## Tasks
Both tasks touch the same two files and were committed together as `feat(23-09)`. Suites "generate narration" (5 tests: anchored, overrun, txt sequential, failure, ElevenLabs raw) and "deliver narration" (5 tests) pass with the fake Piper, mock HTTP and real FFmpeg.

## Deviations from Plan
- Tasks 1 and 2 committed in one commit (same files).
- Added a `warn` field to NarrationResult (additive to the contract).

## Known Stubs
None.

## Self-Check: PASSED
