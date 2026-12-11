---
phase: 24-social-posting
plan: 11
subsystem: social
tags: [nim, instagram, graph-api, resumable-upload, tdd]
requires: [24-01, 24-02, 24-03]
provides:
  - "src/social/instagram.nim: instagramBaseUrl, instagramUploadUrl, discoverIgUserId, checkPublishingLimit, createReelContainer, uploadInstagram"
affects: [24-social-posting]
key-files:
  created:
    - src/social/instagram.nim
    - tests/social/t_instagram.nim
decisions:
  - "Container is created only at upload time, after the publishing-limit check, so queued posts never hit the 24 h container expiry"
  - "Container-supplied rupload uri is used only if isAllowedSessionUrl(rupload.facebook.com or test override); otherwise the URL is built from the validated upload base"
  - "Resume after a retriable rupload failure reads bytes_transferred from the container status and resends only the remainder with offset/file_size headers"
metrics:
  completed: 2026-12-11
  tasks: 2
---

# Phase 24 Plan 11: Instagram Reels publisher Summary

Instagram Reels client over the Facebook Login Graph path: limit check, resumable REELS container, rupload with resume, status poll, media_publish, permalink, all behind HttpClientLike and tested with mocks (12 tests pass, no network or real sleeping).

## Behavior
- Graph calls use `Authorization: Bearer`, rupload uses `Authorization: OAuth`; no `access_token=` ever appears in a URL. Errors are redacted; Graph code 190 maps to "run `honeyclip post login instagram`".
- `payload.skipReason` returns an error with zero HTTP requests (D-18). Successful posts carry the note "Instagram posts are always public" (D-19).
- ERROR, EXPIRED and poll-timeout produce distinct messages; permalink failure still returns ok with `pendingLink`.
- `onPostId` fires right after media_publish.

## Deviations from Plan
- Tasks 1 and 2 were committed together in one commit (1fd7bdcc) because both live in the same two files and were written in one pass.

## Known Stubs
None. Endpoints /me/accounts and content_publishing_limit field names remain ASSUMED (RESEARCH A2/A8) pending UAT.

## Self-Check: PASSED
