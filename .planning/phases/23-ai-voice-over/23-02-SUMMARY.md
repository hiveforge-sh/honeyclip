---
phase: 23-ai-voice-over
plan: 02
subsystem: voice-script-parsing
tags: [nim, parser, srt, vtt, json, pure]
requires: []
provides:
  - "src/voice/script.nim: ScriptLine, ScriptFormat, Unit, parseSrt/Vtt/TranscriptJson/Txt, detectFormat, isMediaPath, loadScript, splitUnits"
affects: [23-03, 23-08, 23-09]
tech-stack:
  added: []
  patterns: ["block-split cue parser with per-cue skip + warning", "media-path rejection pointing at honeyclip transcript (D-04)"]
key-files:
  created: [src/voice/script.nim, tests/voice/t_script.nim, tests/fixtures/voice_sample.srt, tests/fixtures/voice_sample.vtt, tests/fixtures/voice_sample.json, tests/fixtures/voice_sample.txt]
  modified: [.gitignore]
key-decisions:
  - "Text-mode units are greedily packed sentences up to maxChars; gaps 0 / 400 (new paragraph) / 150 (continuation)"
requirements-completed: [VOICE-01]
duration: 20min
completed: 2026-12-11
---

# Phase 23 Plan 02: Script parsing layer Summary

Pure script layer: `.txt`, `.srt`, `.vtt` and honeyclip transcript JSON load into `seq[ScriptLine]`, media files are rejected with a pointer to `honeyclip transcript`, and `splitUnits` yields single-line synthesis units with timing/gap info. Imports only std and `../log`.

## Tasks
1. Timestamp, markup, SRT and VTT parsers: commit 3d09cf8b (+ b2f4cacc to track the srt fixture)
2. Transcript JSON, txt, detection, media rejection, unit splitting: commit 98cc6988

## Deviations from Plan

**[Rule 3 - Blocking] .gitignore blocked fixtures.** `tests/*` and `*.srt` ignored the new fixtures. Added `!tests/fixtures/voice_sample.*` and `!tests/fixtures/voice_sample.srt`.

**Test adjustment:** the sentence-split test uses maxChars 25 (not 40) because greedy packing merges short sentences up to the cap, as the plan specifies.

## Verification
`tests/voice/t_script.nim` passes all suites (timestamps, markup, srt, vtt, transcript json, txt, detect, split units), built with the mingw64 gcc flags.

## Known Stubs
None.

## Self-Check: PASSED
