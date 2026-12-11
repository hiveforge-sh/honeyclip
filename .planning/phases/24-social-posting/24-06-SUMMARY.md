---
phase: 24-social-posting
plan: 06
subsystem: social
tags: [nim, secrets, file-permissions, accounts, tdd]
requires: [24-02, 24-03]
provides:
  - src/social/tokens.nim (TokenStore, loadTokenStore, saveTokenStore, putAccount, getAccount, removeAccount, listAccounts, validAccountName, hardenOwnerOnly, writeSecretFileAtomic)
affects: [login, posting, queue]
key-files:
  created: [src/social/tokens.nim, tests/social/t_tokens.nim]
decisions:
  - "Hardening failure emits one stderr warning without path or content; write still succeeds"
  - "Corrupt or malformed token file raises ValueError with fixed message"
metrics:
  completed: 2026-12-11
---

# Phase 24 Plan 06: Token store Summary

Owner-only atomic token store (icacls/0600 applied to the .tmp before content, .bak kept) with named per-platform accounts, default promotion, and token-free listing.

## Tasks
1. Owner-only atomic secret file writes: f150f6e4
2. Token store with named accounts: a4503a68

## Deviations from Plan
None. Tests use a temp directory, never the real config folder. t_tokens.nim passes on Windows (icacls test ran; POSIX mode test compiled out).

## Self-Check: PASSED
