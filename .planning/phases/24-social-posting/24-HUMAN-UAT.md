---
phase: 24-social-posting
status: pending
created: 2026-12-11
---

# Phase 24: Human UAT

These checks need your own developer apps and accounts. Use a short (under 30 s), vertical (9:16) test clip. Replace `clip.mp4` with it. Nothing here should go public except where a step says so; delete test posts afterwards. Follow README "Social posting" for registering the apps and config keys.

Before starting: `honeyclip post --help` prints usage. `honeyclip post accounts` says no accounts.

## YouTube (SOCIAL-01, SOCIAL-04)

1. **Login.** Set your Google client id/secret as in the README, then `honeyclip post login youtube`.
   Expected: browser opens, consent page appears, after approval the terminal says logged in. `honeyclip post accounts` lists the account as default. No token text appears in output.
   Phase 31 (2026-12-18): handed-off - not yet run by user (handoff-live.cmd 24-1); see 31-UAT.md row 24-1
2. **Private upload with metadata.** `honeyclip post clip.mp4 --to youtube --title "UAT ${DATE}" --description "uat" --tags a,b --dry-run`, then rerun without `--dry-run`, answer `y`.
   Expected: dry run shows title/description/tags/privacy private and makes no network call. Real run prints a youtube.com link. In YouTube Studio the video is Private with the same title, description and tags. If your API project is unaudited, honeyclip says privacy was forced private.
   Phase 31 (2026-12-18): handed-off - dry run passed 2026-12-17 (evidence/24-2-dry-run.log); real private upload not yet run by user; see 31-UAT.md row 24-2
3. **Scheduled publish.** `honeyclip post clip2.mp4 --to youtube --privacy public --at "<10 min from now, local time>"`.
   Expected: uploaded as Private with a scheduled time in Studio equal to what you typed (local time zone correct). Without `--privacy public` the same command is skipped with a clear reason. At the time it flips to Public (delete it after).
   Phase 31 (2026-12-18): handed-off - not yet run by user (handoff-live.cmd 24-3); see 31-UAT.md row 24-3

## TikTok (SOCIAL-02)

4. **Login (ASSUMED OAuth endpoints).** `honeyclip post login tiktok` (use `--paste` if the loopback redirect is rejected by your app settings).
   Expected: login succeeds. If an endpoint, scope or redirect rule is wrong, note the exact error text.
   Phase 31 (2026-12-18): handed-off - not yet run by user (handoff-live.cmd 24-4); see 31-UAT.md row 24-4
5. **Direct Post.** `honeyclip post clip.mp4 --to tiktok --title "uat"`.
   Expected: accepted; in the TikTok app the video appears (private/self-only on an unaudited app, and honeyclip says so). Record the link honeyclip prints and open it: confirm whether `https://www.tiktok.com/video/<id>` resolves, or note the format that does (ASSUMED in `tiktok.nim`).
   Phase 31 (2026-12-18): handed-off - not yet run by user (handoff-live.cmd 24-5); see 31-UAT.md row 24-5
6. **Unknown-status outcome (WR-03).** Hard to force; if you can, post while briefly offline after the upload finishes (or just note what a normal run prints).
   Expected: when status cannot be fetched, honeyclip prints "upload accepted; status unknown ... check the TikTok app before posting again" and does not report failure. Only an explicit TikTok FAILED is an error.
   Phase 31 (2026-12-18): handed-off - not yet run by user (handoff-live.cmd 24-6); see 31-UAT.md row 24-6

## Instagram Reels (SOCIAL-03)

7. **Login and account discovery (ASSUMED /me/accounts).** Use an Instagram Business/Creator account linked to a Facebook Page. `honeyclip post login instagram`.
   Expected: login succeeds and honeyclip finds your Instagram business account. Note any error about missing fields.
   Phase 31 (2026-12-18): handed-off - not yet run by user (handoff-live.cmd 24-7); see 31-UAT.md row 24-7
