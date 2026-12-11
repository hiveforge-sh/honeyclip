---
phase: 24
slug: social-posting
status: draft
nyquist_compliant: true
wave_0_complete: false
created: 2026-12-11
---

# Phase 24 — Validation Strategy

> Per-phase validation contract for feedback sampling during execution.

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | Nim stdlib `unittest` (unit suites under `tests/social/t_*.nim`; each file is compiled and run separately by a `listFiles("tests/social")` loop in the `nimble test` task, no aggregator file) + Python `unittest` E2E (`tests/test_social.py`, mock HTTP servers sending `Connection: close`) |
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

*Filled after planning from the PLAN.md task list. `nim c -d:ssl ...` = `nim c -d:ssl --gcc.exe:"$G" --gcc.linkerexe:"$G" --path:src -r` with `G=$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe`. "W0" = file created by the plan itself.*

| Task ID | Plan | Wave | Requirement | Threat Ref | Secure Behavior | Test Type | Automated Command | File Exists | Status |
|---------|------|------|-------------|------------|-----------------|-----------|-------------------|-------------|--------|
| 24-01-01 | 01 | 1 | SOCIAL-01..03 | T-24-14 | SSL on in every build | build | `grep -c 'flags &= "-d:ssl "' honeyclip.nimble && nimble make` | W0 | ⬜ pending |
| 24-01-02 | 01 | 1 | SOCIAL-01..03 | T-24-06, T-24-14 | 308/302 never followed; headers in/out; TLS loads and rejects untrusted cert | unit | `nim c -d:ssl ... --path:src -r tests/social/t_http_request.nim` + unit_broll/unit_voice | W0 | ⬜ pending |
| 24-02-01 | 02 | 1 | SOCIAL-01..03 | — | shared types | unit | `nim c -d:ssl ... --path:src -r tests/social/t_types.nim` | W0 | ⬜ pending |
| 24-02-02 | 02 | 1 | SOCIAL-01..03 | T-24-04 | env-first secrets, never logged | unit | `nim c -d:ssl ... --path:src -r tests/social/t_config_social.nim` | W0 | ⬜ pending |
| 24-03-01 | 03 | 1 | SOCIAL-04 | — | past --at rejected | unit | `nim c -d:ssl ... --path:src -r tests/social/t_schedule.nim` | W0 | ⬜ pending |
| 24-03-02 | 03 | 1 | SOCIAL-01,02 | T-24-05, T-24-04 | session URL allow-list, redaction | unit | `nim c -d:ssl ... --path:src -r tests/social/t_transfer.nim` | W0 | ⬜ pending |
| 24-03-03 | 03 | 1 | SOCIAL-04 | T-24-12 | exclusive lock | unit | `nim c -d:ssl ... --path:src -r tests/social/t_filelock.nim` | W0 | ⬜ pending |
| 24-04-01 | 04 | 2 | SOCIAL-05 | — | [post] loads, old templates load | unit | `nim c -d:ssl ... --path:src -r tests/social/t_template_post.nim` | W0 | ⬜ pending |
| 24-04-02 | 04 | 2 | SOCIAL-05, SOCIAL-03 | T-24-09, T-24-17 | private default, IG skip, scheduled YouTube needs explicit public (D-19), no literal ${} | unit | `nim c -d:ssl ... --path:src -r tests/social/t_metadata.nim` | W0 | ⬜ pending |
| 24-04-03 | 04 | 2 | SOCIAL-05 | T-24-18 | placeholder sources | unit | `nim c -d:ssl ... --path:src -r tests/social/t_metadata.nim` | W0 | ⬜ pending |
| 24-05-01 | 05 | 2 | SOCIAL-01..03 | T-24-09 | skip with hint, never re-encode | unit | `nim c -d:ssl ... --path:src -r tests/social/t_limits.nim` | W0 | ⬜ pending |
| 24-05-02 | 05 | 2 | SOCIAL-01..03 | — | codec/container normalisation | unit | `nim c -d:ssl ... --path:src -r tests/social/t_limits.nim` | W0 | ⬜ pending |
| 24-06-01 | 06 | 2 | SOCIAL-01..03 | T-24-03, T-24-12 | owner-only atomic writes | unit | `nim c -d:ssl ... --path:src -r tests/social/t_tokens.nim` | W0 | ⬜ pending |
| 24-06-02 | 06 | 2 | SOCIAL-01..03 | T-24-04, T-24-15 | accounts list without tokens | unit | `nim c -d:ssl ... --path:src -r tests/social/t_tokens.nim` | W0 | ⬜ pending |
| 24-07-01 | 07 | 2 | SOCIAL-04 | T-24-11 | dedupe log | unit | `nim c -d:ssl ... --path:src -r tests/social/t_store.nim` | W0 | ⬜ pending |
| 24-07-02 | 07 | 2 | SOCIAL-04 | T-24-10, T-24-20 | queue states, stale uploading -> failed | unit | `nim c -d:ssl ... --path:src -r tests/social/t_store.nim` | W0 | ⬜ pending |
| 24-08-01 | 08 | 2 | SOCIAL-01..03 | T-24-02, T-24-05 | PKCE vectors, no secret in URL | unit | `nim c -d:ssl ... --path:src -r tests/social/t_oauth_core.nim` | W0 | ⬜ pending |
| 24-08-02 | 08 | 2 | SOCIAL-01..03 | T-24-01, T-24-07, T-24-08 | state check, listener hardening | unit | `nim c -d:ssl ... --path:src -r tests/social/t_oauth_core.nim` | W0 | ⬜ pending |
| 24-09-01 | 09 | 2 | SOCIAL-01, SOCIAL-05 | T-24-05 | Location host check | unit | `nim c -d:ssl ... --path:src -r tests/social/t_youtube.nim` | W0 | ⬜ pending |
| 24-09-02 | 09 | 2 | SOCIAL-01, SOCIAL-04 | T-24-11 | 308/resume/retry, onPostId | unit | `nim c -d:ssl ... --path:src -r tests/social/t_youtube.nim` | W0 | ⬜ pending |
| 24-10-01 | 10 | 2 | SOCIAL-02 | T-24-09 | SELF_ONLY forced notice | unit | `nim c -d:ssl ... --path:src -r tests/social/t_tiktok.nim` | W0 | ⬜ pending |
| 24-10-02 | 10 | 2 | SOCIAL-02 | T-24-05, T-24-11 | upload_url check, chunk/poll | unit | `nim c -d:ssl ... --path:src -r tests/social/t_tiktok.nim` | W0 | ⬜ pending |
| 24-11-01 | 11 | 2 | SOCIAL-03 | T-24-04 | no access_token in URLs | unit | `nim c -d:ssl ... --path:src -r tests/social/t_instagram.nim` | W0 | ⬜ pending |
| 24-11-02 | 11 | 2 | SOCIAL-03 | T-24-05, T-24-09 | rupload host check, skipReason guard | unit | `nim c -d:ssl ... --path:src -r tests/social/t_instagram.nim` | W0 | ⬜ pending |
| 24-12-01 | 12 | 3 | SOCIAL-01..03 | T-24-04, T-24-13 | secrets only in POST bodies | unit | `nim c -d:ssl ... --path:src -r tests/social/t_auth.nim` | W0 | ⬜ pending |
| 24-12-02 | 12 | 3 | SOCIAL-01..03 | T-24-12 | rotation saved under lock before use | unit | `nim c -d:ssl ... --path:src -r tests/social/t_auth.nim` | W0 | ⬜ pending |
| 24-12-03 | 12 | 3 | SOCIAL-01..03 | T-24-01, T-24-04 | login prints no secrets | unit | `nim c -d:ssl ... --path:src -r tests/social/t_auth.nim` | W0 | ⬜ pending |
| 24-13-01 | 13 | 4 | SOCIAL-01..05 | T-24-09 | dry-run zero network, confirmation | unit | `nim c -d:ssl ... --path:src -r tests/social/t_runner.nim` | W0 | ⬜ pending |
| 24-13-02 | 13 | 4 | SOCIAL-01..05 | T-24-11, T-24-04 | isolation, log-before-poll, exit codes | unit | `nim c -d:ssl ... --path:src -r tests/social/t_runner.nim` | W0 | ⬜ pending |
| 24-14-01 | 14 | 5 | SOCIAL-04 | T-24-10, T-24-21 | hash re-verify, lock, late notice | unit | `nim c -d:ssl ... --path:src -r tests/social/t_queuerun.nim` | W0 | ⬜ pending |
| 24-14-02 | 14 | 5 | SOCIAL-04 | T-24-04 | list/cancel | unit | `nim c -d:ssl ... --path:src -r tests/social/t_queuerun.nim` | W0 | ⬜ pending |
| 24-15-01 | 15 | 6 | SOCIAL-01..05 | T-24-04 | no secret flags; exit 2 usage | unit | `nim c -d:ssl ... --path:src -r tests/social/t_post_cli.nim` | W0 | ⬜ pending |
| 24-15-02 | 15 | 6 | SOCIAL-01..05 | T-24-22 | clean Error! lines | compile | `nim check -d:ssl --path:src src/cmds/post.nim` | W0 | ⬜ pending |
| 24-15-03 | 15 | 6 | SOCIAL-01..05 | — | registered subcommand | smoke | `nimble make && ./honeyclip.exe post --help` | W0 | ⬜ pending |
| 24-16-01 | 16 | 7 | SOCIAL-01 | T-24-23 | isolated env, no real hosts | e2e | `python -c 'import social_e2e.mocks'` + grep gate | W0 | ⬜ pending |
| 24-16-02 | 16 | 7 | SOCIAL-01, SOCIAL-04, SOCIAL-05 | T-24-01, T-24-04 | loopback login, YouTube upload/schedule | e2e | `python tests/test_social.py -k login` / `-k youtube` | W0 | ⬜ pending |
| 24-16-03 | 16 | 7 | SOCIAL-05 | T-24-09 | dry-run/confirm/dedupe | e2e | `python tests/test_social.py -k post_flow` | W0 | ⬜ pending |
| 24-17-01 | 17 | 8 | SOCIAL-05 | T-24-09 | one confirmation per batch | unit | `nim c -d:ssl ... --path:src -r tests/social/t_batchpost.nim` | W0 | ⬜ pending |
| 24-17-02 | 17 | 8 | SOCIAL-05 | T-24-24 | post step on main thread | build | `nimble make && ./honeyclip.exe batch` | W0 | ⬜ pending |
| 24-17-03 | 17 | 8 | SOCIAL-05, SOCIAL-01 | T-24-11 | batch posting E2E | e2e | `python tests/test_social.py -k batch` | W0 | ⬜ pending |
| 24-18-01 | 18 | 8 | SOCIAL-02, SOCIAL-03 | T-24-04, T-24-09 | TikTok/Instagram E2E | e2e | `python tests/test_social.py -k tiktok` / `-k instagram` | W0 | ⬜ pending |
| 24-18-02 | 18 | 8 | SOCIAL-04 | T-24-10, T-24-21 | queue E2E | e2e | `python tests/test_social.py -k queue` | W0 | ⬜ pending |
| 24-19-01 | 19 | 9 | SOCIAL-01..03 | T-24-04 | README setup | doc | grep checks in plan | n/a | ⬜ pending |
| 24-19-02 | 19 | 9 | SOCIAL-04, SOCIAL-05 | T-24-09 | README posting/scheduling | doc | grep checks in plan | n/a | ⬜ pending |

