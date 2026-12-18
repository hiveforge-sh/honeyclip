---
phase: 31
slug: hands-on-uat
status: draft
nyquist_compliant: false
wave_0_complete: false
created: 2026-12-17
---

# Phase 31 — Validation Strategy

> Per-phase validation contract for feedback sampling during execution.

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | `check_uat.py` (phase-local report checker), plus Nim `nimble test` and the Python e2e modules (`tests/test_*.py`, `tests/batch_e2e`, `tests/social_e2e`) |
| **Config file** | none; Wave 0 creates `.planning/phases/31-hands-on-uat/check_uat.py` |
| **Quick run command** | `python .planning/phases/31-hands-on-uat/check_uat.py` |
| **Full suite command** | `python .planning/phases/31-hands-on-uat/check_uat.py --counts --findings` then `nimble test` and the Python e2e modules (never two Nim compiles at once) |
| **Estimated runtime** | ~5 seconds (check_uat.py); full suite several minutes |

---

## Sampling Rate

- **After every task commit:** Run `check_uat.py` on the edited rows
- **After every plan wave:** Re-run the class-a commands for any item touched by a fix, then `check_uat.py --counts --findings`
- **Before `/gsd:verify-work`:** `check_uat.py` green; full `nimble test` and Python e2e green after any gap-closure fix
- **Max feedback latency:** 10 seconds for the quick check

---

## Per-Task Verification Map

| Req | Behavior | Test Type | Automated Command | File Exists | Status |
|-----|----------|-----------|-------------------|-------------|--------|
| UAT-01 | Every class-a item has a recorded result (pass/fail/blocked/deferred) and an existing evidence path | script | `python .planning/phases/31-hands-on-uat/check_uat.py --class a` | ❌ W0 | ⬜ pending |
| UAT-02 | Every class-b item has a command, a results-sheet row and a recorded user result (or `handed-off` with date) | script | `check_uat.py --class b` | ❌ W0 | ⬜ pending |
| UAT-03 | Every class-c/d item is `handed-off` with an exact command; each live item names a private/unlisted/test account; each paid item names a spend cap; no secrets in the file | script + secret scan | `check_uat.py --class cd` | ❌ W0 | ⬜ pending |
| UAT-04 | Both counts stated (audit 20, granular 37 across 11 files) and reconcile; every finding fixed or deferred; no open blocker | script | `check_uat.py --counts --findings` | ❌ W0 | ⬜ pending |

Task IDs are filled in by the planner (`31-NN-TT`).

*Status: ⬜ pending · ✅ green · ❌ red · ⚠️ flaky*

---

## Wave 0 Requirements

- [ ] `31-UAT.md` skeleton with all 37 granular rows (class, source file, command, status, evidence)
- [ ] `check_uat.py` (re-derives counts from source VERIFICATION/HUMAN-UAT files, status completeness per class, secret scan)
- [ ] `evidence/` folder convention, with raw logs scrubbed of tokens and personal paths
- [ ] Fresh `nimble make`; record `git rev-parse HEAD` and the exe timestamp in the report

---

## Manual-Only Verifications

| Behavior | Requirement | Why Manual | Test Instructions |
|----------|-------------|------------|-------------------|
| Visual/audio judgement (19-1, 19-3, 20-3, 22-3, 23-1, 23-2) | UAT-02 | Needs the user's eyes and ears (and a TTY for 20-3) | Run the prepared command from the results sheet, record pass/fail and notes in `31-UAT.md` |
| Mac checks (26-1, 26-2, VideoToolbox part of 20-4) | UAT-03 | No Mac on this machine | Hand-off sheet gives exact commands; user records results |
| Live account / paid API (21-4, 22-2, 23-3, 24-1..24-8, 24-14) | UAT-03 | Real accounts and spend | Private/unlisted/test accounts only; spend cap stated per paid item |

---

## Validation Sign-Off

- [ ] All tasks have `<automated>` verify or Wave 0 dependencies
- [ ] Sampling continuity: no 3 consecutive tasks without automated verify
- [ ] Wave 0 covers all MISSING references
- [ ] No watch-mode flags
- [ ] Feedback latency < 10s
- [ ] `nyquist_compliant: true` set in frontmatter

**Approval:** pending