8. **Publish rules.** `honeyclip post clip.mp4 --to instagram` (private default).
   Expected: skipped with a message that Instagram has no private Reels. Then `honeyclip post clip.mp4 --to instagram --privacy public --yes`.
   Expected: Reel is published, honeyclip prints a permalink that opens it, and no error about `content_publishing_limit` fields (ASSUMED names). Delete the Reel afterwards.
   Phase 31 (2026-12-18): handed-off - not yet run by user (handoff-live.cmd 24-8); see 31-UAT.md row 24-8

## Scheduling and queue (SOCIAL-04)

9. **Queue.** `honeyclip post clip.mp4 --to tiktok --at "<5 min from now>"`, then `honeyclip post list`, then after the time `honeyclip post queue run`.
   Expected: the entry shows queued, `queue run` posts it once and marks it posted; running `queue run` again posts nothing. `honeyclip post queue cancel <id>` on another queued entry removes it. A time in the past is rejected.
   Phase 31 (2026-12-18): pass (2026-12-17) - real exe vs loopback mocks: queue, list, past time rejected, cancel, run-due posts once, re-run posts nothing; see 31-UAT.md row 24-9
10. **OS scheduler end to end.** Create a Windows Task Scheduler task (or a cron line on Linux/macOS) per README that runs `honeyclip post queue run` every 5 minutes. Queue a post 10 min out.
    Expected: the task posts it with no prompt and no console needed, a late run (PC asleep) still posts and reports how late it was.
   Phase 31 (2026-12-18): pass (2026-12-17) - Windows Task Scheduler task ran queue run every 5 min, posted late with 'late by 3m', task deleted; see 31-UAT.md row 24-10

## Windows HTTPS and regressions

11. **Clean machine HTTPS.** On a second Windows PC, or a folder with only `honeyclip.exe`, libgcc_s_seh-1, libwinpthread-1, libstdc++-6, libgomp-1, libdl, pcre64, `libssl-3-x64.dll`, `libcrypto-3-x64.dll`, `cacert.pem`, and Git/Nim not on PATH: run `honeyclip.exe post list`, then `honeyclip.exe post login youtube` (with client id/secret env vars set).
    Expected: honeyclip starts (no missing DLL dialog), `post list` works, and login reaches the Google consent page with no TLS or certificate error. Rename `cacert.pem` away: login now fails with the "CA certificate bundle not found: put cacert.pem beside honeyclip.exe" hint, while `post list` still works.
   Phase 31 (2026-12-18): pass (2026-12-17) - clean folder: starts, post list works, login reaches consent URL with no TLS/DLL error; without cacert.pem the friendly hint shows (cosmetic F-06 for voiceover); see 31-UAT.md row 24-11
12. **Phase 21-23 HTTPS features.** These were built without `-d:ssl` before. With a fresh `nimble make` binary run an ElevenLabs voice-over (or its voice list), a Gemini/Veo b-roll request, and a Piper voice download.
    Expected: each reaches its service over HTTPS and works (or fails only with an auth/quota message, not a TLS or DLL error).
   Phase 31 (2026-12-18): pass (2026-12-17) - ElevenLabs reached over HTTPS (HTTP 401 with fake key, no TLS error); Piper voice already present; Gemini covered by deferred 21-4; see 31-UAT.md row 24-12

## POSIX

13. **Token file mode.** On Linux/macOS, after a login: `stat -c %a ~/.config/honeyclip/social-tokens.json` (or the path in README).
    Expected: `600`. Also run `python tests/test_social.py` there: the POSIX skipped test now runs and passes.
   Phase 31 (2026-12-18): pass (2026-12-17) - Linux (WSL Ubuntu-24.04): token file mode 600, tests/test_social.py OK; see 31-UAT.md row 24-13

## Review judgement call

14. **Logout and revoke.** `honeyclip post logout youtube`.
    Expected: account removed, token revoked at Google (check myaccount.google.com permissions), no `.bak` or leftover token file in the config folder.
   Phase 31 (2026-12-18): handed-off - not yet run by user (handoff-live.cmd 24-14); see 31-UAT.md row 24-14

## Results

Record pass/fail and notes per item; report ASSUMED-item corrections (TikTok link format, Instagram field names, OAuth endpoints) so code and docs can be fixed.
