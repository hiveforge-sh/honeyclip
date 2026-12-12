---
phase: 25-batch-and-brand-repair
plan: 01
subsystem: transcript
tags: [transcript, whisper, captions, blocker]
requires: []
provides: [parseWhisperOutput]
affects: [batch captions, engage-with-transcript]
tech-stack: {added: [], patterns: [dual-format parser]}
key-files:
  created: [tests/batch/t_extract.nim]
  modified: [src/transcript/extract.nim, .gitignore]
requirements-completed: []
metrics: {tasks: 2, completed: 2026-12-11}
---

# Phase 25 Plan 01: Whisper NDJSON transcript parser Summary

`parseWhisperOutput*` now parses both legacy whisper.cpp JSON (`transcription` key) and the FFmpeg whisper filter's NDJSON, so `honeyclip transcript` no longer dies with JsonParsingError.

## Tasks
1. Parser + 6 unit tests (all pass) - commit 473de2c4
2. Rebuilt honeyclip.exe (nimble make) and ran `transcript` on the speech clip (testsrc + new-commentary.mp3): wrote sp.json/.srt/.vtt. No source change needed.

## Evidence for plan 25-16
First word: "Hello" starting at 00:00:00,260 (first cue "Hello , this is my new commentary for this", 0.260-2.480 s; next cue "video" 2.480-2.880). Segments are split coarsely (cue-level text), later cues are punctuation.

## Deviations
- [Rule 3] `.gitignore` ignored `tests/*`, so new `tests/batch/*.nim` could not be committed; added `!tests/batch/`, `!tests/batch/*.nim`, `tests/batch/*.exe` (same as voice). Included in commit 473de2c4.
- Legacy path also keeps the `language` field (previously read after the loop).

## Self-Check: PASSED
