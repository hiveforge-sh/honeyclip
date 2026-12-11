---
phase: 24-social-posting
plan: 01
subsystem: http
tags: [nim, build, ssl, http, seam]
requires: []
provides:
  - "-d:ssl in every nim build (shared flags)"
  - "tests/social/t_*.nim auto-run by nimble test"
  - "HttpClientLike.request (headers in/out, no redirects) with Real and Mock implementations"
affects: [24-02, all later phase 24 plans]
tech-stack:
  added: []
  patterns: ["per-call HttpClient with maxRedirects = 0", "MockHttpClient registerEx/enqueue FIFO"]
key-files:
  created:
    - tests/fixtures/http_status_server.py
    - tests/fixtures/tls/test-only-selfsigned.crt
    - tests/fixtures/tls/test-only-selfsigned.key
    - tests/social/t_http_request.nim
  modified:
    - honeyclip.nimble
    - .gitignore
    - src/http_client.nim
key-decisions:
  - "Response header keys come back lower-cased (std/httpclient HttpHeaders normalises case); callers must compare case-insensitively"
requirements-completed: []
duration: ~25min
completed: 2026-12-11
---

# Phase 24 Plan 01: SSL build + request seam Summary

SSL is on for all builds, `nimble test` picks up `tests/social/t_*.nim`, and `HttpClientLike` gained a redirect-free `request` method returning response headers (Real and Mock).

## Tasks

1. Task 1 (5ab2fa5e): `flags &= "-d:ssl "` once in honeyclip.nimble (covers make, windows, test, bench, coverage); `tests/social` loop in both branches of `task test`; .gitignore negations. `nimble make` succeeds, `honeyclip.exe --version` prints 29.5.0, binary references libssl.
2. Task 2 (eadaf65c): `HttpResponseEx`, base/Real/Mock `request`, `registerEx`, `enqueue`, `requests`; Python loopback fixture (308 without Location, 302, echo, optional self-signed TLS listener); test-only cert; `tests/social/t_http_request.nim`.

## Verification

- t_http_request passes: mock behaviours, 308 returned without error, 302 not followed (target count 0), header echo with `Connection: close`, `Content-Length: 0` on empty PUT, unsupported method ValueError, https to the self-signed listener fails with a certificate error (OpenSSL loads, verification on), both fixture ports refuse connections after teardown.
- tests/unit_broll and tests/unit_voice pass unchanged. No `CVerifyNone` / `nimDisableCertificateValidation` anywhere.

## Deviations from Plan

None in behaviour. Note: response header keys are lower-cased by the stdlib, not original casing as the plan suggested.

## Known Stubs

None.

## Self-Check: PASSED
