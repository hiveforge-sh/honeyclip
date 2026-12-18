# Phase 31 user package: visual and audio checks

Six checks only a person can judge: 19-1 watermark, 19-3 caption, 20-3 preview progress line, 22-3 audio enhance, 23-1 Piper voice, 23-2 ducking.

## Run

1. Open a terminal (a real one: 20-3 needs it) in the repo root.
2. Run `.planning\phases\31-hands-on-uat\user-package\run-visual-audio.cmd`. It moves to the repo root by itself, so any folder works.
3. For each item it prints what to look or listen for, waits for a key, then opens the prepared output with `ffplay` (close the window or let it finish to continue). 20-3 runs the preview command itself so you can watch the progress line.

Needs `ffplay` on PATH (part of a full ffmpeg build) and `honeyclip.exe` in the repo root. The prepared media is in `build\uat31\user-package\` (gitignored); if it is missing, ask Claude to prepare it again.

## Record results

Either fill in `Result:` and `Notes:` for each ID in Section 3 of `31-UAT.md`, or reply with one line per item: `ID: pass|fail, notes`.

What Claude already measured (not a judgement of how it looks or sounds) is in `evidence\*-precheck.log` and in the `Pre-check:` line of each Section 3 entry.

## Known, do not report as new

- 19-3: the caption bottom margin is fixed at 150 px.
- 22-3: chunking uses a fixed -30 dB silence threshold.
- 23-2: the output audio ends when the narration ends (about 7.9 s) while the picture runs to 10 s. Recorded as finding F-10.

## Optional extra: 21-3 ComfyUI b-roll

Not one of the six. 21-3 is blocked because no clip on this machine has real speech with multi-second pauses, so honeyclip finds no b-roll insertion point. If you have a recording of yourself talking with natural pauses:

```
.planning\phases\31-hands-on-uat\user-package\run-21-3-broll.cmd "<path to your talking clip>"
```

The script starts ComfyUI from `%USERPROFILE%\honeyclip-uat31\ComfyUI\ComfyUI_windows_portable` on 127.0.0.1:8188 and waits until it answers, then renders with the local SDXL workflow `build\uat31\comfyui_sdxl_txt2img.json` (one inserted image; the first image loads the 6.9 GB model, so allow several minutes). It prints `AUDIO-KEPT`, `SIDECAR` and `QUIET-FACES` lines and `OVERALL: PASS` or `FAIL`, then stops the ComfyUI process it started (and only that one). It refuses to run if something else already answers on port 8188. It needs a whisper model in `%USERPROFILE%\.cache\whisper` and a free GPU. Output goes to `build\uat31\user-package\21-3-broll.mp4` and `.json`. Report the result as `21-3: pass|fail, notes`; the row stays `blocked` until you do.
