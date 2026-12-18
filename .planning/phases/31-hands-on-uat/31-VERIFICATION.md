---
phase: 31-hands-on-uat
verified: 2026-12-18T17:58:20Z
status: human_needed
score: 5/5 roadmap success criteria verified (UAT-01..UAT-04 satisfied); 11 handed-off items + 1 blocked item await the user
overrides_applied: 0
deferred:
  - truth: "Paid API runs 21-4 (Veo), 22-2 (ElevenLabs Voice Isolator), 23-3 (ElevenLabs TTS)"
    addressed_in: "none (user decision DEC-2, 2026-12-17: no spend)"
    evidence: "31-DECISIONS.md DEC-2; rows 21-4/22-2/23-3 status deferred with reason; mirrored in 22-HUMAN-UAT.md and 23-HUMAN-UAT.md. Phase goal explicitly allows 'recorded as deferred with a reason'."
human_verification:
  - test: "24-1 YouTube login (handoff-live.cmd 24-1)"
    expected: "post login youtube succeeds on the test channel; post accounts lists it as default; no token text printed"
    why_human: "Needs the user's own OAuth client and a live Google account; Claude never posts live"
  - test: "24-2 YouTube real private upload (handoff-live.cmd 24-2)"
    expected: "youtube.com link printed; in Studio the video is Private with title, description and tags a,b (dry run already passed, evidence/24-2-dry-run.log)"
    why_human: "Live upload to a real account"
  - test: "24-3 YouTube scheduled publish --at (handoff-live.cmd 24-3)"
    expected: "Uploaded Private with the scheduled time shown in Studio equal to the typed local time; flips Public at that time; delete afterwards"
    why_human: "Live account, real time zone behaviour at YouTube"
  - test: "24-4 TikTok login (handoff-live.cmd 24-4)"
    expected: "Login succeeds, or the exact error text is recorded (endpoints are ASSUMED)"
    why_human: "Needs a TikTok developer app and live account"
  - test: "24-5 TikTok Direct Post and link format (handoff-live.cmd 24-5)"
    expected: "Post accepted as self-only, visible in the TikTok app; note which link format resolves"
    why_human: "Live post; link format is ASSUMED in tiktok.nim"
  - test: "24-6 TikTok unknown-status message (handoff-live.cmd 24-6, optional)"
    expected: "'upload accepted; status unknown ... check the TikTok app before posting again', not a failure"
    why_human: "Requires a live network drop after upload"
  - test: "24-7 Instagram login and /me/accounts (handoff-live.cmd 24-7)"
    expected: "Login succeeds; Business account linked to a Facebook Page is found; record any missing-field error"
    why_human: "Needs a Meta app and throwaway Business account"
  - test: "24-8 Instagram publish rules and permalink (handoff-live.cmd 24-8)"
    expected: "Private post is skipped; --privacy public publishes a Reel with a working permalink, no content_publishing_limit field error; delete the Reel immediately"
    why_human: "Live PUBLIC post on a throwaway account"
  - test: "24-14 Logout and revoke (handoff-live.cmd 24-14, then handoff-live.cmd cleanup)"
    expected: "Accounts removed, token revoked at Google, no .bak or leftover token under build\\uat31\\live-appdata"
    why_human: "Live revocation at the provider"
  - test: "26-1 CoreML on Apple Silicon, plus the Mac VideoToolbox part of 20-4 (handoff-mac.sh 26-1 clip.mp4)"
    expected: "[gpu] backend: coreml, BACKENDS: PASS vs CPU, CoreML not slower (or fallback recorded), --gpu auto picks coreml; preview proxy encoded with h264_videotoolbox"
    why_human: "Needs Apple Silicon hardware"
  - test: "26-2 Intel Mac notice (handoff-mac.sh 26-2 clip.mp4)"
    expected: "fetchort prints the no-official-build notice without failing; reframe reports backend none + libfacedetection fallback and finds faces; --gpu coreml exits non-zero with the CoreML-unavailable message"
    why_human: "Needs an Intel Mac"
  - test: "21-3 ComfyUI B-roll render on a real talking clip (run-21-3-broll.cmd \"<talking clip with multi-second pauses>\")"
    expected: "OVERALL: PASS with AUDIO-KEPT, SIDECAR and QUIET-FACES lines. If no insertion points are found on real speech, F-03 is promoted to a blocker"
    why_human: "Needs the user's own recorded speech with natural pauses; synthetic speech yields no insertion points (F-03)"
