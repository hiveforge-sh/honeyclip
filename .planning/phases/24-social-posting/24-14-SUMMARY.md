---
phase: 24-social-posting
plan: 14
subsystem: social-queue
tags: [nim, scheduling, queue, lock]
requires: [24-03, 24-07, 24-13]
provides: [runQueue, listPosts, cancelQueue]
key-files:
  created: [src/social/queuerun.nim, tests/social/t_queuerun.nim]
decisions:
  - "Tasks 1 and 2 share two files, so they landed in one commit"
  - "A post-log match only counts as already posted when its state is 'posted' (pending entries do not block a retry)"
metrics:
  completed: 2026-12-11
---

# Phase 24 Plan 14: Queue run, list, cancel Summary

Unattended `runQueue` for TikTok/Instagram entries, plus `listPosts` and `cancelQueue`.

## What was built
- `runQueue`: takes the queue lock (6 h stale, no wait; a second run prints "another queue run is in progress" and returns 0), releases it in `finally`. Resets stale uploading entries, then for each due entry: prints a late notice past 60 s (D-08), re-hashes the clip (missing or changed -> failed, never uploaded), dedupes against the post log, saves "uploading" with startedAt, publishes through `publishOne`, and saves the result after each entry. Returns 1 if any entry failed. No prompt is ever requested.
- `listPosts`: Posted and Queue sections with `(none)` for empty ones; hashes truncated to 8 characters, no tokens.
- `cancelQueue`: prints "Cancelled <id>" (0) or "Error! ..." (1).

## Verification
`tests/social/t_queuerun.nim` passes (11 tests) with temp dirs, fake clock and fake publisher. No network.

## Deviations from Plan
None.

## Known Stubs
None.

Commit: afd26e6a

## Self-Check: PASSED
