@echo off
rem OPTIONAL EXTRA (item 21-3, ComfyUI b-roll). Not part of the six class-b checks.
rem Usage: run-21-3-broll.cmd "C:\path\to\your-talking-clip.mp4"
rem The clip should have real speech with natural pauses of a few seconds (a recording of you
rem talking). Needs the ComfyUI install from the phase (see 31-DECISIONS.md "Installed"),
rem the SDXL workflow build\uat31\comfyui_sdxl_txt2img.json, and a whisper model in
rem %USERPROFILE%\.cache\whisper. The script starts ComfyUI itself and stops it afterwards.
setlocal EnableExtensions
if "%~1"=="" (
  echo Usage: run-21-3-broll.cmd "path\to\your-talking-clip.mp4"
  exit /b 2
)
if not exist "%~1" (
  echo Clip not found: %~1
  exit /b 2
)
set "SRC=%~f1"
pushd "%~dp0..\..\..\.." || exit /b 1

set "COMFY=%USERPROFILE%\honeyclip-uat31\ComfyUI\ComfyUI_windows_portable"
set "WF=build\uat31\comfyui_sdxl_txt2img.json"
set "OUTD=build\uat31\user-package"
set "OUT=%OUTD%\21-3-broll.mp4"
set "SIDE=%OUTD%\21-3-broll.json"
set "QJSON=%OUTD%\21-3-broll-q.json"
set "PIDFILE=%OUTD%\comfyui.pid"
set "RC=0"
set "CPID="

if not exist "honeyclip.exe" (echo honeyclip.exe is not in the repo root. & set "RC=1" & goto :end)
if not exist "%COMFY%\python_embeded\python.exe" (echo ComfyUI not found at %COMFY% & set "RC=1" & goto :end)
if not exist "%WF%" (echo Workflow not found: %WF% & set "RC=1" & goto :end)
if not exist "%OUTD%" mkdir "%OUTD%"

rem Never touch a server this script did not start.
curl -s -f -o nul http://127.0.0.1:8188/system_stats
if not errorlevel 1 (
  echo Something already answers on 127.0.0.1:8188. Close it first so this script can own the port.
  set "RC=1" & goto :end
)

echo [1/5] Starting ComfyUI on 127.0.0.1:8188 ...
if exist "%PIDFILE%" del "%PIDFILE%"
powershell -NoProfile -Command "$p = Start-Process -FilePath '%COMFY%\python_embeded\python.exe' -ArgumentList '-s','ComfyUI\main.py','--listen','127.0.0.1','--port','8188','--windows-standalone-build' -WorkingDirectory '%COMFY%' -WindowStyle Hidden -PassThru -RedirectStandardOutput '%CD%\%OUTD%\comfyui.out.log' -RedirectStandardError '%CD%\%OUTD%\comfyui.err.log'; Set-Content -Path '%CD%\%PIDFILE%' -Value $p.Id"
if errorlevel 1 (echo Could not start ComfyUI. & set "RC=1" & goto :end)
set /p CPID=<"%PIDFILE%"
echo ComfyUI process id %CPID% (this script stops it at the end).

echo Waiting for ComfyUI to answer (up to 5 minutes) ...
set "READY="
for /l %%i in (1,1,150) do if not defined READY (
  curl -s -f -o nul http://127.0.0.1:8188/system_stats && set "READY=1"
  if not defined READY "%SystemRoot%\System32\timeout.exe" /t 2 /nobreak >nul
)
if not defined READY (echo ComfyUI did not become ready. See %OUTD%\comfyui.err.log & set "RC=1" & goto :end)
echo ComfyUI is ready.

echo [2/5] Render with b-roll (generates one image; the first image loads SDXL and is slow) ...
echo Command: honeyclip.exe broll "%SRC%" --backend comfyui --workflow %WF% --max-broll 1 --render -o %OUT%
.\honeyclip.exe broll "%SRC%" --backend comfyui --workflow %WF% --max-broll 1 --render -o "%OUT%"
if errorlevel 1 (echo FAIL: honeyclip broll exited with an error. & set "RC=1" & goto :end)
if not exist "%OUT%" (echo FAIL: %OUT% was not written. Likely no insertion point found in this clip. & set "RC=1" & goto :end)

echo [3/5] Check: audio kept
set "AUD="
for /f %%a in ('ffprobe -v error -select_streams a:0 -show_entries stream^=codec_type -of csv^=p^=0 "%OUT%"') do set "AUD=%%a"
set "DIN="
set "DOUT="
for /f %%a in ('ffprobe -v error -select_streams a:0 -show_entries stream^=duration -of csv^=p^=0 "%SRC%"') do set "DIN=%%a"
for /f %%a in ('ffprobe -v error -select_streams a:0 -show_entries stream^=duration -of csv^=p^=0 "%OUT%"') do set "DOUT=%%a"
if not "%AUD%"=="audio" (echo AUDIO-KEPT: FAIL, no audio stream in %OUT% & set "RC=1" & goto :sidecar)
powershell -NoProfile -Command "if ([math]::Abs(%DIN% - %DOUT%) -lt 1.0) { exit 0 } else { exit 1 }"
if errorlevel 1 (echo AUDIO-KEPT: FAIL, audio length %DOUT% s vs input %DIN% s & set "RC=1") else (echo AUDIO-KEPT: PASS, audio %DOUT% s vs input %DIN% s)

:sidecar
echo [4/5] Check: _broll.json sidecar written
if exist "%SIDE%" (echo SIDECAR: PASS, %SIDE%) else (echo SIDECAR: FAIL, %SIDE% missing & set "RC=1")

echo [5/5] Check: -q keeps face detection (second run, marker JSON only)
.\honeyclip.exe broll "%SRC%" --backend comfyui --workflow %WF% --max-broll 1 -q -o "%QJSON%"
if errorlevel 1 (echo QUIET-FACES: FAIL, the -q run exited with an error & set "RC=1" & goto :end)
powershell -NoProfile -Command "$a=(Get-Content '%SIDE%' -Raw | ConvertFrom-Json).insertions[0]; $b=(Get-Content '%QJSON%' -Raw | ConvertFrom-Json).insertions[0]; if ($a.startMs -eq $b.startMs -and $a.score -eq $b.score) { Write-Host ('QUIET-FACES: PASS, same insertion at {0} ms, score {1}' -f $a.startMs,$a.score); exit 0 } else { Write-Host ('QUIET-FACES: FAIL, normal {0} ms score {1}; -q {2} ms score {3}' -f $a.startMs,$a.score,$b.startMs,$b.score); exit 1 }"
if errorlevel 1 set "RC=1"
echo (If your clip shows no face, equal scores prove little; say so in the notes.)

:end
if defined CPID (
  echo Stopping ComfyUI process %CPID% ...
  taskkill /PID %CPID% /T /F >nul 2>nul
)
echo.
echo Output: %OUT%  sidecar: %SIDE%
echo Look at %OUT%: the generated image appears at the pause, your voice keeps playing under it.
echo Record the result under 21-3 in 31-UAT.md Section 3 (Optional extra), or reply "21-3: pass|fail, notes".
if "%RC%"=="0" (echo OVERALL: PASS) else (echo OVERALL: FAIL or incomplete)
popd
endlocal & exit /b %RC%