---

# Phase 31: Hands-On UAT Verification Report

**Phase Goal:** Every v2.0 UAT item is run, handed off with exact commands, or recorded as deferred with a reason, and blockers found are fixed
**Verified:** 2026-12-18T17:58:20Z
**Status:** human_needed
**Re-verification:** No (no previous 31-VERIFICATION.md)

## Verdict on `partial`

31-UAT.md `status: partial` is an acceptable outcome for this phase goal. The goal has three exits per item: run, handed off with exact commands, or deferred with a reason. All 37 granular items are in one of those: 22 pass, 11 handed-off with exact commands (`handoff-live.cmd`, `handoff-mac.sh`), 3 deferred with reason DEC-2, and 1 blocked (21-3) that has an exact hand-off command (`run-21-3-broll.cmd`) and a recorded reason. Pending is 0, fail is 0. All three blockers found (F-10, F-08, F-07) have code fixes in HEAD. What is left needs the user's hardware or live accounts, which is human verification, not a gap.

## Goal Achievement

### Observable Truths (ROADMAP success criteria)

| # | Truth | Status | Evidence |
|---|-------|--------|----------|
| 1 | Every UAT check that can run on this Windows + WSL machine has been run and its result recorded | VERIFIED | All 15 class-a and 2 class-a-WSL rows have a date, build and evidence log. `check_uat.py --class a --class a-WSL` ok. 21-3 was attempted (ComfyUI installed per DEC-3). It is blocked only because no talking clip with pauses exists here, and the reason is recorded (F-03). |
| 2 | Visual/audio checks have prepared commands and a results sheet, and the user's results are recorded | VERIFIED | 31-UAT.md Section 3 has a Command, Look-for, Pre-check and Result for all 6 class-b items (19-1, 19-3, 20-3, 22-3, 23-1, 23-2). Each has `Result: pass` from the user (2026-12-18, run-visual-audio.cmd exit 0). `--class b` ok. |
| 3 | Mac and live-account checks are handed off with exact commands; live posts use private/unlisted/test accounts; paid runs have a spend cap | VERIFIED | Section 4 gives exact commands, accounts (DEC-1: test channel/private, TikTok self-only, throwaway IG Business) and cleanup steps. The live script isolates APPDATA and HONEYCLIP_POST_DIR under build\uat31. Paid runs are refused unless `UAT_ALLOW_PAID` and `UAT_CAP_USD` are set (7 references in handoff-live.cmd). DEC-2 is no spend, so the cap is zero. `--class cd` ok. |
| 4 | Blockers are fixed within the milestone; cosmetic findings are listed as deferred | VERIFIED | F-10, F-08 and F-07 code fixes exist in HEAD (see Key Links). The 7 cosmetic findings (F-01..F-06, F-09) each have a deferral target. `--findings` (strict, no open blockers allowed) gives FINDINGS: ok. |
| 5 | The report states both the granular and the file-level count, and they reconcile | VERIFIED | `check_uat.py --counts` gives "20 audit + 17 extra = 37 items in 11 files", derived from the source VERIFICATION frontmatter. The 31-UAT.md frontmatter and Section 1 match. |

**Score:** 5/5 truths verified

### Deferred Items

| # | Item | Addressed In | Evidence |
|---|------|-------------|----------|
| 1 | 21-4 paid Veo run, 22-2 ElevenLabs isolator, 23-3 ElevenLabs TTS | Not scheduled (DEC-2, user decision) | The goal allows "recorded as deferred with a reason". The free 21-4 cost-gate check ran (evidence/21-4-cost-gate.log). The deferral is mirrored in 22-HUMAN-UAT.md and 23-HUMAN-UAT.md. |

### Required Artifacts (gap-closure code)

