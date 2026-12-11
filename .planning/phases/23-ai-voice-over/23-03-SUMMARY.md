---
phase: 23-ai-voice-over
plan: 03
subsystem: voice-timeline
tags: [nim, timeline, pcm, ffmpeg, pure]
requires: []
provides:
  - "src/voice/timing.nim: Slot, Placement, maxSpeedup, narrationRate, planPlacement, formatMovedWarning, clippedLines, rawDurationMs, assemblePcm, writeWav16Mono, buildClipToRawCmd, clipToRaw"
affects: [23-09]
tech-stack:
  added: []
  patterns: ["pure integer-ms planner with injected durations", "quoteShell'd single FFmpeg call per clip"]
key-files:
  created: [src/voice/timing.nim, tests/voice/t_timing.nim]
  modified: []
key-decisions:
  - "Both tasks landed in one commit since they share two files"
requirements-completed: [VOICE-01]
duration: 10min
completed: 2026-12-11
---

# Phase 23 Plan 03: Narration timeline Summary

Pure placement planner (tempo >= 1.0, cap 1.25, cascading push-back, sequential slots never stretched), moved-lines warning, PCM assembly at exact 48-bytes-per-ms offsets, atomic 24 kHz mono WAV writer, and a quoteShell'd FFmpeg clip-to-raw command with optional atempo.

## Tasks
1. Planner, warning, clippedLines: commit below
2. PCM assembly, WAV writer, clip command: same commit (shared files)

Commit: 2a544e51 (feat(23-03): placement planner, PCM assembly, WAV writer, clip-to-raw command).

## Deviations from Plan
None. Tasks 1 and 2 were committed together rather than separately.

## Verification
`tests/voice/t_timing.nim` passes all suites (placement, warnings, pcm assembly, wav writer, clip command including a real FFmpeg sine conversion).

## Known Stubs
None.

## Self-Check: PASSED
