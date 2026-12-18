---
phase: 31-hands-on-uat
plan: 01
subsystem: uat
tags: [uat, build, reporting, checker]
requires: []
provides:
  - fresh honeyclip.exe (29.5.0) built from current HEAD with build stamp
  - 31-UAT.md with 37 item rows and five sections
  - check_uat.py (counts, per-class checks, findings, secret scan)
affects: [31-02, 31-03, 31-04, 31-05, 31-06, 31-07, 31-08, 31-09]
tech-stack:
  added: []
  patterns: [script-derived counts, per-class completeness gates]
key-files:
  created:
    - .planning/phases/31-hands-on-uat/31-UAT.md
    - .planning/phases/31-hands-on-uat/check_uat.py
    - .planning/phases/31-hands-on-uat/evidence/README.md
    - .planning/phases/31-hands-on-uat/evidence/00-build.log
  modified: []
key-decisions:
  - "Counts are only written by check_uat.py --write-totals; the Section 1 block under the marker is regenerated from rows and VERIFICATION frontmatter."
  - "Section 4 headings for a-WSL items (24-13, 26-3 Linux) are ignored by --class cd and enforced by --class a-WSL."
requirements-completed: [UAT-01, UAT-04]
duration: ~15 min
completed: 2026-12-17
---

# Phase 31 Plan 01: Wave 0 UAT scaffolding Summary

Rebuilt honeyclip from HEAD, created the 37-row UAT report, and added `check_uat.py`, which re-derives 20 audit + 17 extra = 37 items in 11 files from the source files.

## Tasks

| Task | Commit | Result |
|------|--------|--------|
| 1 Rebuild and record build stamp | fea137c7 | honeyclip.exe 2026-12-17 18:25:35, version 29.5.0, newer than HEAD commit time; evidence/00-build.log |
| 2 31-UAT.md with 37 rows | 42d8474b | Classes a 15, a-WSL 2, b 6, c 2, d 12; 20 F-rows, 17 extra; Sections 1-5 |
| 3 check_uat.py and evidence README | f3d1a4d9 | `--counts` prints `COUNTS: 20 audit + 17 extra = 37 items in 11 files`; totals written |

## Verification

- `check_uat.py --counts` exits 0; `--findings` exits 0 on the empty table.
- `--class a`, `--class b`, `--class cd`, `--class a-WSL` all exit non-zero on the pending skeleton, as intended.
- `--scan` exits 1 on a scratch file with a fake `AIza` key and on one with a personal path, 0 on a clean file (scratch files deleted).
- `result_totals` shows `pending: 37`.

## Deviations from Plan

**1. [Rule 3 - Blocking] `nimble make` printed nothing and built nothing on the first two runs**
- Found during: Task 1. Both non-verbose runs returned 0 with empty output and an unchanged exe.
- Fix: ran `nimble --verbose make`, which compiled (172 s, SuccessX) and copied the DLLs, CA bundle, font and ffmpeg-hc. Later plans should use `nimble --verbose make` and judge by exe mtime.

**2. Build stamp note.** HEAD moved from eba0877d to 82e9f18f (plan 31-02's docs commit) during the build. Only `.planning` files changed in between, so the exe matches the code at both. `build_commit` records 82e9f18f. `ffmpeg-hc.exe` keeps its 2026-12-16 mtime because it is copied from `build/bin`, not relinked.

## Known Stubs

Section 3 and 4 `Command: TBD by 31-08` / `31-09` lines and the pending status of all rows are intentional placeholders for later plans.

## Self-Check: PASSED

Files exist (31-UAT.md, check_uat.py, evidence/README.md, evidence/00-build.log); commits fea137c7, 42d8474b, f3d1a4d9 exist. STATE.md and ROADMAP.md untouched.
