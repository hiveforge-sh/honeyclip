---
phase: 27-small-fixes
verified: 2026-12-15T13:30:00Z
status: passed
score: 5/5 must-haves verified
overrides_applied: 0
---

# Phase 27: Small Fixes Verification Report

**Phase Goal:** Five known small defects are gone: broll face detection is controllable and survives `-q`, ComfyUI URLs are validated up front with a safe LAN opt-in, and the orphaned buffer pool is deleted.
**Status:** passed (initial verification; code inspection plus the orchestrator's test runs at HEAD e93b3d71)

## Observable Truths

| # | Truth | Status | Evidence |
|---|-------|--------|----------|
| 1 | `broll -q` still runs face detection and honors `--gpu` | VERIFIED | `src/cmds/broll.nim:156-158` `brollUsesFaces(a) = not a.noFaces`, with no reference to `quiet`. It is passed to `analyzeEngagement(..., brollUsesFaces(a), gpu = a.gpu)` at line 275. `-q` only sets `quiet`, which affects the bar type and echo output (lines 208, 242, 292+). Help text says "face detection still runs". |
| 2 | `broll --no-faces` skips face detection | VERIFIED | `--no-faces` sets `a.noFaces` (lines 98-99), so `brollUsesFaces` returns false. Help line 43. |
| 3 | A non-https, non-loopback ComfyUI URL gives an error naming the rule and exits 2 before any network probe | VERIFIED | `broll.nim:185-200` runs `checkComfyUrl` and then `usageExit`, which calls `quit(2)`. The gate comes before `newRealHttpClient` (line ~218) and `resolveProvider`. The message names the rule ("must use https, or plain http only to localhost, 127.0.0.1 or [::1]") and the opt-in. It never echoes the URL. The gate applies only when the backend is auto, empty or comfyui, so Veo-only runs are unaffected. |
| 4 | The opt-in accepts a plain-http LAN/WSL/Docker URL, and social/OAuth checks are unchanged | VERIFIED | `src/broll/comfyurl.nim` defines `--allow-insecure-comfy` and `HONEYCLIP_ALLOW_INSECURE_COMFY=1`. With the opt-in it accepts http with a host and no userinfo. `git diff` of `src/http_client.nim` shows `isAllowedBaseUrl` is untouched. Only `newRealHttpClient` gained a `maxRedirects` parameter, default 5, so existing callers behave the same. The opt-in identifiers appear only in `src/broll/comfyurl.nim` and `src/cmds/broll.nim`. `elevenlabs.nim` still calls the strict `isAllowedBaseUrl`. A plain-http warning goes to stderr directly, so `-q` cannot silence it. |
| 5 | `nimble test` builds and passes without `buffer_pool.nim` | VERIFIED | `src/ml/buffer_pool.nim` is deleted and `git ls-files` lists no buffer_pool entries. No source, test or nimble file references it. The diff removes 86 lines from `tests/unit.nim`. The only remaining hits are stale untracked `.exe` and `unit_linkerArgs.txt` build artifacts. Orchestrator run: tests/unit 435 OK, unit_audio 108, unit_voice 169, social 19 binaries, batch 14, ml 14, all rc=0 with 0 failures. |

**Score:** 5/5

## Requirements Coverage

| Requirement | Plan | Status | Evidence |
|-------------|------|--------|----------|
| FIX-01 | 27-03 | SATISFIED | Truth 1. `unit_broll` 83 OK. |
| FIX-02 | 27-03 | SATISFIED | Truth 2. |
| FIX-03 | 27-02, 27-03 | SATISFIED | Truth 3. `tests/test_broll.py` 12 run, OK, 1 skipped (live render). |
| FIX-04 | 27-02, 27-03 | SATISFIED | Truth 4. |
| FIX-05 | 27-01 | SATISFIED | Truth 5. |

All five IDs in REQUIREMENTS.md (lines 12-16) are claimed by a plan, and there are no orphans. The traceability table still shows "Pending". That is bookkeeping for the orchestrator to update.

## Anti-Patterns

No TBD, FIXME or XXX markers were found in the changed source files. Review warnings WR-01 to WR-03 were addressed in e93b3d71: redirects are disabled on the ComfyUI client, and query/fragment URLs are rejected.

## Human Verification

None required. Live GPU face detection during a real render has code-level coverage: the flag is wired and tested (`brollUsesFaces` unit tests), and the engagement path already has GPU tests in tests/ml.

## Gaps Summary

None. The phase goal is achieved.

_Verified: 2026-12-15_
_Verifier: Claude (gsd-verifier)_
