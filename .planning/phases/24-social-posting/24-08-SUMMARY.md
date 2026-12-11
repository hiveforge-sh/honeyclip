---
phase: 24-social-posting
plan: 08
subsystem: social
tags: [nim, oauth, pkce, sockets, security]
requires: [24-02]
provides:
  - src/social/oauth.nim (platform auth params, PKCE, state, authorize URL, callback/paste parsing, loopback listener)
key-files:
  created: [src/social/oauth.nim, tests/social/t_oauth_core.nim]
decisions:
  - Endpoint override via HONEYCLIP_<P>_AUTH_URL replaces only scheme+host+port and must pass isAllowedBaseUrl
  - Listener handles one connection at a time; oversized request line (8 KiB) gets 400
requirements: [SOCIAL-01, SOCIAL-02, SOCIAL-03]
metrics:
  completed: 2026-12-11
---

# Phase 24 Plan 08: OAuth core Summary

Network-free OAuth half: S256 PKCE (base64url for Google, hex for TikTok, RFC 7636 vector passes), sysrand state/verifier, authorize URL builder without secrets, std/uri callback and paste parsing with constant-time state check, and a 127.0.0.1-only listener with size/read/overall timeouts.

## Tasks

1. Platform params, PKCE, state, authorize URL, redirect URI.
2. parseCallbackTarget, parsePasted, openLoopback, waitForCode.

Both tasks landed in one commit (2e3622f6) since they share one file and suite. t_oauth_core.nim: 18 tests passing, driven by in-test client sockets (no browser, no network).

## Deviations from Plan

- Tasks committed together; no separate RED commit.
- SHA-256 digest is an array of char in checksums, so conversion to bytes is done manually before base64url.

## Known Stubs

None. TikTok/Instagram token and revoke endpoints remain ASSUMED (RESEARCH A1/A2/A8), marked in code.

## Self-Check: PASSED
