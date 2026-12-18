---
phase: 31-hands-on-uat
plan: 08
subsystem: testing
tags: [uat, class-b, ffmpeg, piper, deepfilternet, comfyui]
requires:
  - phase: 31-07
    provides: Linux build and WSL-conditional items
provides:
  - Prepared outputs, objective pre-checks and Section 3 sheet for the six class-b items
  - run-visual-audio.cmd, README and the optional run-21-3-broll.cmd
affects: [31-09, 31-10]
key-files:
  created:
    - .planning/phases/31-hands-on-uat/user-package/run-visual-audio.cmd
    - .planning/phases/31-hands-on-uat/user-package/run-21-3-broll.cmd
    - .planning/phases/31-hands-on-uat/user-package/README.md
    - .planning/phases/31-hands-on-uat/evidence/19-1-watermark-precheck.log
    - .planning/phases/31-hands-on-uat/evidence/19-3-caption-precheck.log
    - .planning/phases/31-hands-on-uat/evidence/22-3-enhance-precheck.log
    - .planning/phases/31-hands-on-uat/evidence/23-1-piper-precheck.log
    - .planning/phases/31-hands-on-uat/evidence/23-2-ducking-precheck.log
  modified:
    - .planning/phases/31-hands-on-uat/31-UAT.md
    - .planning/phases/31-hands-on-uat/uat_brand.py
key-decisions:
  - "Piper voice reused from build/uat31/voices (md5 2fc642b5... matches 24-12 log); no second download, one onnx copy under build"
  - "23-2 pre-check uses a 440 Hz tone bed and a 10 Hz bandpass so the dip is measurable despite the narration"
requirements-completed: [UAT-02]
duration: 55min
completed: 2026-12-17
---

# Phase 31 Plan 08: Class-b visual and audio package Summary

Six class-b items are prepared with measured pre-checks and a Section 3 sheet; all six rows are `handed-off` dated 2026-12-17. The user's own judgements (Result and Notes) are untouched and blank.

## Pre-check results (measurements, not judgements)

| Item | Result | Detail |
|------|--------|--------|
| 19-1 | WATERMARK-PRECHECK PASS | no ffmpeg on PATH; logo colour (201,0,49) at bottom-right, 128 px, about 10 px margin; top-left plain blue |
| 19-3 | CAPTION-PRECHECK PASS | no ffmpeg on PATH; 12083 near-white pixels in the lower third at 1.0 s, 0 at 6.5 s |
| 20-3 | none possible | needs a TTY; run inside run-visual-audio.cmd |
| 22-3 | ENHANCE-PRECHECK PASS | speech-to-noise gap 23.0 dB original, 29.1 ffmpeg, 40.5 neural; -16.3 / -16.1 / -16.0 LUFS; durations unchanged; measured, not listened to |
| 23-1 | VOICE-PRECHECK PASS | voice reused, WAV 24 kHz mono 38.6 s |
| 23-2 | VOICE-PRECHECK PASS | 440 Hz bed dips about 11 dB inside cues and returns to 0.0 dB difference in gaps |

## Extra scope: 21-3

`run-21-3-broll.cmd "<your talking clip>"` starts ComfyUI from the portable install on 127.0.0.1:8188, waits for readiness, runs the broll render with `build/uat31/comfyui_sdxl_txt2img.json` and `--max-broll 1`, prints AUDIO-KEPT, SIDECAR and QUIET-FACES lines, and stops only the process it started. QUIET-FACES compares insertion start and score between a normal run and a `-q` run; it is indicative only if the clip has no face. Section 3 has an optional line for the result. The 21-3 row stays `blocked`; class counts are unchanged (derived by check_uat.py).

Tested without a talking clip: usage and missing-file paths exit 2; with `face720_10s.mp4` (no speech) the script started ComfyUI, got ready, ran honeyclip (no insertion point), reported FAIL and stopped ComfyUI (port 8188 closed, no python_embeded left). The real generation, audio-kept, sidecar and -q checks have not run, because no suitable clip exists here.

## Deviations from Plan

- **[Rule 3] 23-2 bed clip:** `testsrc.mp4` is 2 s, shorter than the cues (to 8 s), so a 10 s `build/uat31/media/duck_base.mp4` (testsrc picture loop plus 440 Hz tone) is the 23-2 input. Sheet and script name it.
- **[Rule 3] 22-3 input:** reuses `build/uat31/22-1/noisy.mp4` (Piper speech over pink noise) instead of making a new clip, and ships it as the A/B original.
- **[Rule 3] 19-3:** uses `caption burn` with a hand-made transcript (no whisper) rather than a batch `[caption]` preset, matching the Phase 30 no-ffmpeg test.
- **Script fixes found while testing:** `.\honeyclip.exe` and `%SystemRoot%\System32\timeout.exe` are used so a Git Bash PATH cannot shadow them; cmd files are CRLF on disk.
- `23-2-ducking-precheck.log` is cut from the same single run as `23-1-piper-precheck.log`.
- Section 3 also records a new finding (below). Class totals in 31-UAT.md were rewritten by `check_uat.py --write-totals` (result_totals only; class counts unchanged).

## New finding

**F-10 (blocker, open: gap closure):** `voiceover --video ... --mix duck` ends the output audio when the narration ends (7.858 s audio vs 10.000 s video, ffprobe). The cause is by inspection only: `sidechaincompress` in `duckFilterGraph` (src/voice/mix.nim) ends at its shorter input. Ducking itself works. `--mix track` and `replace` were not checked. Left for gap closure; no product code was changed.

## Task Commits

1. Task 1: `92f74a97` test(31-08): class-b visual/audio package, pre-checks and results sheet

## Known Stubs

None. `Result: ____` and `Notes: ____` are intentionally blank for the user.

## Self-Check: PASSED

- check_uat.py --class b: ok; --counts: ok; --scan: clean; --scrub on all five logs: clean
- `find build -name en_US-lessac-medium.onnx` prints 1
- Commit 92f74a97 exists; all listed files exist. STATE.md and ROADMAP.md not touched.
