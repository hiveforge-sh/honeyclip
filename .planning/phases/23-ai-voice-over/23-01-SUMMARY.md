---
phase: 23-ai-voice-over
plan: 01
subsystem: http-config-seams
tags: [nim, http, config, toml, seams]
requires: []
provides:
  - "HttpClientLike get/post with extraHeaders (real, mock, base)"
  - "[voiceover] config section and resolvers"
  - "src/voice/paths.nim voice-name validation and installed-voice lookup"
  - "exported readAnswer and pythonExe"
affects: [23-02, 23-03, 23-04]
tech-stack:
  added: []
  patterns: ["header reset in finally (T-22-02)", "voice name allowlist (T-23-05)"]
key-files:
  created: [src/voice/paths.nim, tests/voice/t_seams.nim]
  modified: [src/http_client.nim, src/config.nim, src/audio/elevenlabs.nim, src/audio/deepfilter.nim, .gitignore]
key-decisions:
  - "Default Piper voice is en_US-lessac-medium"
requirements-completed: [VOICE-02, VOICE-03]
duration: 15min
completed: 2026-12-11
---

# Phase 23 Plan 01: Seams, config and voice paths Summary

get/post now accept optional headers on all HTTP clients (headers reset in `finally`), config gains an optional `[voiceover]` section with resolvers, and `src/voice/paths.nim` validates voice names and finds installed voices.

## Tasks
1. Header support, readAnswer/pythonExe exported: commit 53e65863
2. [voiceover] config and voice paths: commit ae8c3c56

## Deviations from Plan

**[Rule 3 - Blocking] .gitignore ignored tests/voice/** (`tests/*` rule). Added negations for `tests/voice/*.nim` and ignored `tests/voice/*.exe`. Committed with task 1.

Also: on Windows the tests only compile with `--gcc.exe/--gcc.linkerexe` pointing at choosenim's mingw64 gcc (plain gcc lacks cc1). Plan verify commands were run with those flags.

## Verification
- `tests/voice/t_seams.nim`: all 3 suites pass (13 tests); `tests/unit_audio.nim`: no failures. A config file with only `[api]` loads fine.
- `nimble make` not run (source-compatible signature change; unit_audio compiles http_client and config).

## Known Stubs
None.

## Self-Check: PASSED