| Artifact | Expected | Status | Details |
|----------|----------|--------|---------|
| `src/voice/mix.nim` | F-10: narration padded to video length | VERIFIED | `buildPadCmd` (apad=whole_dur) at line 74. `mixNarration` pads short narration in every mode and returns an error when padding fails (line 123). Commit c97dc236. |
| `tests/voice/t_mix.nim` | F-10 regression tests | VERIFIED | A "pad cmd" test, plus `audioStreamSec` stream-duration checks for duck, replace, track (both streams), no-audio and overlong. Wired via tests/unit_voice.nim. Commits 1178cef5 and c97dc236. |
| `honeyclip.nimble` | F-08: SVT-AV1 without LTO on Linux | VERIFIED | Line 520 adds `when defined(linux): @["-DSVT_AV1_LTO=OFF"]`. Windows and macOS args are unchanged. Commit 0e51e012. |
| `src/reframe/compositor.nim` | F-07: validated piecewise crop, segment planner | VERIFIED | `validateCropCommands`, `parseCropSteps`, `planCropSegments`, `buildCropFilter`, `MaxCropFilterLen = 24_000`. Balanced-sum expression. |
| `src/cmds/reframe.nim` | F-07: no sendcmd, -nostdin, segmented render | VERIFIED | There is no sendcmd invocation (the only mention is the explanatory comment at line 450). Crop commands are validated before use. `runFfmpeg` prepends `-nostdin`. The segment and concat path covers long motion. There is no retry wrapper. |
| `tests/ml/t_reframe_cropcmd.nim` | F-07 regression tests | VERIFIED | 24 tests, including the 31-13 corrupted `crop y` line being rejected, expression values at each command time, and the cap and segment partitioning. It is picked up by the nimble `tests/ml` loop (honeyclip.nimble:206/223). |

### Key Link Verification

| From | To | Via | Status | Details |
|------|----|-----|--------|---------|
| `mixNarration` | `buildPadCmd` | execCmdEx when narration < video - 0.05 s | WIRED | The padded temp file replaces `narr` before the duck/replace/track graphs run. |
| `reframe` command | `planCropSegments` / `validateCropCommands` | direct calls before ffmpeg launch | WIRED | `segs[0].filter` builds the `-vf` chain. With more than one segment it renders each segment and joins them. |
| svtav1 Package | Linux cmake configure | `buildArguments` | WIRED | Proven by evidence/26-3-f08-linux-build.log: archive index has 4353 svt_ entries, AV1 encode smoke ran. |

### Data-Flow Trace (Level 4)

Not applicable. There is no UI or rendered dynamic data. The behavioural evidence is the per-fix logs: 23-2-f10-fix.log (duck/replace audio 10.000 s on a 10.000 s video, track within 0.043 s), 26-3-f07-stress.log (Linux cuda 60/60 clean, cpu 20/20) and 26-3-f07-windows-cuda.log (10/10 clean).

### Behavioral Spot-Checks

| Behavior | Command | Result | Status |
|----------|---------|--------|--------|
| Counts reconcile | `python check_uat.py` / `--counts` | COUNTS: 20 audit + 17 extra = 37 items in 11 files, exit 0 | PASS |
| No open blockers | `python check_uat.py --findings` (strict) | FINDINGS: ok, exit 0 | PASS |
| Per-class completeness | `--class a --class a-WSL --class b --class cd` | all ok, exit 0 | PASS |
| Secret/personal-path scan (default scope) | `python check_uat.py --scan` (no paths, falls through to default targets) | no SCAN lines, exit 0 | PASS |
| Scan widened to all phase .md | `--scan .planning/phases/31-hands-on-uat/*.md` | 4 hits, see Anti-Patterns | INFO |

No Nim compile, no WSL command: excluded by instruction. Test-suite results (t_mix 13/0, unit_voice 170/0, t_reframe_cropcmd 24/0 on Windows and Linux, unit 445/0) come from the SUMMARYs and were not re-run here.

### Probe Execution

Step 7c skipped: the phase declares no `scripts/*/tests/probe-*.sh`. `f07_stress.sh` is a WSL stress harness, and running it is excluded by instruction. Its recorded result was checked in the evidence log instead (F07-STRESS: PASS, F07-WINDOWS: PASS).

### Requirements Coverage

| Requirement | Source Plan | Description | Status | Evidence |
|-------------|------------|-------------|--------|----------|
| UAT-01 | 31-01..07 | Every runnable check run and recorded | SATISFIED | Truth 1 |
| UAT-02 | 31-03, 31-08, 31-10 | Visual/audio commands, results sheet, user results recorded | SATISFIED | Truth 2 |
| UAT-03 | 31-02, 31-07, 31-09, 31-10 | Mac/live handed off with exact commands, test accounts, spend cap | SATISFIED | Truth 3. The hand-off itself is the requirement. The live runs are human verification. |
| UAT-04 | 31-01, 31-10..15 | Blockers fixed, cosmetics deferred, both counts reported | SATISFIED | Truths 4 and 5 |