*Status: ⬜ pending · ✅ green · ❌ red · ⚠️ flaky*

---

## Wave 0 Requirements

- [ ] `-d:ssl` on every nimble compile line (make, windows, test, coverage) + runtime TLS proof (https to a loopback self-signed listener fails with a certificate-verification error, not "SSL support is not available"/DLL-load)
- [ ] `HttpClientLike.request` (headers in/out, no redirect following) + Real/Mock implementations; QueueMock/PagedMock/LoopMock still compile
- [ ] `tests/social/t_*.nim` unit files, picked up by the `listFiles("tests/social")` loop in the `nimble test` task (no aggregator file)
- [ ] `tests/test_social.py` mock servers + fixtures, registered in `tests/test.py`
- [ ] Env-overridable base URLs (`HONEYCLIP_*_URL`, validated by `isAllowedBaseUrl`) and `--no-browser` / `HONEYCLIP_NO_BROWSER`

---

## Manual-Only Verifications

| Behavior | Requirement | Why Manual | Test Instructions |
|----------|-------------|------------|-------------------|
| Real YouTube login, private upload, `publishAt` flips public | SOCIAL-01, SOCIAL-04 | Needs user's Google Cloud app + channel | Register app, set consent screen "In production", `honeyclip post login youtube`, post a clip with `--privacy public --at` 10 min ahead (D-19: without public, YouTube is skipped) |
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
