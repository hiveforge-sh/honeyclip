---
phase: 29-arcface-re-id-wiring
plan: 02
subsystem: test-fixtures
tags: [reid, fixture, scorer, TRACK-01]
requires: [29-01]
provides: [face2speakers_28s fixture, reid_score scorer]
affects: [tests/ml/make_test_media.sh, tests/ml/reid_score.nim, tests/ml/t_reid_score.nim]
key-files:
  created: [tests/ml/reid_score.nim, tests/ml/t_reid_score.nim]
  modified: [tests/ml/make_test_media.sh]
requirements-completed: [TRACK-01]
completed: 2026-12-15
---

# Phase 29 Plan 02: Two-speaker fixture and ID-switch scorer Summary

A deterministic two-person clip (swap at a hard cut, occlusion, reappearance elsewhere, close-up, return to the pair) with by-construction ground truth, plus a pure scorer that counts ID switches and fragmentation, unit-tested without media.

## Commits
- 98b7518e test(29-02): add ID-switch scorer for two-speaker fixture (RED: compile failure on missing module; GREEN: 9 tests)
- ea7ce7ff test(29-02): two-speaker fixture with pinned Armstrong portrait and ground truth

## Results
- `bash tests/run_nim_test.sh tests/ml/t_reid_score.nim`: `RUN_NIM_TEST: rc=0 ok=9 failed=0`; all five exported procs present (grep count 5)
- `bash tests/ml/make_test_media.sh`: portrait SHA-256 verified (matches pin); clip 1280x720, 28.0 s, 2,409,501 bytes; ground-truth JSON has 6 segments, cuts [6.4, 20.4, 24.4], guard 0.6
- YuNet sanity (`faces_harness --gpu cpu --frames-only`, detector `yunet-2026may-s0.6-n0.3`, HONEYCLIP_FACE_MODEL set), samples outside guard windows:

| Segment (s) | Expected faces | Samples | Exactly expected | Counts seen |
|---|---|---|---|---|
| 0-6.4 | 2 | 6 | 6 | {2} |
| 6.4-12 | 2 | 5 | 5 | {2} |
| 12-16 (occlusion) | 1 | 3 | 3 | {1} |
| 16-20.4 | 2 | 4 | 4 | {2} |
| 20.4-24.4 (close-up) | 1 | 4 | 4 | {1} |
| 24.4-28 | 2 | 3 | 3 | {2} |

All 100% (bar was 90% for pair segments). All 43 detected faces in non-guard samples map into a ground-truth rect (0 unassigned), checked via 1.5x detection-to-source scaling.

- CROP_B = `crop=2300:2300:878:0`. Derived by running YuNet on the portrait scaled to 720 high: face centre (706,194) in the 1280x720 frame, portrait offset 352 -> (354,194) -> x5.729 -> (2028,1111) source px, face height 127*5.729 = 728 px (about 32% of the 2300 square). Y=0 because the face is too near the top for a centred square.

## Fixture provenance (for the user to check)

Speaker B portrait (D-10):
- File: "Neil Armstrong pose.jpg", NASA official portrait of Neil A. Armstrong, NASA Photo ID S69-31741 (Apollo 11)
- Download URL: https://upload.wikimedia.org/wikipedia/commons/0/0d/Neil_Armstrong_pose.jpg
- Commons page: https://commons.wikimedia.org/wiki/File:Neil_Armstrong_pose.jpg
- Original NASA source named on that page: https://www.nasa.gov/images/content/464436main_S69-31741_full.jpg
- Licence: Public domain (work of a US federal government agency, NASA; Commons LicenseShortName "Public domain", Copyrighted "False")
- Size 5406252 bytes, 3300x4125 JPEG (downloaded copy confirmed 5406252 bytes)
- SHA-256 2acf38e1ed3f9502daedb95cecdd4f69f1626f62241e4ce42a2ba3979b93dee0 (verified on download; the script deletes and exits 1 on mismatch)

Speaker A is the existing SHA-pinned astronaut.png (Eileen Collins, NASA, public domain, via scikit-image v0.22.0). Media is only in gitignored build/test-media/.

## Deviations from Plan

**1. [Rule 1 - Bug] Failed ffmpeg run left a 0-byte clip that the skip-if-exists check accepted.**
- Found during: Task 2 (first filtergraph had unsplit reused labels)
- Fix: filtergraph uses `split` for reused tiles; the ffmpeg call now removes the output and exits 1 on failure.
- Files: tests/ml/make_test_media.sh (commit ea7ce7ff)

Otherwise none. No Nim compile of the main binary was needed; STATE.md and ROADMAP.md untouched.

## Known Stubs
None.

## Self-Check: PASSED
Files tests/ml/reid_score.nim, tests/ml/t_reid_score.nim, tests/ml/make_test_media.sh, build/test-media/face2speakers_28s.{mp4,json} exist; commits 98b7518e and ea7ce7ff exist.
