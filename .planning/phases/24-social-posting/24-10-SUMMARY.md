---
phase: 24-social-posting
plan: 10
subsystem: social
tags: [nim, tiktok, chunked-upload, tdd]
requires: [24-01, 24-02, 24-03]
provides:
  - "src/social/tiktok.nim: tiktokBaseUrl, queryCreatorInfo, choosePrivacyLevel, buildInitBody, uploadTiktok, tiktokErrorMessage"
affects: [social posting orchestration]
key-files:
  created: [src/social/tiktok.nim, tests/social/t_tiktok.nim]
decisions:
  - "All JSON calls use http.request (not post) so the mock queue can sequence status polls; headers identical"
  - "chunk_size in init is the full size for files <= chunkSize, else chunkSize (TikTok folds the remainder into the last chunk)"
metrics:
  completed: 2026-12-11
---

# Phase 24 Plan 10: TikTok Direct Post client Summary

TikTok Direct Post client (creator_info, init, floor-chunked PUTs, status polling) behind HttpClientLike, with 200-body error detection and forced-private handling for unaudited apps.

## What was built
- Error detection on `error.code` in every response, mapped via `tiktokErrorMessage`.
- `choosePrivacyLevel` picks only from creator options; unaudited accounts fall back to SELF_ONLY with `forcedPrivate` and a note (D-12).
- `uploadTiktok`: duration check, init, `upload_url` allow-list (`isAllowedSessionUrl`), chunk PUTs with backoff on retriable codes, `onPostId(publish_id)` after the last chunk and before polling, polling timed from injected sleeps (instant tests).
- 14 tests in `tests/social/t_tiktok.nim`, all passing, no network.

## Deviations
- Tasks 1 and 2 were committed together (single source/test file pair): `01d0d5aa`.
- Used `request("POST", ...)` instead of `post(...)` because MockHttpClient's `post` has no response queue (Rule 3).
- Task 2 acceptance of "link format" stays [ASSUMED]: `https://www.tiktok.com/video/<id>`, to confirm in UAT.

## Known Stubs
None.

## Self-Check: PASSED
