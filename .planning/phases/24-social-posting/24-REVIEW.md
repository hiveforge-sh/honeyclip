---
phase: 24-social-posting
reviewed: 2026-12-11T23:19:24Z
depth: standard
files_reviewed: 26
files_reviewed_list:
  - src/batch/runner.nim
  - src/batch/templates.nim
  - src/cli.nim
  - src/cmds/batch.nim
  - src/cmds/post.nim
  - src/config.nim
  - src/http_client.nim
  - src/main.nim
  - src/social/auth.nim
  - src/social/batchpost.nim
  - src/social/filelock.nim
  - src/social/instagram.nim
  - src/social/limits.nim
  - src/social/metadata.nim
  - src/social/oauth.nim
  - src/social/probe.nim
  - src/social/queuerun.nim
  - src/social/runner.nim
  - src/social/schedule.nim
  - src/social/store.nim
  - src/social/tiktok.nim
  - src/social/tokens.nim
  - src/social/transfer.nim
  - src/social/types.nim
  - src/social/youtube.nim
  - honeyclip.nimble
findings:
  critical: 2
  warning: 11
  info: 6
  total: 19
status: issues_found
---

# Phase 24: Code Review Report

**Reviewed:** 2026-12-11T23:19:24Z
**Depth:** standard
**Files Reviewed:** 26
**Status:** issues_found

## Summary

I reviewed all Phase 24 source changes (`git diff 4f75a359..HEAD`), checking them against D-01..D-19 and the security goals listed in the brief.

**What holds up:**
- Tokens only travel in headers or POST bodies.
- Error text goes through `redact()`.
- Upload and session URLs are allow-listed.
- `request()` uses `maxRedirects = 0`, so `Authorization` never follows a redirect.
- D-18 and D-19 are enforced in `buildPayload`.
- A non-TTY run refuses to post without `--yes`.

**Two blockers:**
1. **Windows TLS is broken.** The Windows build bundles the wrong OpenSSL DLLs and ships no CA bundle. Every `honeyclip post` verb fails on a clean machine, including `--dry-run`, `accounts` and `list`. It only works on this dev box because OpenSSL 1.1 DLLs and `cacert.pem` happen to be on `PATH` and in `System32`. I proved this by running the built exe with a minimal `PATH`.
2. **Queue writes race.** The queue file is read once at the start of a queue run and written back again and again. A concurrent `queue cancel` or `post --at` is lost, and a post the user cancelled still gets published.

**Verdicts on the six concerns in the brief:**

| # | Concern | Verdict |
|---|---------|---------|
| 1 | pending vs posted dedupe | **Partly confirmed (WR-01).** A crash mid-upload in `queue run` does NOT re-upload: the entry stays `uploading`, `dueEntries` only picks `queued`, and after 6 h it becomes `failed`, never re-queued. Re-running `honeyclip post` (runner.nim) is safe too: `planPosts` blocks on any log entry, `pending` included. The gap is in `queuerun`: its dedupe accepts only `posted`, and `findPosted` returns the first match. A second queue entry for the same clip, platform and account re-uploads after a `pending` outcome, and nothing stops duplicate queue entries from being created. |
| 2 | help-text placeholders | **Confirmed (WR-08).** |
| 3 | friendlyError DLL name | **Dismissed as stated; the real problem is worse (CR-01, IN-02).** The message names both DLLs, and the binary really does load `libssl-1_1-x64.dll`. But `nimble make` copies OpenSSL 3, which the binary never loads. |
| 4 | lock correctness | **Confirmed in part (WR-04, WR-05).** `releaseLock` runs in `finally` in both places. But the token lock's stale timeout (120 s) is shorter than the HTTP timeout (300 s). Breaking a stale lock is racy, and release removes a lock it no longer owns. Login and logout write the token file without the lock. A crashed queue run blocks the queue for 6 h while reporting exit 0. |
| 5 | flattenPostSubtables | **Dismissed.** With no `[post.*]` header, `inlines.len == 0` and the original text is returned byte for byte (templates.nim, `if inlines.len == 0: return text`). Templates without a `[post]` section load exactly as before. |
| 6 | redirects / Authorization | **Dismissed for Authorization.** `request()` builds a fresh client with `maxRedirects = 0`. A 308 is handled as resume-incomplete, and any other 3xx falls through to `httpError`. Session URLs are allow-listed before any `Authorization` header is attached. **One related gap (WR-11):** the OAuth token POSTs use `http.post`, which follows redirects. Nim 2.2 strips `Authorization` on a cross-host redirect, but it re-sends the body (`refresh_token`, `client_secret`) on a 307/308. |

