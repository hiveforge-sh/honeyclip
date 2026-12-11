---
phase: 24-social-posting
plan: 15
subsystem: cli
tags: [nim, cli, subcommand, wiring]
requires: [24-12, 24-13, 24-14]
provides:
  - "honeyclip post subcommand (upload, login, logout, accounts, list, queue run/cancel)"
  - "factsFromMedia FFmpeg probe adapter"
  - "friendlyError OpenSSL message mapping"
key-files:
  created:
    - src/cmds/post.nim
    - src/social/probe.nim
    - tests/social/t_post_cli.nim
  modified:
    - src/main.nim
    - src/cli.nim
decisions:
  - "Verb is the first positional (login/logout/accounts/list/queue); anything else is the clip path"
  - "Upload requires --to; template post.to is not used as a fallback"
  - "Clip path is made absolute before planning so queued posts keep a stable path"
metrics:
  completed: 2026-12-11
  tasks: 3
---

# Phase 24 Plan 15: post CLI Summary

`honeyclip post` is now a registered subcommand with a pure, unit-tested parser for every verb, an FFmpeg probe adapter for the D-17 limit checks, and dispatch into runPost, runLogin, runQueue, listPosts and cancelQueue.

## Commits
- 4c324485: parser, friendlyError, probe adapter, dispatch (Tasks 1 and 2, same file)
- 9e16c84c: registration in main.nim and cli.nim (Task 3)

## Verification
- tests/social/t_post_cli.nim: all pass (parse errors exit 2, tags splitting, verbs, help coverage, friendlyError).
- `nimble make` succeeds. Smoke: `post --help` lists `--to`; `post clip` without `--to` exits 2; `post queue` exits 2; `post resources/testsrc.mp4 --to youtube --dry-run --title Smoke` (temp HONEYCLIP_POST_DIR) exits 0 and prints title Smoke, privacy private, no network; `honeyclip --help` lists post.
- No secret flags (`--token`/`--client-secret` count 0); no certificate-verification-disabling identifiers in src.

## Deviations from Plan
None. One note: the OpenSSL eager-load behaviour was not exercised (no OpenSSL DLL was removed during testing). friendlyError covers the catchable cases (LibraryError, CatchableError). Whether a missing DLL kills the process before `run` with a raw "could not load" message is unverified; plan 19 should check this before documenting README Troubleshooting.

## Known Stubs
None.

## Self-Check: PASSED
Files and both commits exist.
