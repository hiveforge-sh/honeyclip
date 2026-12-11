---
phase: 24-social-posting
plan: 04
subsystem: social
tags: [nim, toml, templating, metadata]
requires: [24-02 types.nim]
provides: [PostSection/PostOverride in templates.nim, metadata.nim]
affects: [post command, dry-run output, queue runner]
key-files:
  created:
    - src/social/metadata.nim
    - tests/social/t_template_post.nim
    - tests/social/t_metadata.nim
  modified:
    - src/batch/templates.nim
decisions:
  - "toml_serialization rejects nested headers like [post.youtube]; loadTemplate pre-flattens [post.<name>] blocks into inline tables inside [post]"
  - "clipIndex 0 selects no clip: transcript/hook come only from the .srt sidecar, chapter falls back to the first chapter"
  - "YouTube description cap applied in bytes (5000) at a rune boundary; title and tags in characters"
metrics:
  completed: 2026-12-11
  tasks: 3
---

# Phase 24 Plan 04: Post metadata Summary

`[post]` template section with per-platform overrides, plus a pure `metadata.nim` that renders placeholders and builds the exact per-platform payload (caps, tags vs hashtags, D-12/D-18/D-19 privacy rules); hook, chapter and transcript placeholders load from clips.json, chapters JSON or `.srt` / `_chapters.json` sidecars.

## Commits
- 4c4e1737: [post] template section, validation, header flattening
- 2e04db4c: metadata.nim (render, resolve, buildPayload, loadPlaceholderData) + t_metadata

## Deviations from Plan
**[Rule 3 - Blocking] Nested TOML headers unsupported.** `[post.instagram]` failed with "Unexpected field" in toml_serialization 0.2.18. Added `flattenPostSubtables` in templates.nim (quote-aware comment stripping, multi-line arrays supported) and used it in `loadTemplate`. Tests cover comments, multi-line tags and a missing `[post]` header.

Tasks 2 and 3 share one file and were committed together.

## Verification
t_template_post.nim (5 tests) and t_metadata.nim (23 tests) pass.

## Known Stubs
None.

## Self-Check: PASSED