## Narrative Findings (AI reviewer)

## Critical Issues

### CR-01: Windows build loads OpenSSL 1.1 names but bundles OpenSSL 3 and no CA bundle, so every `post` verb fails on a clean machine

**File:** `honeyclip.nimble:30, 56-87`; `src/cmds/post.nim:287`; README "Social posting > Requirements"

**Issue:** `flags &= "-d:ssl "` is added without `-d:sslVersion`. In Nim 2.2.2 on Windows x64, `lib/wrappers/openssl.nim:78-79` then resolves the libraries as:
- `DLLSSLName = "(libssl-1_1-x64|ssleay64|libssl64).dll"`
- `DLLUtilName = "(libcrypto-1_1-x64|libeay64).dll"`

`copyOpenSslDlls()` copies `libssl-3-x64.dll` and `libcrypto-3-x64.dll`, which never match that pattern. The README says the same wrong thing ("honeyclip loads OpenSSL 3").

Evidence: `strings honeyclip.exe` shows only `libssl-1_1-x64.dll`, `libcrypto-1_1-x64.dll` and `Could not load SSL using (libssl-1_1-x64|ssleay64|libssl64).dll`. No `-3-` name appears anywhere. The exe works on this machine only because:
- `C:\Windows\System32` contains `libssl-1_1-x64.dll` and `libcrypto-1_1-x64.dll` (installed by some other app);
- `~/.choosenim/toolchains/nim-2.2.2/bin` is on `PATH` and holds the 1.1 DLLs and `cacert.pem`.

There is a second gap. On Windows, `std/ssl_certs` looks for `cacert.pem` beside the exe and then in each `PATH` directory, and nothing ships it. I ran the built exe with `PATH` reduced to System32 plus a folder holding only `pcre64.dll`:

```
$ honeyclip.exe post accounts
Error! post failed: No SSL/TLS CA certificates found.
```

`post.run` creates `newRealHttpClient` before dispatching any verb, so `post --dry-run`, `post list`, `post accounts` and `post queue cancel` all fail the same way, even though none of them needs the network (see WR-10). On a clean Windows machine the whole feature is unusable, and so is the Task Scheduler queue run (D-06), which runs with its own environment.

**Fix:**
```nim
# honeyclip.nimble
flags &= "-d:ssl "
when defined(windows):
  flags &= "-d:sslVersion=3-x64 "   # -> libssl-3-x64.dll / libcrypto-3-x64.dll
```
Also copy a CA bundle beside the exe in `copyOpenSslDlls()`, for example Git for Windows' `mingw64/etc/ssl/certs/ca-bundle.crt` copied as `cacert.pem`, or `HONEYCLIP_CA_BUNDLE`. Then fix the README text, and add an E2E check that runs the exe with a stripped `PATH`.

### CR-02: Queue run overwrites concurrent `queue cancel` / `post --at` writes, so cancelled posts are still published and new ones are lost

**File:** `src/social/queuerun.nim:18-92`; `src/social/store.nim:151-176`

