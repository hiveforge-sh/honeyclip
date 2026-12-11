---
phase: 23
fixed_at: 2026-12-11T00:00:00Z
review_path: .planning/phases/23-ai-voice-over/23-REVIEW.md
iteration: 1
findings_in_scope: 7
fixed: 7
skipped: 0
status: all_fixed
---

# Phase 23: Code Review Fix Report

**Fixed at:** 2026-12-11
**Source review:** .planning/phases/23-ai-voice-over/23-REVIEW.md
**Iteration:** 1

**Summary:**
- Findings in scope: 7
- Fixed: 7
- Skipped: 0

## Fixed Issues

### WR-01: One HttpClient reused across requests
**Files modified:** `src/http_client.nim`, `src/cmds/voiceover.nim`, `tests/test_voice.py`
**Commit:** 6398dfd2
**Applied fix:** RealHttpClient sends `Connection: close` on every get/post/postMultipart and closes the socket after each call; added `close()` and the voiceover command closes the client on exit. HttpClientLike and the mock are unchanged. Regression: test_voice.py asserts every request to the mock carries `Connection: close`.

### WR-02: Unvalidated override URL, bypassable localhost allowlist
**Files modified:** `src/http_client.nim`, `src/voice/catalog.nim`, `src/audio/elevenlabs.nim`, `tests/voice/t_catalog.nim`, `tests/voice/t_tts.nim`
**Commit:** cf316556
**Applied fix:** New `isAllowedBaseUrl` parses with std/uri and accepts https, or http only for the exact hosts localhost, 127.0.0.1 or ::1 (no userinfo). Used by `voicesBaseUrl` and `elevenlabsBaseUrl` (the latter now raises ValueError on a bad override). Tests cover `localhost.evil.com`, `127.0.0.1.evil.com`, `localhost@evil.com`, non-http schemes.

### WR-03: Case-sensitive output==input guard
**Files modified:** `src/cmds/voiceover.nim`, `tests/voice/t_cli.nim`
**Commit:** 3c275608
**Applied fix:** New `isSamePath` uses `cmpPaths` (case-insensitive on Windows) plus `sameFile` for existing files. Tests added. Left as "fixed" (logic): the optional temp-name-and-rename suggestion was not applied.

### WR-04: NaN passes numeric range checks
**Files modified:** `src/cmds/voiceover.nim`, `tests/voice/t_cli.nim`
**Commit:** cf720d34
**Applied fix:** `parseFloatFlag` rejects NaN and +/-Inf (usage error, exit 2).

### WR-05: Value flag with no value silently dropped
**Files modified:** `src/cmds/voiceover.nim`, `tests/voice/t_cli.nim`
**Commit:** 22712ad2
**Applied fix:** A value flag as the last argument prints "missing value for X" and returns 2.

### WR-06: Download integrity and path checks
**Files modified:** `src/voice/catalog.nim`, `tests/voice/t_catalog.nim`
**Commit:** 5c6963e9
**Applied fix:** Every `/`-separated segment of a catalog path must pass `isSafeVoiceName`; a missing md5 digest is refused; `realDownload` records its error in `lastDownloadError`, which is appended to the "download failed" message (the `DownloadFn` signature is unchanged to keep existing callers and tests). The old test that accepted a `../../` prefix now asserts rejection.

### WR-07: Pipeline not wrapped in an exception handler
**Files modified:** `src/cmds/voiceover.nim`, `tests/test_voice.py`
**Commit:** d2f5fab1
**Applied fix:** `generateNarration` and `deliverNarration` are wrapped in `try ... except CatchableError`, printing `Error! voiceover failed: ...` and returning 1. Regression: an output path in a nonexistent directory gives a clean error.

## Verification

- `python tests/test_voice.py`: 33 tests OK. `python tests/test_audio.py`: 21 tests OK. `nimble make`: OK.
- tests/voice/t_catalog, t_tts, t_cli compile and pass; `unit_audio` and `unit_voice` pass.
- `nimble test` exits non-zero because of a PRE-EXISTING failure unrelated to this phase: `tests/unit_broll.nim` "veoGenerate full happy path with completed LRO" (src/broll/veo.nim, mock-based). Confirmed by checking out the pre-fix tree (631502f2) and running the same test: it fails identically. Because nimble stops at that failure, `unit_audio` and `unit_voice` were run manually and pass.

---

_Fixed: 2026-12-11_
_Fixer: Claude (gsd-code-fixer)_
_Iteration: 1_
