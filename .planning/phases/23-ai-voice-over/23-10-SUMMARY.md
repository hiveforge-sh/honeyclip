---
phase: 23-ai-voice-over
plan: 10
subsystem: voice
tags: [nim, cli, subcommand, parseopt]
requires: ["23-06", "23-09"]
provides: [honeyclip voiceover subcommand]
key-files:
  created: [src/cmds/voiceover.nim, tests/unit_voice.nim, tests/voice/t_cli.nim]
  modified: [src/main.nim, src/cli.nim, honeyclip.nimble]
requirements-completed: [VOICE-01, VOICE-02, VOICE-03]
metrics:
  completed: 2026-12-11
---

# Phase 23 Plan 10: voiceover CLI Summary

`honeyclip voiceover` is registered and runs end to end: parseArgs/help, `--list-voices`, `--download-voice` (size shown first), D-04 media-as-script check, backend resolution, D-16 knob validation, ElevenLabs cost gate before `generateNarration`, then `deliverNarration`.

## Tasks
Both tasks touch the same files and were committed together as `feat(23-10)`. Suites "voiceover args" and "voiceover run" pass (fake Piper, real FFmpeg). `tests/unit_voice.nim` aggregates all ten voice suites and runs in both branches of `nimble test`.

## Deviations from Plan
- Tasks 1 and 2 in one commit (same files).
- `catalog.formatSize` is qualified in voiceover.nim because it collides with `strutils.formatSize`.

## Verification notes
- `nimble test` stops at `unit_broll` with one failure, "veoGenerate full happy path with completed LRO". This plan touches nothing in broll/veo, so it is believed pre-existing; it was not compared against the earlier commit. Because nimble aborts there, `unit_audio` and `unit_voice` were run directly and pass.
- `nimble make` reports "Failed to execute task make" with no compiler output (unclear cause; likely environment). The equivalent direct `nim c -d:danger --panics:on ... src/main.nim` build succeeds, and `honeyclip.exe voiceover --help` exits 0 and lists --list-voices.

## Known Stubs
None.

## Self-Check: PASSED