**Issue:** `runQueueLocked` loads the queue once (`var q = loadQueue(d.dataDir)`), works through the due entries from that in-memory copy, and calls `saveQueue(d.dataDir, q)` with the whole stale copy after every entry. Neither `enqueuePost` nor `cancelQueued` takes the queue lock (`queue-run.lock.d`), so they write the file while a run is in progress. Uploads take minutes, so the window is wide:
- `honeyclip post queue cancel <id>` on an entry that is due later in the same run: cancel writes `cancelled`, but the run still holds `queued` in memory. It posts the clip, then saves its copy, which also erases the `cancelled` state. Something the user explicitly cancelled gets published (against D-14 and D-15).
- `honeyclip post clip --to tiktok --at ...` during a run: the new entry is overwritten by the next `saveQueue`, and the scheduled post silently disappears.

`atomicWrite` also uses a fixed `path & ".tmp"`, so two writers can collide on the temp file.

**Fix:** Serialise every queue mutation through one lock, and re-read the queue before acting on each entry:
```nim
proc withQueueLock[T](dir: string, body: proc(): T): T =
  let lock = queueLockPath(dir)
  if not acquireLock(lock, lockStaleSec, waitMs = 30_000): raise newException(IOError, "queue is busy")
  try: body() finally: releaseLock(lock)
```
`enqueuePost` and `cancelQueued` should take the lock. In `runQueueLocked`, reload the queue before each entry, skip any entry whose state is no longer `queued`, update only that entry by id, and save. A better option is a short "queue file" lock, separate from the long "queue run" lock, so cancel and enqueue never have to wait for a whole run.

## Warnings

### WR-01: Queue dedupe ignores `pending` log entries, so duplicate queue entries can double-post (concern 1)

**File:** `src/social/queuerun.nim:57-65`; `src/social/store.nim:80-85`; `src/social/runner.nim:93-100`

**Issue:** `planPosts` treats any log entry as already posted (`dup.found and not o.force`). `runQueueLocked` only skips when `dup.entry.state == "posted"`. A `pending` entry means `onPostId` fired, so the platform has the upload. Examples:
- TikTok `publish_id` after the chunk upload, followed by a failed status fetch;
- the process dying after `onPostId` but before the final `recordPosted`.

In those cases a second queue entry for the same hash, platform and account uploads again. Nothing prevents that second entry: `planPosts` checks the post log, never the queue, so running `post clip --to tiktok --at ...` twice creates two entries. `findPosted` also returns the *first* matching entry. After a `--force` repost, an old `pending` entry hides a newer `posted` one.

A crash in the middle of an upload does not cause a duplicate on its own. The entry stays `uploading`, is never picked up again, and turns `failed` after 6 h. A re-run of `honeyclip post` is also blocked by the `pending` entry.

**Fix:** In `runQueueLocked`, treat any log entry (`posted` or `pending`) as a duplicate, matching `planPosts`. In `planPosts` / `enqueuePost`, refuse to enqueue when a `queued` or `uploading` entry with the same `fileHash`, platform and account already exists (unless `--force`). Make `findPosted` prefer a `posted` entry over a `pending` one.

### WR-02: `--force` is silently ignored for scheduled (queued) posts

**File:** `src/social/runner.nim:93-103`; `src/social/queuerun.nim:57-65`; `src/social/store.nim:12-17`

**Issue:** `post clip --to tiktok --at X --force` passes the planning dedupe and enqueues. `QueueEntry` has no `force` field, though, so at run time the post-log check marks the entry `posted` with the old link ("already posted ..., not uploading again"). The repost the user forced never happens, and the queue reports it as posted.

**Fix:** Add `force*: bool` to `QueueEntry` (persisted in JSON), set it from `o.force` in `runPost`, and skip the post-log dedupe in `runQueueLocked` when it is set.

### WR-03: A transient TikTok status-fetch error reports failure for a video that TikTok accepted

**File:** `src/social/tiktok.nim:196-209`

**Issue:** After every chunk is uploaded and `onPostId(publishId)` has fired, a single non-OK `status/fetch` reply returns `ok: false` with no retry. TikTok will still publish the video. Examples: an HTTP 5xx/429, a 200 body carrying a transient error code, or an exception, which reaches the outer `except` and also drops `postId`. Then:
- the user is told it failed;
- the queue marks it `failed`;
- the `pending` log entry makes later manual posts say "already posted (<publish_id>)", showing a publish id instead of a link.

