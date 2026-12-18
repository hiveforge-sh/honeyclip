---
phase: 31-hands-on-uat
plan: 11
subsystem: voice
tags: [uat, gap-closure, voiceover, ffmpeg, mix, F-10]
requires:
  - phase: 31-08
    provides: 23-2 ducking pre-check, duck_base.mp4, Piper setup
provides:
  - Narration padded to the video length in every voiceover mix mode (F-10 fixed)
  - Audio-stream-duration regression checks in tests/voice/t_mix.nim
  - evidence/23-2-f10-fix.log (real-exe re-run, F10-FIX: PASS)
affects: [31-12, 31-13, 31-14, 31-15]
tech-stack:
  added: []
  patterns:
    - "Measure audio STREAM duration by decoding (-map 0:a:N -f null, last time=), not the container Duration line"
key-files:
  created:
    - .planning/phases/31-hands-on-uat/evidence/23-2-f10-fix.log
  modified:
    - src/voice/mix.nim
    - tests/voice/t_mix.nim
    - .planning/phases/31-hands-on-uat/31-UAT.md
key-decisions:
  - "F-10 fixed by padding the narration (apad=whole_dur) before any mode runs; duckFilterGraph left unchanged so its pinned test stands"
  - "Pad failure returns an error instead of silently writing truncated audio"
requirements-completed: [UAT-04, UAT-01]
duration: 25min
completed: 2026-12-18
---

# Phase 31 Plan 11: F-10 voiceover audio truncation fix Summary

`voiceover --mix duck|replace|track` now writes audio that runs the full video: narration shorter than the video is padded with silence (`apad=whole_dur=<video s>`) before mixing, so sidechaincompress/amix, the replace mux and the narration track all reach the end. F-10 is `fixed in 31-11`.

## What changed

- `src/voice/mix.nim`: new `buildPadCmd*(inWav, outWav, durSec)` (paths through quoteShell, duration formatted `{durSec:.3f}`). `mixNarration` adds the pad branch next to the existing trim branch (narration more than 0.05 s shorter than the video -> `<narration>_pad.wav`), uses it for all three modes, returns `could not pad narration to the video length: <ffmpeg tail>` on failure, and one shared temp variable is removed in the defer (trim or pad). Doc comment updated. No itsoffset; `duckFilterGraph` unchanged.
- `tests/voice/t_mix.nim`: `audioStreamSec(path, idx)` helper; stream-duration checks (within 0.1 s of 3.0 s) added to duck, replace, track (both streams), no-audio fallback and overlong; new "pad cmd" test. No existing check or tolerance changed.

## Tests

| Run | Result |
|-----|--------|
| t_mix RED (commit 1178cef5, before fix) | ok=8 failed=4: duck, replace, track (stream a:1), no-audio each measured 2.0 s (diff 1.0); overlong passed |
| t_mix GREEN (after fix) | ok=13 failed=0 |
| unit_voice (full voice suite) | ok=170 failed=0 |

## Real-exe measurements (build c97dc236, honeyclip.exe mtime 2026-12-17 18:25 -> 2026-12-18 08:39)

| Output | Video | Audio streams |
|--------|-------|---------------|
| build\uat31\f10\23-2-duck.mp4 | 10.000 s | a:0 10.000 s |
| build\uat31\f10\23-2-replace.mp4 | 10.000 s | a:0 10.000 s |
| build\uat31\f10\23-2-track.mkv | 10.043 s (container; mkv streams carry no duration) | a:0 original 10.000 s, a:1 narration 10.020 s (decoded) |

- Tail recovery 8.3-9.7 s, 440 Hz band: original -17.1 dB, duck output -17.1 dB (0.0 dB difference; before the fix no audio existed there).
- Ducking still works: gap 5.1-5.9 s -17.3 dB vs cue 2 3.2-4.4 s -27.6 dB, dip 10.3 dB (31-08 measured 11.1 dB; Piper synthesis varies slightly run to run).
- `F10-FIX: PASS`; log scrubbed (`SCRUB: clean`).

## UAT record

31-UAT.md: F-10 disposition `fixed in 31-11` with the fix note; row 23-2 stays `pass` with the user's verdict, Evidence adds evidence/23-2-f10-fix.log; Section 3 23-2 Look-for and Notes reworded; Section 6 lists only F-07 and F-08 as open, with F-10 under "Fixed in gap closure". Frontmatter `status: gaps` unchanged. `check_uat.py --counts` ok (37 items), `--findings --allow-open-blockers` ok, open blockers F-08, F-07.

## Commits

- 1178cef5 test(31-11): audio stream must last the full video in every mix mode (F-10)
- c97dc236 fix(31-11): pad narration to the video length so mixed audio runs to the end (F-10)
- 0399854a docs(31-11): F-10 fixed, 23-2 re-run evidence

## Deviations from Plan

1. **Track-mode video length:** the mkv has no per-stream durations, so the video length was taken from the container `format=duration` (10.043 s) rather than assumed; both audio streams are also within 0.1 s of the nominal 10.000 s.
2. **Section 6 intro sentence** ("three blockers are open") reworded to "three blockers were found ... (F-10 since fixed in 31-11; F-07 and F-08 still open)" so it no longer contradicts the list. Not in the plan's edit list; wording only.

Otherwise the plan ran as written. No Linux work, no downloads, the user's rated file in build\uat31\user-package was not touched.

## Known Stubs

None.

## Self-Check: PASSED

- FOUND: src/voice/mix.nim (apad=whole_dur= present), tests/voice/t_mix.nim (audioStreamSec), evidence/23-2-f10-fix.log (F10-FIX: PASS)
- FOUND commits: 1178cef5, c97dc236, 0399854a
