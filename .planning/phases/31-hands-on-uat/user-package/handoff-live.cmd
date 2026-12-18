@echo off
rem Phase 31 hand-off: live social posting (24-1..24-8, 24-14) and paid API items (21-4, 22-2, 23-3).
rem Claude never runs this file. It posts to real platforms, so only run it on the test accounts
rem named in 31-UAT.md Section 4 (YouTube test channel / private, TikTok unaudited app / self-only,
rem Instagram throwaway Business account).
rem
rem Usage, from the repo root, in a real terminal:  handoff-live.cmd ITEM
rem   ITEM is one of: 24-1 24-2 24-3 24-4 24-5 24-6 24-7 24-8 24-14 21-4 22-2 23-3 cleanup
rem Run one item at a time. Each item checks its keys, runs --dry-run first where the command has one,
rem then waits for a key before the real command.
rem
rem Keys are read from environment variables you set yourself (never written here):
rem   HONEYCLIP_YOUTUBE_CLIENT_ID / HONEYCLIP_YOUTUBE_CLIENT_SECRET
rem   HONEYCLIP_TIKTOK_CLIENT_KEY / HONEYCLIP_TIKTOK_CLIENT_SECRET
rem   HONEYCLIP_INSTAGRAM_APP_ID / HONEYCLIP_INSTAGRAM_APP_SECRET
rem   ELEVENLABS_API_KEY, GEMINI_API_KEY (paid items only)
rem Also set UAT_CLIP to a vertical (9:16) test clip under 30 s, and for 24-3 a second clip in UAT_CLIP2.
setlocal EnableExtensions
pushd "%~dp0..\..\..\.." || exit /b 1

rem Throwaway config and data dirs: the real honeyclip tokens and queue are never touched.
set "APPDATA=%CD%\build\uat31\live-appdata"
set "HONEYCLIP_POST_DIR=%CD%\build\uat31\live-post"
if not exist "%APPDATA%" mkdir "%APPDATA%"
if not exist "%HONEYCLIP_POST_DIR%" mkdir "%HONEYCLIP_POST_DIR%"
set "HC=honeyclip.exe"
set "RC=0"

if not exist "%HC%" (echo honeyclip.exe is not in the repo root. & set "RC=1" & goto :end)
if "%~1"=="" goto :usage
for %%I in (24-1 24-2 24-3 24-4 24-5 24-6 24-7 24-8 24-14 21-4 22-2 23-3 cleanup) do if /i "%~1"=="%%I" goto :item_%%I
echo Unknown item: %~1
goto :usage

:usage
echo Usage: handoff-live.cmd ITEM   (24-1 24-2 24-3 24-4 24-5 24-6 24-7 24-8 24-14 21-4 22-2 23-3 cleanup)
echo Config dir for this run: %APPDATA%
set "RC=2" & goto :end

rem ---------------------------------------------------------------- helpers
:need
if "%~2"=="" exit /b 0
set "_V=%~1"
call set "_VAL=%%%_V%%%"
if "%_VAL%"=="" (echo STOP: environment variable %~1 is not set. & set "RC=1" & exit /b 1)
exit /b 0

:needclip
if "%UAT_CLIP%"=="" (echo STOP: set UAT_CLIP to a vertical test clip under 30 s. & set "RC=1" & exit /b 1)
if not exist "%UAT_CLIP%" (echo STOP: UAT_CLIP not found. & set "RC=1" & exit /b 1)
exit /b 0

:ask
echo.
echo About to run the REAL command (the dry run above, if any, has finished). Close this window to stop.
pause
exit /b 0

rem ---------------------------------------------------------------- YouTube (test channel / private)
:item_24-1
rem Account: YouTube test channel / private
call :need HONEYCLIP_YOUTUBE_CLIENT_ID x || goto :end
call :need HONEYCLIP_YOUTUBE_CLIENT_SECRET x || goto :end
echo 24-1 YouTube login, test channel. A browser opens: pick the TEST channel account.
call :ask
%HC% post login youtube
%HC% post accounts
echo Expect: logged in, account listed as default, no token text printed.
goto :end

:item_24-2
rem Account: YouTube test channel / private
call :needclip || goto :end
echo 24-2 dry run first (no network call):
%HC% post "%UAT_CLIP%" --to youtube --title "UAT ${DATE}" --description "uat" --tags a,b --dry-run
call :ask
%HC% post "%UAT_CLIP%" --to youtube --title "UAT ${DATE}" --description "uat" --tags a,b
echo Expect: youtube.com link; in YouTube Studio the video is Private with the same title, description, tags.
echo Delete the test video in Studio when done (or run: handoff-live.cmd cleanup, then follow its list).
goto :end

