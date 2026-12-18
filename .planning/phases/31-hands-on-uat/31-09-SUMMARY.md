---
phase: 31-hands-on-uat
plan: 09
subsystem: testing
tags: [uat, handoff, social-posting, coreml, paid-apis]
requires:
  - phase: 31-08
    provides: class b package and results sheet
provides:
  - Section 4 of 31-UAT.md filled for 14 class c/d items
  - user-package/handoff-live.cmd (live posting and paid items)
  - user-package/handoff-mac.sh (26-1 incl. 20-4 Mac part, 26-2)
affects: [31-10]
key-files:
  created:
    - .planning/phases/31-hands-on-uat/user-package/handoff-live.cmd
    - .planning/phases/31-hands-on-uat/user-package/handoff-mac.sh
  modified:
    - .planning/phases/31-hands-on-uat/31-UAT.md
key-decisions:
  - "21-4, 22-2, 23-3 recorded deferred (DEC-2 not run); paid blocks in the script stay gated behind UAT_ALLOW_PAID=1 and UAT_CAP_USD"
  - "24-13 and 26-3 Linux headings marked not handed off (ran in 31-07, DEC-5)"
metrics:
  completed: 2026-12-17
---

# Phase 31 Plan 09: Class c/d hand-off package Summary

Hand-off scripts and Section 4 sheet for the Mac, live-posting and paid checks; nothing was posted, spent or run live.

## What was done

- `handoff-live.cmd`: one labelled block per item (24-1..24-8, 24-14, 21-4, 22-2, 23-3, plus `cleanup`), run as `handoff-live.cmd 24-2`. Uses throwaway `APPDATA` and `HONEYCLIP_POST_DIR` under `build\uat31`, checks env-var keys before use (never echoes them), runs `--dry-run` first, then pauses before the real command. Only `%VAR%` references, no key values, no personal paths. Syntax-checked with `cmd /c`: unknown item, missing clip, missing key and the paid gate all stop with a clear message.
- `handoff-mac.sh`: 26-1 (build, coreml reframe, cpu compare, timings, auto, and the 20-4 `h264_videotoolbox` proxy check) and 26-2 (Intel notice). Uses a `mktemp` dir removed on exit. `bash -n` passes.
- Section 4 of `31-UAT.md`: Command, Account/Spend cap, Cleanup, Result and Notes for every item. Accounts copied from DEC-1 (24-8 warns the Reel is public and must be deleted at once). Cleanup lists test post deletion, `post queue cancel`, `post logout`, Google permissions revoke, and removal of the throwaway dirs.
- Rows: 26-1, 26-2, 24-1..24-8, 24-14 are `handed-off` (2026-12-17); 21-4, 22-2, 23-3 are `deferred: DEC-2 not run`. The 21-4 cost-gate and 24-2 dry-run notes are kept. Totals rewritten: handed-off 17, deferred 3, pending 0.
- 24-13 and 26-3 Linux headings now read "not handed off, ran in 31-07".

## Deviations from Plan

- [Rule 1] The 21-4 row note said "paid run stays for plan 08"; replaced with the DEC-2 deferral so the row is not stale.
- The paid blocks exist in the script (as the plan requires) but are gated by `UAT_ALLOW_PAID=1` and `UAT_CAP_USD`, because DEC-2 is "not run".

## Verification

`check_uat.py --class cd`, `--scan` and `--counts` all exit 0.

## Commits

- 12006926: docs(31-09): hand-off package for class c/d items

## Self-Check: PASSED
