---
phase: 23-ai-voice-over
plan: 08
subsystem: voice
tags: [nim, provider, backend-selection, validation]
requires: ["23-05", "23-07"]
provides: [voice provider module]
affects: [23-09]
key-files:
  created: [src/voice/provider.nim, tests/voice/t_provider.nim]
decisions:
  - "No ffmpeg fallback in voice auto selection (D-06); auto uploads only with an unhideable warning"
requirements-completed: [VOICE-02, VOICE-03]
metrics:
  completed: 2026-12-11
---

# Phase 23 Plan 08: Voice Provider Summary

`VoiceProvider` variant with auto/local/elevenlabs selection (explicit never falls back, auto warns on upload via `alwaysWarn`), per-backend knob rejection, option mapping to Piper/ElevenLabs settings, and a single `synthesizeUnit` dispatch (WAV from Piper, raw PCM from ElevenLabs).

## Tasks
Both tasks live in the same two files and were committed together as `feat(23-08)` (see git log). All suites pass: selection (10), knobs, options, dispatch (fake Piper, mock HTTP 200 and 401).

## Deviations from Plan
- Tasks 1 and 2 committed in one commit (same files).

## Known Stubs
None.

## Self-Check: PASSED
