---
phase: 31-hands-on-uat
plan: 06
subsystem: uat-social
tags: [uat, social-posting, queue, task-scheduler, https]
requires: [31-05]
provides:
  - "24-9, 24-10, 24-11, 24-12 recorded as pass; 24-2 dry-run half recorded"
affects: [31-UAT.md]
key-files:
  created:
    - .planning/phases/31-hands-on-uat/uat_social.py
    - .planning/phases/31-hands-on-uat/evidence/24-2-dry-run.log
    - .planning/phases/31-hands-on-uat/evidence/24-9-queue.log
    - .planning/phases/31-hands-on-uat/evidence/24-10-scheduler.log
    - .planning/phases/31-hands-on-uat/evidence/24-11-clean-folder.log
    - .planning/phases/31-hands-on-uat/evidence/24-12-https.log
  modified:
    - .planning/phases/31-hands-on-uat/31-UAT.md
decisions: []
metrics:
  completed: 2026-12-17
---

# Phase 31 Plan 06: Social items without a live account Summary

The real honeyclip.exe (82e9f18) passed queue, Task Scheduler and clean-folder HTTPS checks using only loopback mocks and fake keys. 24-9, 24-10, 24-11 and 24-12 are pass; the 24-2 dry run passed and the row stays pending (class d).

## Results

| Item | Status | Evidence |
|------|--------|----------|
| 24-2 dry run | PASS (row stays pending, real upload handed off) | evidence/24-2-dry-run.log: title, description, tags, privacy private, 0 mock requests |
| 24-9 | pass | evidence/24-9-queue.log: at, list, past (rejected, exit 2), cancel, run-early, run-due (one upload, "late by 1m"), run-again (no second upload); `unittest social_e2e.test_e2e_queue` 8/8 OK |
| 24-10 | pass | evidence/24-10-scheduler.log: task `honeyclip-uat31-queue` ran at 19:47 and posted once ("late by 3m"), the 19:52 run found nothing due; task deleted, `schtasks /Query` fails |
| 24-11 | pass | evidence/24-11-clean-folder.log: --version 29.5.0, post list, login reached the consent URL, renamed cacert.pem gives the documented hint |
| 24-12 | pass | evidence/24-12-https.log: ElevenLabs reached over HTTPS, "HTTP 401" with a fake key; fake-key grep count 0 |

## Deviations from Plan

**1. [Rule 3 - Blocking] Queue scenario uses MockTiktok, not MockYoutube.** `post --at` queues locally only for platforms with no native scheduling. For YouTube, `--at` needs `--privacy public` and schedules at YouTube via publishAt (the first attempt uploaded straight to the YouTube mock). uat_social.py therefore reuses `MockTiktok` from tests/social_e2e/test_e2e_tiktok.py, the same mock the repo's queue tests use. The mock is loopback, so nothing changes for the safety rules.

**2. [Rule 1 - Bug, harness] Scheduler attempt 1 failed.** `uat_social.py serve` wrote relative paths to env.cmd; the task runs from another cwd and the wrapper logged "Access is denied". I deleted the task, added `.resolve()`, restarted the mock and re-created the task. Attempt 2 passed. Both attempts are in the log. This was a harness bug, not a product bug.

**3. Queue-scenario script bug.** The second test clip was a byte-identical copy, so honeyclip's same-clip dedupe ("already queued") skipped it and the cancel step cancelled the first entry. Fixed by making the clip differ. The product behaved correctly.

**4. 24-11 hint path.** `post login youtube` makes no HTTPS call before the browser callback, so it shows no CA hint. The hint was triggered with `post <clip> --to youtube --yes` against a closed loopback port (`http://127.0.0.1:1`), with cacert.pem renamed. No real YouTube host was contacted.

**5. 24-12 sub-checks.** Gemini: honeyclip has no key-only list call (flash and Veo only call generateContent and predictLongRunning, after the 21-4 cost gate), so it is recorded as covered by the 21-4 hand-off. Piper: the voice files already exist from plan 03 (md5 2fc642b535197b6305c7c8f92dc8b24f, one copy under build/uat31/voices), so no download was run.

## Findings

- F-06 (cosmetic, deferred): `voiceover --list-voices --backend=elevenlabs` without cacert.pem prints a raw Nim exception ("No SSL/TLS CA certificates found. [IOError]") rather than the friendly hint that `post` shows.

## Safety

- All posting traffic went to loopback mocks. The only real hosts contacted were api.elevenlabs.io (fake key, 401).
- `%APPDATA%\honeyclip` did not exist before or after the run.
- Task `honeyclip-uat31-queue` is deleted (`schtasks /Query` returns "cannot find the file"). "honeyclip post queue" and every other task were untouched.
- The mock servers (PIDs 40644 and 50968) are stopped. The queue-wrapper cosmetic: `echo ... exit %ERRORLEVEL%>>file` is parsed by cmd as a handle redirect, so the exit lines are missing from task.log.

## Commits

- 835384d5: test(31-06): 24-2 dry run, 24-9 queue and 24-10 scheduler against loopback mocks
- 751b89c6: test(31-06): 24-11 clean-folder and 24-12 HTTPS evidence

## Self-Check: PASSED

Files and both commits exist; `check_uat.py --counts` and `--scan` exit 0.
