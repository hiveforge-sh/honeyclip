---
phase: 24-social-posting
plan: 18
subsystem: social-e2e
tags: [python, e2e, mock-server, tiktok, instagram, scheduling]
requires: [24-16]
provides: ["tests/social_e2e/test_e2e_tiktok.py (MockTiktok)", "tests/social_e2e/test_e2e_instagram.py (MockGraph)", "tests/social_e2e/test_e2e_queue.py"]
key-files:
  created:
    - tests/social_e2e/test_e2e_tiktok.py
    - tests/social_e2e/test_e2e_instagram.py
    - tests/social_e2e/test_e2e_queue.py
decisions:
  - "Instagram tests reuse find_ffmpeg from test_e2e_post_flow and skip with a reason when ffmpeg is absent"
metrics:
  completed: 2026-12-11
  tasks: 2
---
# Phase 24 Plan 18: TikTok, Instagram and queue E2E Summary

Loopback-mock E2E on the real binary: TikTok full flow with forced-private handling, Instagram Reels over Graph and rupload, and the --at queue with run, cancel, tamper and lock cases.

## What was built
- `MockTiktok`: creator_info, init (optional 200-body error), chunk PUT, status sequence. 4 tests: full flow and Content-Range, unaudited public forced to SELF_ONLY, daily-limit error with no PUT, and YouTube plus TikTok where TikTok fails (exit 1, YouTube link kept).
- `MockGraph`: Graph and rupload on one port. 4 tests: private default skips with zero requests, REELS publish with OAuth/offset/file_size headers and no `access_token=` in URLs, quota-reached makes no container, ERROR status fails with status shown.
- Queue: 6 tests (a)-(f) covering queue with no network, nothing due, late post, cancel, changed clip never uploaded (T-24-10), lock blocks a second run (T-24-21). Queued clips are temp copies, so resources/ is untouched.
- Full `python tests/test_social.py`: 36 run, 1 POSIX skip, all pass. `git status resources/` is empty.

## Deviations from Plan
None. No src bugs surfaced; no rebuild was needed.

## Known Stubs
None.

## Self-Check: PASSED
