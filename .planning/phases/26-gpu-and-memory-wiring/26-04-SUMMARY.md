---
phase: 26-gpu-and-memory-wiring
plan: 04
subsystem: ml
tags: [models, download, sha256, cache, tdd]
requires: [26-01]
provides: [src/ml/modelcache.nim ensureModel/YuNetSpec/ArcFaceSpec]
affects: [26-08, 26-12]
key-files:
  created: [src/ml/modelcache.nim, tests/ml/t_modelcache.nim, tests/ml/t_modelcache_live.nim]
decisions:
  - "ensureModel returns errors instead of logging/quitting; callers own the fallback message"
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 04: Model Cache Summary

Pinned-URL, size + streaming SHA-256 verified model cache (`ensureModel`) with injectable download, env overrides, and an opt-in live smoke test.

## Commits
- 89d2a2d2 test(26-04): failing tests (RED)
- b3366abc feat(26-04): pinned model cache with SHA-256 verification (GREEN)

## Results
- t_modelcache: 12/12 OK, fully offline.
- t_modelcache_live: prints `SKIP: live model download` without HONEYCLIP_TEST_NETWORK=1.
- Acceptance greps: pins present, `readFile` 0, `garavv` 0, `isAllowedBaseUrl` used.

## Deviations from Plan
None functionally. Implementation notes: checksums 0.2.1 `update` takes `openArray[char]` (1 MiB char buffer used), and hex comes from `$digest` lowercased.

## Notes for next plans
- `ensureModel(ArcFaceSpec, allowDownload=true)` must only be called on explicit user request (D-20).
- Tests must set HONEYCLIP_MODELS_DIR to a temp dir.

## Self-Check: PASSED