:item_24-3
rem Account: YouTube test channel / throwaway; scheduled public publish, delete afterwards
call :needclip || goto :end
if "%UAT_CLIP2%"=="" (echo STOP: set UAT_CLIP2 to a second test clip. & set "RC=1" & goto :end)
set "UAT_AT="
set /p "UAT_AT=Time 10 minutes from now, local time, format YYYY-MM-DD HH:MM: "
if "%UAT_AT%"=="" (echo STOP: no time given. & set "RC=1" & goto :end)
echo 24-3 dry run first:
%HC% post "%UAT_CLIP2%" --to youtube --privacy public --at "%UAT_AT%" --dry-run
call :ask
%HC% post "%UAT_CLIP2%" --to youtube --privacy public --at "%UAT_AT%"
echo Expect: uploaded Private with a scheduled time in Studio equal to %UAT_AT% (local zone correct).
echo Without --privacy public the same command is skipped with a reason. It flips to Public at the time: DELETE it right after.
goto :end

rem ---------------------------------------------------------------- TikTok (unaudited app, self-only)
:item_24-4
rem Account: TikTok unaudited app, self-only
call :need HONEYCLIP_TIKTOK_CLIENT_KEY x || goto :end
call :need HONEYCLIP_TIKTOK_CLIENT_SECRET x || goto :end
echo 24-4 TikTok login. Endpoints are ASSUMED: write down the exact error text if any step fails.
echo If the loopback redirect is rejected by your app settings, use: %HC% post login tiktok --paste
call :ask
%HC% post login tiktok
goto :end

:item_24-5
rem Account: TikTok unaudited app, self-only (posts are private to you)
call :needclip || goto :end
echo 24-5 dry run first:
%HC% post "%UAT_CLIP%" --to tiktok --title "uat" --dry-run
call :ask
%HC% post "%UAT_CLIP%" --to tiktok --title "uat"
echo Expect: accepted; the video shows in the TikTok app as self-only and honeyclip says so.
echo Open the printed link: does https://www.tiktok.com/video/ID resolve? If not, note the format that does (ASSUMED in tiktok.nim).
echo Delete the TikTok post afterwards.
goto :end

:item_24-6
rem Account: TikTok unaudited app, self-only. Optional, hard to force.
call :needclip || goto :end
echo 24-6 optional. Hard to force: either turn the network off right after the upload finishes,
echo or just note what a normal run prints. Expect on unknown status: "upload accepted; status unknown ...
echo check the TikTok app before posting again", NOT a failure. Only an explicit TikTok FAILED is an error.
echo Dry run first:
%HC% post "%UAT_CLIP%" --to tiktok --title "uat6" --dry-run
call :ask
%HC% post "%UAT_CLIP%" --to tiktok --title "uat6" --force
echo Delete the TikTok post afterwards.
goto :end

rem ---------------------------------------------------------------- Instagram (throwaway Business account)
:item_24-7
rem Account: Instagram throwaway Business account (linked to a Facebook Page)
call :need HONEYCLIP_INSTAGRAM_APP_ID x || goto :end
call :need HONEYCLIP_INSTAGRAM_APP_SECRET x || goto :end
echo 24-7 Instagram login and account discovery (/me/accounts is ASSUMED). Use the THROWAWAY Business account.
call :ask
%HC% post login instagram
%HC% post accounts
echo Expect: login succeeds and the Instagram business account is found. Note any missing-field error.
goto :end

:item_24-8
rem Account: Instagram throwaway Business account. WARNING: the API cannot post a private Reel.
call :needclip || goto :end
echo 24-8 step 1: default (private) must be SKIPPED with "no private Reels" and post nothing:
%HC% post "%UAT_CLIP%" --to instagram --dry-run
%HC% post "%UAT_CLIP%" --to instagram
echo.
echo 24-8 step 2 publishes a PUBLIC Reel on the throwaway account. Delete it IMMEDIATELY afterwards.
echo Dry run first:
%HC% post "%UAT_CLIP%" --to instagram --privacy public --dry-run
call :ask
%HC% post "%UAT_CLIP%" --to instagram --privacy public --yes
echo Expect: Reel published, a permalink that opens it, no content_publishing_limit field error (ASSUMED names).
echo NOW delete the Reel in the Instagram app.
goto :end

