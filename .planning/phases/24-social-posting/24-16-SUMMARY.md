---
phase: 24-social-posting
plan: 16
subsystem: testing
tags: [python, e2e, mock-server, oauth]
requires: [24-15]
provides:
  - "tests/test_social.py discovery runner (-k substring filter), registered in tests/test.py"
  - "tests/social_e2e/mocks.py: Recorder, MockGoogleOAuth, MockYoutube, SocialTestBase"
  - "18 E2E tests of the real honeyclip.exe against loopback mocks"
key-files:
  created:
    - tests/test_social.py
    - tests/social_e2e/__init__.py
    - tests/social_e2e/mocks.py
    - tests/social_e2e/test_e2e_login.py
    - tests/social_e2e/test_e2e_youtube.py
    - tests/social_e2e/test_e2e_post_flow.py
  modified:
    - tests/test.py
decisions:
  - "Instagram 'names --privacy public' skip is tested with an ffmpeg-generated 4 s clip (skips if no ffmpeg), because the duration limit on resources/testsrc.mp4 (2 s) takes priority over the privacy reason in planPosts"
  - "Oversize/chunk tests pad resources/testsrc.mp4 with trailing zero bytes in the temp dir so the file stays a readable mp4"
metrics:
  completed: 2026-12-11
  tasks: 3
---

# Phase 24 Plan 16: Social posting E2E Summary

The built `honeyclip.exe` is now tested end to end for login, YouTube upload/scheduling and the shared post flow, using only loopback mock servers.

## Commits
- a7ce8eca: harness, mocks, runner and tests/test.py registration
- 9b25e8a6: login and YouTube E2E
- 89b9e453: shared post-flow E2E

## Coverage
- Login: loopback callback, wrong-state callback gets 400 and login continues (T-24-01), code exchange body carries code_verifier and client_id, paste mode with `--account brand`, `accounts`, `logout` revokes, tokens file has no leftover refresh token. 0600 mode test is skipped on Windows.
- YouTube: metadata from flags and from template with CLI precedence, private default, youtu.be link, 503 then status query `bytes */N` resume, 256 KiB-aligned chunks across a 9 MiB file, `--at` without public skipped with zero requests (D-19), `--at --privacy public` sends private plus UTC publishAt, forced-private notice.
- Post flow: dry-run (no requests, no log/queue files), non-TTY refusal, dedupe and `--force`, `post list` shows link, usage errors exit 2, missing clip gives one Error line exit 1, Instagram limit skip with hint.

## Verification
- `python tests/test_social.py`: 18 tests OK (1 skipped, POSIX only).
- `python tests/test_voice.py` (33) and `python tests/test_audio.py` (21): pass.
- No real hosts in test files (grep gate 0); env redirected to temp dirs; HONEYCLIP_NO_BROWSER=1.
- `python tests/test.py` not run (needs PyAV, unavailable).

## Deviations from Plan
None in behavior. The plan's `nimble make` rebuild was unnecessary: no Nim sources changed and a current honeyclip.exe exists.

## Known Stubs
None.

## Self-Check: PASSED
All six created files and the three commits exist.
