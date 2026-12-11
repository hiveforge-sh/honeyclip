---
phase: 24-social-posting
plan: 07
subsystem: social
tags: [nim, json, queue, dedupe, sha256]
requires: [24-02, 24-03]
provides:
  - src/social/store.nim (post log + scheduled-post queue)
key-files:
  created: [src/social/store.nim, tests/social/t_store.nim]
decisions:
  - Local private atomicWrite (tmp + moveFile) in store.nim; no dependency on tokens.nim
  - Unparseable startedAt on an uploading entry is treated as stale
requirements: [SOCIAL-04]
metrics:
  completed: 2026-12-11
---

# Phase 24 Plan 07: Post log and queue Summary

Durable post log (dedupe by SHA-256 + platform + account, pending->posted upsert) and a scheduled-post queue with cancel, due-time and crash-recovery rules.

## Tasks

1. File hash and post log: `sha256File` streams in 1 MiB chunks; `loadPostLog`, `findPosted`, `recordPosted` (upsert by hash+platform+account+postId); corrupt file raises ValueError naming only `post-log.json`.
2. Queue: `QueueEntry`, `newQueueId` (sysrand, 8 hex), `loadQueue`, `saveQueue`, `enqueuePost` (absolute paths only), `cancelQueued` (exact id or unique prefix >= 4, queued only), `dueEntries`, `resetStaleUploading` (to failed with "check the platform" message), `queueLockPath`.

Both tasks landed in one commit because they share one file and one test suite; t_store.nim has 10 passing tests.

## Deviations from Plan

None in behavior. Tasks 1 and 2 were committed together rather than separately, and the TDD RED commit was not made separately.

## Self-Check: PASSED
