---
phase: 23-ai-voice-over
plan: 06
subsystem: voice-catalog
tags: [nim, catalog, download, md5, huggingface]
requires: ["23-01"]
provides:
  - "src/voice/catalog.nim: voices.json parsing, lookup, listing, md5-verified atomic download"
affects: [23-09]
tech-stack:
  added: []
  patterns: [".part + md5 + moveFile atomic download", "injectable DownloadFn seam"]
key-files:
  created: [src/voice/catalog.nim, tests/voice/t_catalog.nim, tests/fixtures/voices_small.json]
  modified: [.gitignore]
key-decisions:
  - "Download destination is dir / extractFilename(path), and the base name must pass isSafeVoiceName"
  - ".onnx.json is downloaded first and .onnx last, so a partial voice never looks installed"
requirements-completed: [VOICE-03]
duration: 10min
completed: 2026-12-11
---

# Phase 23 Plan 06: Voice catalog Summary

Piper voice catalog: parses the rhasspy/piper-voices `voices.json`, resolves names and aliases safely, formats `--list-voices` output, and downloads voices on request with md5 verification and atomic `.part` renames.

## Tasks

Both tasks touch the same files and landed in one commit: `3c5e3af1`.

1. Parsing, lookup, sizes, `voicesBaseUrl` (https or localhost only), list formatting.
2. `fetchCatalog`, `md5File`, `realDownload`, `downloadVoice`.

All 18 tests pass offline (mock HTTP and fake download procs):
`nim c --path:src -r tests/voice/t_catalog.nim`

## Deviations from Plan

- **[Rule 2]** `downloadVoice` also requires each catalog base name to pass `isSafeVoiceName`, and it rejects `?` or `#` in paths, as the plan specified.
- Both tasks went into one commit. They share files, and the plan's tests were written together.
- `.gitignore` gained `!tests/fixtures/voices_small.json`, as the orchestrator instructions said.
- Tests call `catalog.formatSize` qualified, because `strutils.formatSize` makes the unqualified call ambiguous.

## Known Stubs

None.

## Threat Flags

None.

## Self-Check: PASSED