There are no orphaned requirements. REQUIREMENTS.md still shows UAT-01..04 as `[ ]` / Pending. That is a tracking update for the orchestrator, not a gap.

### Anti-Patterns Found

| File | Line | Pattern | Severity | Impact |
|------|------|---------|----------|--------|
| gap-closure source/test files | - | TBD/FIXME/XXX | - | None found |
| `src/reframe/compositor.nim` | 434-475 | `renderReframe` builds a command, discards it and returns true | Info | Pre-existing since Phase 7 (8cb2bd29). It is used only by tests/unit.nim, and the real render is in src/cmds/reframe.nim. It is not from this phase, but it is dead stub code worth removing later. |
| `31-01-PLAN.md` | 154 | scan "secret" + "personal path" | Info | False positive: the line contains the scan regexes themselves. |
| `31-03-PLAN.md` / `31-12-PLAN.md` | 44 / 59 | personal path (Windows username) | Info | These committed plan docs fall outside check_uat.py's declared scan scope. There is no secret. |
| `31-VALIDATION.md` | frontmatter | `status: draft`, `nyquist_compliant: false` | Info | Validation contract was never finalised. Bookkeeping only. |
| F-03 (31-UAT.md) | - | Cosmetic deferral of a possible functional defect | Warning | broll may not detect pauses in real speech because whisper `[BLANK_AUDIO]` markers are not filtered. It is cosmetic only until the user's 21-3 run. If that run finds no insertion points on a real talking clip, it becomes a blocker for broll detection. |

### Human Verification Required

These 12 items are still open. All have exact commands in `.planning/phases/31-hands-on-uat/user-package/`.

**Live social (`handoff-live.cmd <ID>`, from the repo root, DEC-1 test accounts, isolated config dir):**
1. 24-1: YouTube login, then `post accounts`
2. 24-2: real private YouTube upload (dry run already passed)
3. 24-3: scheduled publish `--at` (throwaway channel; it goes Public, delete afterwards)
4. 24-4: TikTok login (record exact errors; endpoints ASSUMED)
5. 24-5: TikTok Direct Post self-only and link format
6. 24-6: TikTok unknown-status message (optional)
7. 24-7: Instagram login and /me/accounts
8. 24-8: Instagram Reel publish and permalink (PUBLIC on throwaway, delete immediately)
9. 24-14: logout of all three, revoke at Google, then `handoff-live.cmd cleanup`

**Mac (`handoff-mac.sh <ID> clip.mp4`):**
10. 26-1: CoreML on Apple Silicon, including the VideoToolbox proxy part of 20-4
11. 26-2: Intel Mac fallback notice and the CoreML-unavailable error

**Blocked, needs the user's clip:**
12. 21-3: `run-21-3-broll.cmd "<talking clip with multi-second pauses>"`. Expect OVERALL: PASS. A failure to find insertion points on real speech promotes F-03 to a blocker.

**Not human verification (deferred by DEC-2, no spend):** 21-4, 22-2, 23-3. If the user ever sets a cap, the scripts are ready (`UAT_ALLOW_PAID=1`, `UAT_CAP_USD`).

### Gaps Summary

No blocking gaps. Every item has a recorded outcome that the phase goal allows. All three blockers have real code fixes with regression tests and post-fix evidence:
- F-10: apad padding in all mix modes.
- F-08: `-DSVT_AV1_LTO=OFF` on Linux.
- F-07: sendcmd removed in favour of a validated piecewise crop expression, `-nostdin` and a segmented fallback.

One stated limit remains on F-07: it was never reproduced after 31-07. The fix therefore rests on removing the code path the core dumps implicate, plus a 0/60 stress that bounds any remaining rate below about 5% at 95%. That is honest and sufficient for closure, but it is not a before/after proof. The status is human_needed only because the 11 handed-off items and the blocked 21-3 need the user's hardware, accounts or recording.

---

_Verified: 2026-12-18T17:58:20Z_
_Verifier: Claude (gsd-verifier)_