A user who believes the failure and passes `--force` gets a duplicate.

**Fix:** Treat retriable status codes and network exceptions in the poll loop the way the chunk loop does: back off and keep polling until `pollTimeoutSec`. When polling cannot finish, return `ok: true, pendingLink: true` with a note ("upload accepted; status unknown"), not a failure.

### WR-04: Token-store writes race; the lock times out before the refresh can; stale-lock break and release are unsafe (concern 4)

**File:** `src/social/auth.nim:174-199, 231-237`; `src/cmds/post.nim:241-255`; `src/social/filelock.nim:17-44`

**Issue:**
- **Login and logout skip the lock.** `finishLogin` and `runLogout` load, modify and save `social-tokens.json` without `path & ".lock.d"`. A login that overlaps a scheduled queue run refreshing TikTok can write back a copy read before the refresh. TikTok rotates refresh tokens, so the rotated token is lost and the TikTok account needs a new login.
- **Stale timeout is shorter than the refresh.** `ensureAccessToken` treats the lock as stale after 120 s. The refresh request runs on a client with `timeoutMs = 300_000`, so a slow refresh lets a second process break the lock and refresh with the same refresh token. The first process then saves its own record over the second's.
- **Breaking a stale lock is a check-then-act race.** Process A and process B both see the lock as stale. A removes it, recreates it and writes `owner`. B's `removeDir` then deletes A's fresh lock, and both believe they hold it.
- **Release ignores ownership.** `releaseLock` removes the directory without checking `owner`, so a process whose lock was broken deletes the next holder's lock.

**Fix:**
- Wrap every token-store load-modify-save (login, logout, refresh) in the same lock.
- Set the stale timeout above the worst-case request time, e.g. `staleSec = 2 * timeoutMs/1000 + 30`, or give the refresh its own short timeout.
- Break a stale lock by renaming it to a unique name and then deleting the renamed copy.
- Write a random nonce into `owner`, and have `releaseLock` remove the directory only if `owner` still holds that nonce.

### WR-05: A crashed queue run blocks the queue for 6 hours, and later runs exit 0

**File:** `src/social/queuerun.nim:8, 94-99`; `src/social/filelock.nim:5-14`

**Issue:** `lockStaleSec = 21600`. If a queue run is killed (PC sleep, Task Scheduler stop, crash), `queue-run.lock.d` stays behind. Every scheduled run for the next 6 hours prints "another queue run is in progress" and returns **0**, so Task Scheduler reports success while TikTok and Instagram posts pile up late. The `owner` file already records the PID, but nothing checks whether that process is still alive.

**Fix:** In `acquireLock`, treat the lock as stale when the recorded PID is no longer running (`OpenProcess`/`GetExitCodeProcess` on Windows, `kill(pid, 0)` on POSIX), and keep the age check as a backstop. Return a non-zero code (or at least print a warning to stderr) when the lock is busy for longer than one poll interval.

### WR-06: Logout leaves the removed account's tokens on disk in `social-tokens.json.bak`

**File:** `src/social/tokens.nim:36-50`; `src/cmds/post.nim:249-254`

**Issue:** `writeSecretFileAtomic` copies the *previous* file to `.bak` before every save. After `post logout`, `.bak` holds the pre-logout store, including the refresh token of the account just removed. If revoking failed (the "could not revoke" note), that token is still valid and still on disk, which defeats the purpose of logging out (D-03, D-04). Every refresh also leaves the old refresh token in `.bak`.

On POSIX, `copyFile(path, bak)` creates a new `.bak` with umask permissions (typically 0644). The file is world-readable until `hardenOwnerOnly(bak)` runs.

