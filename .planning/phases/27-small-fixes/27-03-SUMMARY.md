---
phase: 27-small-fixes
plan: 03
subsystem: broll-cli
tags: [broll, ssrf, cli, faces]
requires: [27-01, 27-02]
provides: [parseBrollArgs, brollUsesFaces, --no-faces, --allow-insecure-comfy, exit-2 URL gate]
key-files:
  modified: [src/cmds/broll.nim, tests/unit_broll.nim, tests/test_broll.py, README.md]
requirements-completed: [FIX-01, FIX-02, FIX-03, FIX-04]
completed: 2026-12-15
---

# Phase 27 Plan 03: broll CLI wiring Summary

broll now decouples `-q` from face detection, adds `--no-faces`, and rejects non-https/non-loopback ComfyUI URLs with exit 2 before any HTTP client exists, with a ComfyUI-only opt-in (flag or env) that warns on stderr even under `-q`.

## Commits
- 4698a3bf feat: parseBrollArgs/brollUsesFaces, URL gate, help text
- 549e4cce test: unit tests ("broll cli parsing" suite, 11 tests)
- fb028679 test: E2E BrollComfyUrlPolicyTest + README

## Acceptance
- unit_broll (all suites) passes, run directly with `nim c -r` and honeyclip.nimble flags.
- `python tests/test_broll.py`: 11 tests OK, 1 skipped (live render).
- Manual spot check: LAN http URL prints the rule and exits 2.
- src/http_client.nim, src/broll/provider.nim, src/social/ unchanged.

## Deviations
None. README is cp1252-encoded, so it was edited with that encoding to keep the file's bytes intact.

## Self-Check: PASSED
