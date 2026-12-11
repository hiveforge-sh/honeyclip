---
phase: 24-social-posting
plan: 19
subsystem: docs
tags: [docs, readme]
requires: [24-15, 24-17, 24-18]
provides: ["README.md ## Social posting section"]
key-files:
  modified:
    - README.md
decisions:
  - "README documents placeholders as ${VIDEO_TITLE} etc., matching src/social/metadata.nim"
  - "Unconfirmed TikTok video link format and Instagram field names are flagged as unverified in Troubleshooting"
metrics:
  completed: 2026-12-11
  tasks: 2
---
# Phase 24 Plan 19: Social posting README Summary

New `## Social posting` README section (between Voice-over and License) covering app registration for Google/TikTok/Meta, config and env vars, login/accounts, posting, privacy rules, templates, scheduling (schtasks and cron), batch posting, platform limits and troubleshooting, checked against post.nim, social/*.nim and batch.nim.

## What was built
- Requirements (OpenSSL for -d:ssl, DLLs copied by `nimble make`, HONEYCLIP_OPENSSL_DIR), app registration steps, config.toml example and env var table, login/accounts, posting, privacy, templates and placeholders, scheduling, batch, limits table, troubleshooting.
- Both tasks were written in one README edit and committed together (2845cc3b); the section is contiguous.

## Deviations from Plan
**1. [Doc/code mismatch, not changed] Help text placeholder syntax.** `honeyclip post --help` describes `--clips-json` as "for {hook} / {transcript}" and `--video-title` as "for the {video_title} placeholder", but the code (metadata.nim) uses `${HOOK}`, `${VIDEO_TITLE}`. The README uses the code's form. Cosmetic help-text bug; src not touched.

**2. [Minor] OpenSSL error message.** `friendlyError` in post.nim mentions `libssl-1_1-x64.dll` as an alternative, but `nimble make` only copies the OpenSSL 3 DLLs (libssl-3-x64 / libcrypto-3-x64). The README documents the OpenSSL 3 pair only.

**3. [Note] README encoding.** README.md contains non-UTF-8 bytes, so the Edit tool refused it; the section was spliced in with shell tools (pure insertion, 274 lines, no existing line changed).

## Known Stubs
None.

## Self-Check: PASSED
README grep checks pass (Social posting, HONEYCLIP_TIKTOK_CLIENT_KEY, post login, schtasks, queue run, privacy public, In production, OpenSSL, all placeholders). SOCIAL-xx requirements intentionally not marked complete, per orchestrator.