**Fix:** Delete `.bak` after the `moveFile` succeeds; the atomic rename already protects against torn writes. At minimum, remove `.bak` in `runLogout`. If a backup is kept, create it as an empty file, harden it, and only then write the content, the same way `.tmp` is handled.

### WR-07: A broken config.toml is silently ignored, which moves the post log and queue and turns off dedupe

**File:** `src/config.nim` (`safeConfig`, `resolvePostDataDir`, `resolveSocialClient`)

**Issue:** `safeConfig` swallows every parse error and returns a default config. A user who set `[post] dataDir` and then makes a typo in `config.toml` silently switches to `%LOCALAPPDATA%\honeyclip\post`:
- the post log there is empty, so "already posted" no longer matches and clips are posted again;
- `queue run` reads an empty queue, so the real queue is never processed;
- login reports "missing client credentials" when the actual problem is a config syntax error.

**Fix:** Let `loadConfig` errors propagate. Turn them into one clean `Error! cannot read config.toml: <reason>` line, at least for `resolvePostDataDir` and `resolveSocialClient`. If a fallback is kept, print a warning to stderr every time.

### WR-08: `post --help` documents `{hook}` / `{transcript}` / `{chapter}` / `{video_title}`, but only `${HOOK}`-style placeholders work (concern 2)

**File:** `src/cmds/post.nim:37-40`; `src/social/metadata.nim:45-74`

**Issue:** `renderText` only recognises `${NAME}`. A user who follows the help text and writes `--title "{hook}"` gets the literal `{hook}` posted publicly. There is no warning, because the text contains no `${`. That breaks D-10 ("never posts the literal"). The README (lines 645-671) correctly uses `${HOOK}`, so the help text contradicts it.

**Fix:**
```
  --clips-json FILE       honeyclip clips output (for ${HOOK} / ${TRANSCRIPT})
  --chapters-json FILE    honeyclip chapters output (for ${CHAPTER})
  --video-title TEXT      Source video title for the ${VIDEO_TITLE} placeholder
```
Also consider having `renderText` warn when it sees a bare `{HOOK}`/`{hook}`-style token that matches a known name.

### WR-09: The batch posting confirmation does not show privacy, public platforms or payloads before consent

**File:** `src/social/batchpost.nim:36-59`

**Issue:** `runBatchPosts` asks one y/n with a summary that lists only the clip paths and platform names. The per-clip plans, with titles, captions, privacy, skips and the "Public:" line that `runPost` builds, are printed only *after* consent, because every `PostOptions` carries `yes: true`. With `[post] privacy = "public"` in the template, the user approves public posts of N clips without seeing that they will be public (against D-15: "a real post asks y/n" after showing what will happen).

**Fix:** Before calling `confirmPost`, run `planPosts` for each option and print `formatPlan(..., dryRun = false)`, or at least a "Public: ..." line and the skip reasons. Then post with `yes = true`.

### WR-10: Local-only verbs (`--dry-run`, `list`, `accounts`, `queue cancel`) build a TLS client and fail without TLS setup

**File:** `src/cmds/post.nim:286-306`

**Issue:** `newRealHttpClient` is called before the verb is dispatched. On Windows, creating the client builds the default SSL context, which loads OpenSSL and scans for CA certificates. Without them, commands that never touch the network fail ("No SSL/TLS CA certificates found" was observed for `post accounts`). D-15 promises that `--dry-run` makes no network call, yet it still needs a working TLS stack.

**Fix:** Create the HTTP client lazily, only for `pvPost` without `--dry-run`, `pvLogin`, `pvLogout` and `pvQueueRun`. Give `defaultDeps` a client factory instead of a client.

### WR-11: OAuth token requests follow redirects, and Nim re-sends the body (refresh token, client secret) on 307/308

**File:** `src/social/auth.nim:52-60, 138-145`; `src/http_client.nim` (`RealHttpClient.post` uses `c.inner`, `maxRedirects` default 5)

