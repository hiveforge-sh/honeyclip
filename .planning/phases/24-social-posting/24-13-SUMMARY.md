---
phase: 24-social-posting
plan: 13
subsystem: social-runner
tags: [nim, orchestration, dry-run, confirmation, scheduling]
requires: [24-03, 24-04, 24-05, 24-07, 24-09, 24-10, 24-11, 24-12]
provides: [PostOptions, RunnerDeps, Publisher, PlannedPost, planPosts, formatPlan, confirmPost, publishOne, runPost, defaultDeps, realPublisher]
key-files:
  created: [src/social/runner.nim, tests/social/t_runner.nim]
decisions:
  - "Tasks 1 and 2 share two files, so they landed in one commit"
  - "Limit blockers take precedence over payload skip reasons (D-18/D-19) when both apply"
  - "confirmPost itself prints the non-TTY 'Error! refusing to post without confirmation; pass --yes' line"
metrics:
  completed: 2026-12-11
---

# Phase 24 Plan 13: Posting runner Summary

One orchestrator for `honeyclip post`: plan (limits, metadata, dedupe, schedule split), show (dry-run or confirmation), then execute per platform with isolation, logging and queueing.

## What was built
- `planPosts`: parses `--at`, builds payloads, applies limits (D-17), D-18 and D-19 skip reasons, dedupe (D-14, bypassed by `--force`), and the schedule split (YouTube uploads private with publishAt; TikTok and Instagram queue).
- `formatPlan`: per-platform view with account (`(not logged in)` when missing), title/caption, tags, privacy, schedule (local and UTC), notes and warnings. It makes no token or publish calls.
- `confirmPost`: reuses `readAnswer`. A non-TTY without `--yes` refuses, and EOF counts as no.
- `publishOne`: logs the post ID as "pending" through `onPostId`, then "posted" with link. Errors are redacted and exceptions become failed results.
- `runPost`: exit 2 for a missing clip or bad `--at`, 1 if any platform failed or confirmation was refused, otherwise 0. The summary lists every platform.
- `realPublisher` and `defaultDeps` wire the real uploaders and token lookups. Instagram discovers the IG user id when the record has none.

## Verification
`tests/social/t_runner.nim` passes (planning, confirmation and run suites) with fake deps and temp data dirs. No network and no FFmpeg.

## Deviations from Plan
None. Tasks 1 and 2 were committed together (commit below).

## Known Stubs
None.

Commit: see `git log` for "feat(24-13)".

## Self-Check: PASSED
