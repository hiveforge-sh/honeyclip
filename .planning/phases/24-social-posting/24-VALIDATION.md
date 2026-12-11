---
phase: 24
slug: social-posting
status: draft
nyquist_compliant: false
wave_0_complete: false
created: 2026-12-11
---

# Phase 24 — Validation Strategy

> Per-phase validation contract for feedback sampling during execution.

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | Nim stdlib `unittest` (unit suites under `tests/social/t_*.nim`, aggregated by `tests/unit_social.nim`) + Python `unittest` E2E (`tests/test_social.py`, mock HTTP servers sending `Connection: close`) |
| **Config file** | `honeyclip.nimble` `test` task; `tests/test.py` registers E2E suites |
| **Quick run command** | `nim c -d:ssl --gcc.exe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --gcc.linkerexe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --path:src -r tests/social/<file>.nim` |
| **Full suite command** | `nimble test` then `nimble make` then `python tests/test_social.py` (plus `python tests/test_voice.py` / `tests/test_audio.py` regression; `tests/test.py` needs PyAV) |
| **Estimated runtime** | ~60 seconds unit per file set, ~60 seconds E2E |

---

## Sampling Rate

- **After every task commit:** Run the relevant `tests/social/t_*.nim` file
- **After every plan wave:** Run `nimble test` (includes voice/broll/audio regression)
- **Before `/gsd:verify-work`:** Full suite must be green
- **Max feedback latency:** 120 seconds

---

## Per-Task Verification Map

*Filled after planning from the PLAN.md task list.*

| Task ID | Plan | Wave | Requirement | Threat Ref | Secure Behavior | Test Type | Automated Command | File Exists | Status |
|---------|------|------|-------------|------------|-----------------|-----------|-------------------|-------------|--------|

*Status: ⬜ pending · ✅ green · ❌ red · ⚠️ flaky*

---

## Wave 0 Requirements

- [ ] `-d:ssl` on every nimble compile line (make, windows, test, coverage) + HTTPS smoke check
- [ ] `HttpClientLike.request` (headers in/out, no redirect following) + Real/Mock implementations; QueueMock/PagedMock/LoopMock still compile
- [ ] `tests/social/` unit files + `tests/unit_social.nim`, registered in `nimble test`
- [ ] `tests/test_social.py` mock servers + fixtures, registered in `tests/test.py`
- [ ] Env-overridable base URLs (`HONEYCLIP_*_URL`, validated by `isAllowedBaseUrl`) and `--no-browser` / `HONEYCLIP_NO_BROWSER`

---

## Manual-Only Verifications

| Behavior | Requirement | Why Manual | Test Instructions |
|----------|-------------|------------|-------------------|
| Real YouTube login, private upload, `publishAt` flips public | SOCIAL-01, SOCIAL-04 | Needs user's Google Cloud app + channel | Register app, set consent screen "In production", `honeyclip post login youtube`, post a clip with `--at` 10 min ahead |
| Real TikTok Direct Post (SELF_ONLY when unaudited) | SOCIAL-02 | Needs user's TikTok developer app | Register redirect URI, login, post, confirm private draft on the account |
| Real Instagram Reel via resumable upload | SOCIAL-03 | Needs Business/Creator account + Page + Meta app | Login, post with `--privacy public`, confirm Reel |
| Task Scheduler runs `honeyclip post queue run`; token file ACL | SOCIAL-04, D-03 | OS integration | Queue a TikTok post, let the scheduled task fire; check `icacls` on tokens file |

---

## Validation Sign-Off

- [ ] All tasks have `<automated>` verify or Wave 0 dependencies
- [ ] Sampling continuity: no 3 consecutive tasks without automated verify
- [ ] Wave 0 covers all MISSING references
- [ ] No watch-mode flags
- [ ] Feedback latency < 120s
- [ ] `nyquist_compliant: true` set in frontmatter

**Approval:** pending
