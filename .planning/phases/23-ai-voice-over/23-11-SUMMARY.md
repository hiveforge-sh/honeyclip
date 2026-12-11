---
phase: 23-ai-voice-over
plan: 11
subsystem: voice
tags: [python, e2e, mock-server, fake-engine]
requires: ["23-10"]
provides: [Phase 23 E2E suite]
key-files:
  created: [tests/test_voice.py]
  modified: [tests/test.py]
requirements-completed: [VOICE-01, VOICE-02, VOICE-03]
metrics:
  completed: 2026-12-11
---

# Phase 23 Plan 11: voiceover E2E Summary

`tests/test_voice.py` (31 stdlib unittest cases, about 26 s) drives the real `honeyclip voiceover` binary with the fake Piper launcher and two localhost mocks (ElevenLabs TTS + voices, Piper catalog). It is registered in `tests/test.py` after the Phase 22 block. All 31 pass.

Coverage: txt and SRT placement (duration window derived from the 6 s cue), overrun warning ("pushed back", "line 2"), mp3 output, duck/replace/track (1/1/2 audio streams), silent-video warning, speed and noise-scale mapping; backend selection errors; CLI surface and D-16 knob errors; ElevenLabs synthesis with key only in the xi-api-key header, cost-gate denial (zero POSTs, no output), upload warning; catalog download, already-installed, md5 rejection, unsafe and unknown names, `--list-voices` markers and `--lang all`.

## Deviations from Plan
- Tasks 1 and 2 committed together (same file): `f26688af`.
- Mock servers send `Connection: close`. Without it honeyclip hung on the second request to a mock (the voices GET then the synthesis POST), because the HTTP/1.0 mock closed while the client expected keep-alive. This is a mock-side fix; no source change.
- `honeyclip.exe` was 0 bytes at start (a build was still linking); waited for it to finish rather than rebuilding.

## Known Stubs
None.

## Self-Check: PASSED
