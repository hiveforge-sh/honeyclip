---
phase: 26-gpu-and-memory-wiring
plan: 01
subsystem: test-infra
tags: [wave-0, fixtures, test-infra]
requires: []
provides: [tests/ml loop, YuNet offline fixture, face test clips]
affects: [26-02+]
key-files:
  created:
    - tests/fixtures/yunet/face_detection_yunet_2026may.onnx
    - tests/fixtures/yunet/face_320x320.bgr
    - tests/fixtures/yunet/README.md
    - tests/ml/t_fixtures.nim
    - tests/ml/make_test_media.sh
  modified:
    - .gitignore
    - honeyclip.nimble
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 01: Wave 0 test infra Summary

Git whitelist for `tests/ml` and the YuNet fixtures, a `tests/ml` loop in `nimble test` (both branches), pinned and SHA-verified YuNet model plus 320x320 BGR face frame, and a script generating 720p/4K face clips into gitignored `build/test-media/`.

## Commits
- 249e6edd: whitelist, nimble loop, fixtures, t_fixtures.nim (Task 1)
- 7e0d3f1f: make_test_media.sh (Task 2)

## Verification
- t_fixtures.nim: 2/2 OK. Fixture sha256 matches pins; .bgr 307200 bytes (sha256 90ea10f7...c6e7, recorded in README).
- Clips: face720_10s 1280x720 10 s, face4k_20s and face4k_60s 3840x2160 20 s/60 s, all h264 + aac. Re-run skips existing; `git status --porcelain build/` empty.

## Deviations from Plan
None. Note: honeyclip.nimble is CRLF, so the edit preserved CRLF (diff is 8 added lines).

## Notes for next plans
- New tests go in `tests/ml/t_*.nim`; `tests/ml/*.exe` is ignored. Run from repo root so fixture paths resolve.
- Source image is 512x512, scaled with lanczos in clips; generation takes about 50 s total.

## Self-Check: PASSED
