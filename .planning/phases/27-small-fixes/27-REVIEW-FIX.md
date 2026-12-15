---
phase: 27-small-fixes
source: 27-REVIEW.md
fixed: [WR-01, WR-02, WR-03]
deferred: [IN-01, IN-02, IN-04, IN-05, IN-06]
status: fixed
date: 2026-12-15
---

# Phase 27 Review Fixes

| ID | Fix |
|----|-----|
| WR-01 | `newRealHttpClient` takes `maxRedirects` (default 5, unchanged for Gemini/Veo/enhance/voiceover). `broll` builds a separate ComfyUI client with `maxRedirects = 0`, used for the `resolveProvider` probe and ComfyUI generation, so a server that passed the URL policy cannot redirect requests elsewhere. E2E `BrollComfyRedirectTest` runs a local server whose `/system_stats` answers 302 and asserts the target is never fetched. |
| WR-02 | `checkComfyUrl` rejects a `?query` or `#fragment` in both strict and opt-in modes (message never echoes the URL). New `normalizeComfyUrl` strips trailing slashes after the check, so `base & "/system_stats"` never becomes `//system_stats`. Unit tests added; the redirect E2E test also passes a trailing-slash URL and asserts no `//system_stats` request. |
| WR-03 | Opt-in E2E tests use `http://comfy.invalid:8188` (RFC 6761, never resolves) instead of `127.0.0.2:1`, which macOS does not route to loopback. |
| IN-03 | README "ComfyUI URL rule" now says exit 2 applies to `--backend auto`/`comfyui`, and documents the query/fragment and no-redirect rules. |

Info items IN-01, IN-02, IN-04, IN-05, IN-06 are left as-is (behaviour choices or test-style notes, no defect).

## Test results (2026-12-15, Windows)
- `tests/unit_broll`: 83 OK, 0 FAILED
- Full unit set (tests/unit, unit_audio, unit_voice, tests/social, tests/batch, tests/ml: 51 binaries): all rc=0, 0 FAILED
- `python tests/test_broll.py`: 12 run, OK, 1 skipped (live render)
