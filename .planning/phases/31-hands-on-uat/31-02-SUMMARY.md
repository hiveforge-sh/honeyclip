---
phase: 31-hands-on-uat
plan: 02
subsystem: testing
tags: [uat, decisions, accounts, downloads, wsl]
requires: []
provides:
  - "31-DECISIONS.md with Facts and DEC-1..DEC-6 answered by the user"
affects: [31-03, 31-06, 31-08]
tech-stack:
  added: []
  patterns: []
key-files:
  created:
    - .planning/phases/31-hands-on-uat/31-DECISIONS.md
  modified: []
key-decisions:
  - "DEC-1: YouTube test channel/private, TikTok unaudited app self-only, Instagram throwaway Business account"
  - "DEC-2: ElevenLabs and Veo not run, no spend; 21-4, 22-2, 23-3 deferred (reason DEC-2); free cost-gate part of 21-4 still runs"
  - "DEC-3: install ComfyUI v0.49.0 portable NVIDIA (2,061.7 MB) with SDXL base 1.0 (6,938,078,334 bytes); model download still needs confirmation at plan 31-03's blocking checkpoint; 21-3 needs a matching SDXL txt2img workflow JSON"
  - "DEC-4: piper-tts 1.9.2 + deps, voice en_US-lessac-medium into build/uat31/voices, deepfilternet 0.5.6 + torch 2.2.2 in Python 3.11 venv all approved; DeepFilterNet pretrained model size unknown until first run"
  - "DEC-5: new distro Ubuntu-24.04, Linux build downloads approved, test media copied from Windows; runner distro Ubuntu untouched"
  - "DEC-6: yes, plan 06 may create task honeyclip-uat31-queue and must delete it at the end"
requirements-completed: [UAT-01, UAT-03]
duration: n/a
completed: 2026-12-17
---

# Phase 31 Plan 02: Open decisions Summary

Facts sheet (sizes from metadata only) plus the user's six recorded decisions DEC-1..DEC-6 in 31-DECISIONS.md.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 | Gather decision facts | 82e9f18f |
| 2 | DEC-1, DEC-2, DEC-6 | 51bee95c |
| 3 | DEC-3, DEC-4, DEC-5 | 51bee95c (recorded together with Task 2, one resume) |

## Deviations from Plan

- Tasks 2 and 3 were committed together because the user answered all six decisions in one reply.
- Added one Fact line to the ComfyUI section: SDXL base 1.0 size, 6,938,078,334 bytes, from an HTTP HEAD request (no download).
- `Choice:` lines are written `Choice: (2026-12-17) ...` so the plan's `^Choice: ` verify matches while still carrying the date.

## Notes for later plans

- Plan 31-03 must get the user's confirmation of the exact SDXL file, source and size before downloading it.
- Plan 06 deletes `honeyclip-uat31-queue` with `schtasks /Delete /TN honeyclip-uat31-queue /F`.
- Nothing was downloaded or installed in this plan.

## Known Stubs

None.

## Self-Check: PASSED

31-DECISIONS.md exists, no `Choice: PENDING` remains, the secret/email grep printed nothing, commits 82e9f18f and 51bee95c exist.
