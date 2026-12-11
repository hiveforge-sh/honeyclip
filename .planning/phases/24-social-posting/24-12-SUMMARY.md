---
phase: 24-social-posting
plan: 12
subsystem: social-auth
tags: [nim, oauth, tokens, refresh, login]
requires: [24-01, 24-02, 24-03, 24-06, 24-08, 24-11]
provides: [exchangeCode, refreshAccessToken, revokeToken, ensureAccessToken, LoginOptions, runLogin]
key-files:
  created: [src/social/auth.nim, tests/social/t_auth.nim]
decisions:
  - "Tasks 1-3 share two files, so they landed in one commit"
  - "Instagram refresh re-exchanges only within 7 days of expiry; expired tokens require re-login"
metrics:
  completed: 2026-12-11
---

# Phase 24 Plan 12: Auth lifecycle Summary

Token lifecycle for social posting: PKCE and Meta long-lived code exchange, rotation-safe refresh under a file lock, best-effort revoke, env override and a testable `runLogin` (browser, loopback, paste).

## Tasks
1. Exchange/refresh/revoke: secrets only in POST bodies, errors show HTTP code and OAuth error only, redacted. invalid_grant, Meta code 190 and 401 map to a re-login hint.
2. `ensureAccessToken`: env override (account "env") first, then stored token. A refresh takes `<tokens>.lock.d`, reloads the store, re-checks and saves the rotated record (with .bak) before returning the token.
3. `runLogin`: account name validated first. Browser opens unless `--no-browser` or `HONEYCLIP_NO_BROWSER=1`. A non-loopback redirect URI or bind failure falls back to paste. Bare pasted codes are flagged as unverified. Instagram stores `igUserId`.

Commit: a763d0d0. `t_auth.nim` runs 23 tests (all pass), with no network or browser.

## Deviations from Plan
None. The Task 1-3 commits were combined because they touch the same files.

## Known Stubs
None.

## Self-Check: PASSED
