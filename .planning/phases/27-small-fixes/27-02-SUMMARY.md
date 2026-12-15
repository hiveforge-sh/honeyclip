---
phase: 27-small-fixes
plan: 02
subsystem: broll
tags: [security, ssrf, comfyui, url-policy]
requires: [27-01]
provides:
  - "src/broll/comfyurl.nim: checkComfyUrl, comfyInsecureOptIn, AllowInsecureComfyFlag, AllowInsecureComfyEnv"
affects: [tests/unit_broll.nim]
key-files:
  created: [src/broll/comfyurl.nim]
  modified: [tests/unit_broll.nim]
requirements-completed: [FIX-03, FIX-04]
completed: 2026-12-15
---

# Phase 27 Plan 02: ComfyUI URL policy Summary

Pure, tested ComfyUI URL policy: strict by default via the shared `isAllowedBaseUrl`, with a ComfyUI-only opt-in (`--allow-insecure-comfy` / `HONEYCLIP_ALLOW_INSECURE_COMFY=1`) for plain-http LAN, WSL and Docker hosts. `src/http_client.nim` is untouched.

## Commits
- b8f12d43: test(27-02): failing comfyui url policy suite (RED, compile failed on missing module)
- e093a823: feat(27-02): implement src/broll/comfyurl.nim (GREEN)

## Verification
- `tests/unit_broll.exe` (built directly with `nim c` using the nimble flags): exit 0, 70 `[OK]`, 0 `[FAILED]`; all 8 "comfyui url policy" tests pass.
- `git diff --quiet -- src/http_client.nim` exits 0.
- Messages are built from constants and never echo the URL (test asserts "pw" absent).

## Deviations from Plan
None to code. Built with `nim c -r` directly instead of `nimble test` (Windows early-return quirk); waited for background nim to finish before running the binary.

## Self-Check: PASSED
