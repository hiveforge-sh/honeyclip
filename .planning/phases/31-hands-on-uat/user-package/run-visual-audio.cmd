@echo off
rem Phase 31 class-b checks (19-1, 19-3, 20-3, 22-3, 23-1, 23-2).
rem Opens each prepared output in turn. Double-click or run from any folder;
rem the script moves to the repo root itself. Needs ffplay on PATH (ships with ffmpeg).
rem Record results in Section 3 of 31-UAT.md, or reply "ID: pass|fail, notes".
setlocal EnableExtensions
pushd "%~dp0..\..\..\.." || exit /b 1

where ffplay >nul 2>nul
if errorlevel 1 (
  echo ffplay was not found on PATH. Install a full ffmpeg build, then run this again.
  popd & exit /b 1
)
if not exist "honeyclip.exe" (
  echo honeyclip.exe is not in the repo root. Run "nimble make" first.
  popd & exit /b 1
)
if not exist "build\uat31\user-package\19-1-watermark.mp4" (
  echo The prepared outputs in build\uat31\user-package are missing. Ask Claude to prepare them again.
  popd & exit /b 1
)

echo.
echo === 19-1 watermark ===
echo Look for: a red square logo in the bottom-right corner, about 20 percent of the video width
echo (128 px wide on this 640 px clip), slightly see-through (80 percent opacity), small margin
echo from the edges, present for the whole 4 seconds, nothing in the other corners.
echo Command: honeyclip.exe batch ^<folder^> --template ^<template^> ^(already run; see 31-UAT.md Section 3^)
pause
ffplay -autoexit -window_title "19-1 watermark" "build\uat31\user-package\19-1-watermark.mp4"

echo.
echo === 19-3 caption ===
echo Look for: white words with a dark outline near the bottom of the frame (the 150 px bottom
echo margin is known, not a finding), Liberation Sans Bold, about 60 px, appearing over the first
echo 5 seconds and gone afterwards. Words should be readable and not clipped at the edges.
echo Command: honeyclip.exe caption burn -i ^<clip^> -t ^<transcript.json^> -o ^<out.mp4^>
pause
ffplay -autoexit -window_title "19-3 caption" "build\uat31\user-package\19-3-caption.mp4"

echo.
echo === 20-3 preview progress line (needs this real terminal) ===
echo Look for: ONE progress line that updates in place (percent and time changing on the same
echo line). Fail if it scrolls a new line each update.
echo Command: honeyclip.exe preview build\uat31\media\face4k_60s.mp4 -o build\uat31\user-package\20-3.mp4
pause
.\honeyclip.exe preview build\uat31\media\face4k_60s.mp4 -o build\uat31\user-package\20-3.mp4
echo preview exit code: %ERRORLEVEL%

echo.
echo === 22-3 enhance: three clips, same speech ===
echo Play order: 1 original (noisy), 2 FFmpeg backend, 3 neural backend (DeepFilterNet).
echo Look for: 2 and 3 quieter in the hiss than 1, speech clear without watery or
echo robotic artifacts, no clicks, similar loudness across all three. Hiss that never
echo fully goes away on 2 is expected. The clips are about 8.5 seconds each.
echo Command (your own recording longer than 1 hour, check for seams and sync):
echo   honeyclip.exe enhance "^<your recording longer than 1 hour^>" --backend=ffmpeg -o enhanced.mp4
pause
ffplay -autoexit -window_title "22-3 1 of 3: original" "build\uat31\user-package\22-3-noisy-original.mp4"
ffplay -autoexit -window_title "22-3 2 of 3: ffmpeg backend" "build\uat31\user-package\22-3-enhanced-ffmpeg.mp4"
ffplay -autoexit -window_title "22-3 3 of 3: neural backend" "build\uat31\user-package\22-3-enhanced-neural.mp4"

echo.
echo === 23-1 Piper voice ===
echo Look for: clear, natural-enough English narration of the sample script (about 38 seconds),
echo no clipping, no long dead air between sentences, words not swallowed.
echo Command: honeyclip.exe voiceover tests\fixtures\voice_sample.txt -o build\uat31\user-package\23-1-voice.wav
pause
ffplay -autoexit -nodisp -window_title "23-1 voice" "build\uat31\user-package\23-1-voice.wav"

echo.
echo === 23-2 ducking ===
echo Look for: a steady 440 Hz tone (stands in for the original audio) that drops clearly
echo while the narrator speaks and comes back up between lines (cues at 0-2.5, 3-5 and 6-8 s).
echo Known: the audio track ends when the narration ends (about 8 s) while the picture runs
echo to 10 s; that is recorded as finding F-10, not something to rate here.
echo Command: honeyclip.exe voiceover tests\fixtures\voice_sample.srt --video build\uat31\media\duck_base.mp4 --mix duck -o build\uat31\user-package\23-2-duck.mp4
pause
ffplay -autoexit -window_title "23-2 ducking" "build\uat31\user-package\23-2-duck.mp4"

echo.
echo Done. Record each result (pass or fail plus notes) in 31-UAT.md Section 3.
popd
endlocal