**Issue:** `postForm` and `revokeToken` use `http.post`, which runs on the shared `HttpClient` with the default `maxRedirects = 5`. Nim 2.2's `httpclient.nim:1191-1231` keeps the method and body on 307/308 and strips only `Authorization` on a cross-host redirect. A redirect from the token endpoint, or from an `HONEYCLIP_*_AUTH_URL` override, would forward `refresh_token`, `client_secret`, `code` and `code_verifier` to whatever host is in `Location`, including plain `http`. That contradicts the stated goal that secrets go only to known endpoints.

**Fix:** Send the token, refresh and revoke POSTs through `http.request("POST", url, body, @[("Content-Type", formType)])`, which never follows redirects. Treat any 3xx as an error.

## Info

### IN-01: Unused imports

**File:** `src/social/probe.nim:4` (`../av`); `src/cmds/post.nim:7` (`dynlib`), `src/cmds/post.nim:13` (`schedule`)

**Issue:** `nim check` reports `imported and not used` for all three. `LibraryError` comes from `system`, so `dynlib` isn't needed.

**Fix:** Remove them.

### IN-02: friendlyError matches a message users won't see, and its wording contradicts the README (concern 3)

**File:** `src/cmds/post.nim:79-89`

**Issue:** The message mentions `libssl-3-x64.dll (or libssl-1_1-x64.dll)`. Only the 1.1 name is actually loaded (CR-01), and the README says OpenSSL 3. On a machine without a CA bundle, the real error is `No SSL/TLS CA certificates found.`, which is not mapped, so the user gets no hint.

**Fix:** After fixing CR-01, name only the DLLs the build really loads. Also map "No SSL/TLS CA certificates found" to an actionable line (where to put `cacert.pem`).

### IN-03: `due` shadows the loop's sequence in `runQueueLocked`

**File:** `src/social/queuerun.nim:21, 28`

**Issue:** `let due = parseRfc3339(e.dueAt)` shadows `let due = dueEntries(...)` inside the loop body. It is correct today, but it is easy to break when editing.

**Fix:** Rename it to `dueAt`.

### IN-04: An env token override records the account as `"env"` in the post log and the queue

**File:** `src/social/runner.nim:291-292`; `src/social/auth.nim:152-154`

**Issue:** With `HONEYCLIP_TIKTOK_TOKEN` set, plans, log entries and queue entries use account `"env"`. That has two effects:
- dedupe does not match earlier posts made through the stored account for the same channel;
- a queued entry fails with "no TikTok account 'env'" if the Task Scheduler environment lacks the variable.

**Fix:** Document this, or resolve the real channel or open_id for the dedupe key.

### IN-05: A failure inside `onPostId` turns a successful upload into a reported failure with no log entry

**File:** `src/social/youtube.nim:149`; `src/social/instagram.nim:222`; `src/social/runner.nim:163-166`

**Issue:** `recordPosted` (disk full, corrupt log, sharing violation) runs inside the uploader's `try`. If it raises, the uploader returns `ok: false`, even though the video exists, and nothing is logged. A re-run then posts a duplicate. The same applies when the process dies during the final YouTube chunk response: no session URL is persisted, so it cannot resume.

**Fix:** Catch errors inside the `onPostId` closure and report them as a warning on a successful outcome. Optionally, persist the resumable session URL so the upload can resume.

### IN-06: Instagram resume does not handle "the server already has every byte"

**File:** `src/social/instagram.nim:186-189`

**Issue:** After a network error, the offset only advances when `st.bytes < total`. If the last POST actually completed but its response was lost, the loop re-sends from the old offset, and Instagram may reject the upload with a non-retriable status. Separately, in batch mode `clipIndex` counts only *successful* outputs (batchpost.nim:27-30), so `${CLIP_INDEX}` shifts when an earlier file fails.

**Fix:** When `st.bytes >= total`, break out of the upload loop and go straight to the status poll. Use the input's position in the batch for `clipIndex`.

---

_Reviewed: 2026-12-11T23:19:24Z_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