rem ---------------------------------------------------------------- 24-14 logout and revoke
:item_24-14
rem Account: YouTube test channel / private (also TikTok self-only and Instagram throwaway logout)
echo 24-14 logout. Follows 24-1.
echo Accounts before:
%HC% post accounts
call :ask
%HC% post logout youtube
%HC% post logout tiktok
%HC% post logout instagram
%HC% post accounts
echo Expect: accounts removed; no .bak or leftover token file in %APPDATA%.
dir /s /b "%APPDATA%" 2>nul
echo Then revoke the app at https://myaccount.google.com/permissions and confirm it no longer lists the app.
goto :end

rem ---------------------------------------------------------------- paid items (DEC-2: not run)
:item_21-4
rem Spend cap: not run (DEC-2). Only runs if you set UAT_ALLOW_PAID=1 and UAT_CAP_USD to your own cap.
call :paidgate || goto :end
call :need GEMINI_API_KEY x || goto :end
if "%UAT_CLIP4%"=="" (echo STOP: set UAT_CLIP4 to a 4 s speech clip. & set "RC=1" & goto :end)
echo 21-4 Veo b-roll, minimal input (4 s clip). No --yes: answer the cost prompt only if the estimate is under %UAT_CAP_USD% USD.
call :ask
if not exist build\uat31\veo mkdir build\uat31\veo
%HC% broll "%UAT_CLIP4%" --backend veo --render -o build\uat31\veo\out.mp4
echo Leak check: this must print nothing.
findstr /s /c:"%GEMINI_API_KEY%" build\uat31\veo\*
goto :end

:item_22-2
rem Spend cap: not run (DEC-2). Only runs if you set UAT_ALLOW_PAID=1 and UAT_CAP_USD to your own cap.
call :paidgate || goto :end
call :need ELEVENLABS_API_KEY x || goto :end
if "%UAT_CLIP10%"=="" (echo STOP: set UAT_CLIP10 to a clip under 10 s. & set "RC=1" & goto :end)
echo 22-2 ElevenLabs Voice Isolator, clip under 10 s. First WITHOUT --yes to see the cost prompt; answer y only under %UAT_CAP_USD% USD.
call :ask
if not exist build\uat31\paid mkdir build\uat31\paid
%HC% enhance "%UAT_CLIP10%" --backend=elevenlabs -o build\uat31\paid\22-2.mp4
echo Expect: cost prompt shown, Voice Isolator output accepted and loudness-normalized.
goto :end

:item_23-3
rem Spend cap: not run (DEC-2). Only runs if you set UAT_ALLOW_PAID=1 and UAT_CAP_USD to your own cap.
call :paidgate || goto :end
call :need ELEVENLABS_API_KEY x || goto :end
if not exist build\uat31\paid mkdir build\uat31\paid
> build\uat31\paid\23-3.txt echo This is a short test of the honeyclip voice over.
echo 23-3 ElevenLabs TTS, one sentence. WAIT AT LEAST 60 SECONDS at the cost prompt before answering y (WR-01 keep-alive).
call :ask
%HC% voiceover build\uat31\paid\23-3.txt --backend=elevenlabs -o build\uat31\paid\23-3.wav
echo Expect: cost prompt, then audible narration synthesized after the long wait (no connection error).
goto :end

:paidgate
if not "%UAT_ALLOW_PAID%"=="1" (echo STOP: DEC-2 says not run. Set UAT_ALLOW_PAID=1 and UAT_CAP_USD=your cap to override. & set "RC=1" & exit /b 1)
if "%UAT_CAP_USD%"=="" (echo STOP: set UAT_CAP_USD to your spend cap in USD, and set a provider-side hard limit first. & set "RC=1" & exit /b 1)
exit /b 0

rem ---------------------------------------------------------------- cleanup
:item_cleanup
echo Cleanup checklist (do each):
echo   1. Delete the YouTube test videos from 24-2 and 24-3 in YouTube Studio.
echo   2. Delete the TikTok test posts (24-5, 24-6) in the TikTok app.
echo   3. Delete the Instagram Reel from 24-8 if it is still up.
echo   4. Cancel queued posts: %HC% post list, then %HC% post queue cancel ID for each queued one.
echo   5. %HC% post logout youtube / tiktok / instagram  (item 24-14).
echo   6. Revoke at https://myaccount.google.com/permissions.
echo   7. Delete the throwaway dirs below, then unset the key env vars.
%HC% post list
echo.
echo Press a key to delete %APPDATA% and %HONEYCLIP_POST_DIR% (throwaway dirs only).
pause
rmdir /s /q "%APPDATA%"
rmdir /s /q "%HONEYCLIP_POST_DIR%"
goto :end

:end
popd
endlocal & exit /b %RC%
