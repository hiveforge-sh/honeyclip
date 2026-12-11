---
phase: 23-ai-voice-over
plan: 05
subsystem: voice-tts-piper
tags: [nim, piper, tts, subprocess]
requires: ["23-01"]
provides:
  - "src/voice/piper.nim: PiperOpts, piperInstallHint, whichPiper, isPiperAvailable, speedToLengthScale, validatePiperOpts, buildPiperCmd, runPiper (plus defaultPiperOpts)"
  - "tests/fixtures/fake_piper.py fake engine"
affects: [23-08]
key-files:
  created: [src/voice/piper.nim, tests/voice/t_piper.nim, tests/fixtures/fake_piper.py]
  modified: [.gitignore]
key-decisions:
  - "Explicit HONEYCLIP_PIPER / [voiceover] piper override is trusted without probing; a missing file yields no engine"
requirements-completed: [VOICE-02, VOICE-03]
duration: 12min
completed: 2026-12-11
---

# Phase 23 Plan 05: Piper wrapper Summary

Piper local TTS wrapper: detection (override, PATH, `python -m piper_tts`), speed/knob mapping and validation, a pure quoted command builder, and `runPiper` that feeds one-line text on stdin with PYTHONUTF8=1; a fake Piper fixture backs the tests.

## Tasks
1. Detection, option mapping, command builder: commit d62fbf7c
2. runPiper over stdin + fake_piper.py: commit eaae7611

## Deviations from Plan
- [Rule 3] Added `!tests/fixtures/fake_piper.py` negation to .gitignore (tests/* is ignored).
- Added a small `defaultPiperOpts()` helper (sentinels -1, silence 0.2) for callers and tests.

## Verification
`tests/voice/t_piper.nim`: all suites pass (command, options, detection, run: 5 run tests incl. accented text, failure, no-audio). `fake_piper.py --help` exits 0. Run with mingw gcc flags on Windows.

## Known Stubs
None.

## Self-Check: PASSED
