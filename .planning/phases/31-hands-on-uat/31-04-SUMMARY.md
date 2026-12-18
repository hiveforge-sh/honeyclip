---
phase: 31-hands-on-uat
plan: 04
subsystem: uat
tags: [uat, preview, broll]
requires: [31-01, 31-03]
provides: [rows 20-1, 20-2, 20-4, 20-5, 20-6, 21-0..21-3 recorded; PREV-02 re-measured]
key-files:
  modified:
    - .planning/phases/31-hands-on-uat/31-UAT.md
    - .planning/phases/20-preview-generation/20-VERIFICATION.md
    - .planning/milestones/v2.0-REQUIREMENTS.md
metrics:
  completed: 2026-12-17
---

# Phase 31 Plan 04: Preview and B-roll UAT Summary

Preview items 20-1, 20-2, 20-4, 20-5, 20-6 and B-roll items 21-0, 21-1, 21-2 pass on build 82e9f18. 21-3 is blocked, and the free part of 21-4 could not be reached.

## Results
- 20-1 pass: 4K 13,891,108 B to 1280x720 1,123,908 B, 8.2x realtime.
- 20-2 pass: 8.04 / 7.30 / 7.53 s, median 7.53 s, 8.0x realtime (target 2.0x). Written to 20-VERIFICATION.md and v2.0-REQUIREMENTS.md (PREV-02; not in v2.1 REQUIREMENTS.md, so nothing to tick).
- 20-4 pass: Windows `detectGpu()` always returns CPU, so libx264 ran (ffprobe encoder tag). The Windows NVENC path does not exist. Finding F-01 (stale comment/row wording, cosmetic).
- 20-5 pass: existing parent writes the file. A missing parent exits 1 with no file, but the message is only "FFmpeg exited with code -2" (F-02, cosmetic).
- 20-6 pass: `-q` gives 0 bytes on stdout and stderr, exit 0.
- 21-0 pass, 21-1 pass (all 10 flags), 21-2 pass (12 tests, OK, 1 skipped).
- 21-3 blocked: broll finds no insertion point in any available media, so ComfyUI was never started. Static read: the client accepts `images` outputs, so SaveImage should work, but this was not run.
- 21-4 stays pending (class d). The free cost-gate run ended at "No B-roll insertion points detected", before the gate. The key grep count is 0. Static read of veo.nim: on a non-TTY without --yes the gate refuses without reading stdin.

## Findings
- F-01 cosmetic: stale NVENC comment in gpu_runtime.nim.
- F-02 cosmetic: unclear error for a missing output directory.
- F-03 cosmetic (needs triage): Piper speech with 1.8 to 6 s gaps over silence, noise or tone yields whisper `[BLANK_AUDIO]` segments or collapsed timestamps, so pauses stay under 1 s. broll does not filter non-speech markers the way `brandsteps.isNonSpeechOnly` does. It is unproven on real speech. 21-3 and the 21-4 gate check need a real talking clip with natural pauses, which is a user hand-off.

## Deviations
None to product code. No mock_comfyui.py was created (DEC-3 is install). The ComfyUI client check was static only.

## Observation
Face detection logs "CUDA unavailable ... onnxruntime_providers_cuda.dll Error 127" on this machine, so it fell back to CPU. This is outside this plan's items, but it is relevant to the GPU items.

## Commits
- d16a910a preview items and PREV-02
- 7cf550f8 broll items and findings

## Self-Check: PASSED
