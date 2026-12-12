---
phase: 24-social-posting
fixed_at: 2026-12-11T17:40:00-07:00
review_path: .planning/phases/24-social-posting/24-REVIEW.md
iteration: 1
findings_in_scope: 13
fixed: 13
skipped: 0
status: all_fixed
---

# Phase 24: Code Review Fix Report

**Fixed at:** 2026-12-11
**Source review:** .planning/phases/24-social-posting/24-REVIEW.md
**Iteration:** 1

**Summary:**
- Findings in scope: 13 (CR-01, CR-02, WR-01..WR-11; Info items IN-01..IN-06 were out of scope)
- Fixed: 13
- Skipped: 0

Info items folded in where they touched the same code: IN-02 (friendlyError now names only the OpenSSL 3 pair and maps "No SSL/TLS CA certificates found") and IN-03 (`due` shadowing renamed to `dueAt` while rewriting `runQueueLocked`). IN-01, IN-04, IN-05 and IN-06 were not touched.

## Fixed Issues

### CR-01: Windows build loads OpenSSL 1.1 names but bundles OpenSSL 3 and no CA bundle

**Files modified:** `honeyclip.nimble`, `.gitignore`, `README.md`, `src/cmds/post.nim`, `src/social/transfer.nim`, `src/social/runner.nim`, `tests/social/t_post_cli.nim`, `tests/social/t_runner.nim`, `tests/social_e2e/test_e2e_runtime.py` (new)
**Commits:** 2906160e, 5b910628, 1f8fe1a7
**Applied fix:**
- On Windows, `flags` now include `-d:sslVersion=3-x64`. That covers the `make` and `test` tasks, and the cross-compile `windows` task adds it explicitly. The binary loads `libssl-3-x64.dll` / `libcrypto-3-x64.dll`, which are the DLLs `copyOpenSslDlls()` bundles.
- A new `copyCaBundle()` runs after `copyOpenSslDlls()` in `nimble make`. It copies a CA bundle beside the exe as `cacert.pem`. Search order: `HONEYCLIP_CA_BUNDLE`, then `HONEYCLIP_OPENSSL_DIR`, then Git for Windows' `<Git>\mingw64\etc\ssl\certs\ca-bundle.crt` (that path exists on this machine). Nim's `std/ssl_certs` looks for `getAppDir()/cacert.pem` first on Windows, so the copied file is found. Both copies skip a file that is already identical, so a DLL held open by a running binary no longer fails the task (this happened once during the work).
- `cacert.pem` added to `.gitignore`; `*.dll` was already ignored.
- `friendlyError` moved to `social/transfer` and is re-exported by `cmds/post`:
  - It names only the OpenSSL 3 pair.
  - It maps "No SSL/TLS CA certificates found" to a `cacert.pem` hint.
  - `publishOne` now applies it to per-platform failure messages too, so queue runs and uploads show the hint instead of the raw error.
- README "Requirements" and "Troubleshooting" now describe `-d:sslVersion=3-x64`, the OpenSSL 3 DLL pair, `cacert.pem` and its search order, and note that local-only verbs need no TLS.
- **Verification:**
  - `strings honeyclip.exe` shows only `libssl-3-x64.dll` and `libcrypto-3-x64.dll`; no `1_1` name remains.
  - I copied `honeyclip.exe`, libgcc_s_seh-1/libwinpthread-1/libstdc++-6/libgomp-1/libdl, pcre64, the two OpenSSL 3 DLLs and `cacert.pem` into a scratch folder. With `PATH=/c/Windows` and temp `APPDATA`/`LOCALAPPDATA`/`HONEYCLIP_POST_DIR`:
    - `post list` and `post accounts` exit 0;
    - with `cacert.pem` removed, `post list`, `post accounts` and `post queue cancel` still work;
    - a TikTok post against a closed loopback `https://127.0.0.1:9` reports `CA certificate bundle not found: put cacert.pem beside honeyclip.exe ...`;
    - with `cacert.pem` restored, the same post gets as far as "connection refused".
  - System32 only holds 1.1 DLLs, so these runs used the bundled OpenSSL 3. The new E2E `test_e2e_runtime.py` automates these checks.

### CR-02: Queue run overwrites concurrent `queue cancel` / `post --at` writes

**Files modified:** `src/social/store.nim`, `src/social/queuerun.nim`, `tests/social/t_queuerun.nim`
**Commit:** 75966bd3
**Applied fix:**
- Every load-modify-save of `post-queue.json` now goes through `updateQueue`, under a short queue *file* lock (`queue.lock.d`). This lock is separate from the long `queue-run.lock.d`, so cancel and enqueue never wait for a whole run.
- `enqueuePost` and `cancelQueued` take that lock. They wait up to 10 s (`fileLockWaitMs`) and then raise a clear "post-queue.json is busy ... try again" error.
- `recordPosted` takes a matching post-log lock, and `atomicWrite` now uses a unique temp name.
- `runQueueLocked` no longer keeps the queue in memory across uploads:
  - It collects the due ids first.
  - For each entry it re-reads the queue and claims the entry with a locked update that only succeeds while the entry is still `queued`. The claim moves it to `uploading`, `failed` or `posted`.
  - After the upload it writes the result back to that entry by id.
  - So a cancel during a run keeps that entry from posting, and a `post --at` during a run is kept.
- Tests cover: a cancel during the run, an enqueue during the run, a busy queue file, and no temp files or locks left behind.

### WR-01: Queue dedupe ignores `pending` log entries
### WR-02: `--force` is silently ignored for scheduled (queued) posts

**Files modified:** `src/social/store.nim`, `src/social/queuerun.nim`, `src/social/runner.nim`, `tests/social/t_store.nim`, `tests/social/t_queuerun.nim`, `tests/social/t_runner.nim`, `tests/social_e2e/test_e2e_queue.py`
**Commits:** 002683be, e87a64de (E2E)
**Applied fix:** These two share one mechanism (the persisted `force` flag), so they went into one commit.
- `queue run` treats any post-log entry for the same hash, platform and account as a duplicate.
  - A `pending` entry means the post id was issued but never confirmed. It is not re-uploaded. The queue entry becomes `skipped` with a note naming the post id: "check the platform, then queue it again with --force if it did not post". `post list` shows that note.
- `findPosted` prefers a `posted` entry over a `pending` one.
- `planPosts` skips a scheduled post whose clip is already `queued` or `uploading` for that platform and account ("already queued (id ...); use --force to queue it again"). `enqueuePost` also refuses such a duplicate under the queue lock.
- `QueueEntry.force` is persisted and set from `--force`. A forced entry skips the post-log dedupe at run time and may be queued again.
- Existing store fixtures that queued two entries for one clip now use distinct hashes.

### WR-03: A transient TikTok status-fetch error reports failure for a video TikTok accepted

**Files modified:** `src/social/tiktok.nim`, `tests/social/t_tiktok.nim`
**Commit:** 5cd81690
**Applied fix:**
- After `onPostId(publish_id)`, the status poll treats these as transient: HTTP 429/5xx, the TikTok codes `rate_limit_exceeded`/`internal_error`, and network exceptions. It backs off (unscaled, capped at 30 s, counted toward `pollTimeoutSec`) and keeps polling.
- When polling cannot finish (timeout or a non-retriable error), the result is `ok: true, pendingLink: true`. It keeps the publish id and adds the note "upload accepted; status unknown (...); check the TikTok app before posting again".
- Only an explicit `FAILED` status is a failure.
- **Status: fixed, needs human verification.** This is a judgement call about state handling: a non-retriable status error now counts as "accepted, status unknown" rather than a failure.

### WR-04: Token-store writes race; lock times out before the refresh; unsafe stale break and release

**Files modified:** `src/social/filelock.nim`, `src/social/auth.nim`, `src/cmds/post.nim`, `tests/social/t_filelock.nim`, `tests/social/t_auth.nim`, `tests/social/t_post_cli.nim`
**Commit:** 1f927750
**Applied fix:**
- `filelock` changes:
  - The owner file now holds `<time> <pid> <random nonce>`.
  - A stale lock is broken by renaming it to a unique name and checking that the renamed lock is the one that was judged stale. If not, it is put back.
  - `releaseLock` only removes a lock whose nonce still belongs to this process.
- `auth` changes:
  - `tokenLockStaleSec = 2 * 300 + 30 = 630` s, which exceeds the 300 s HTTP timeout of the client `post` builds.
  - The new `withTokenLock` wraps every load-modify-save of `social-tokens.json`. `finishLogin` and `runLogout` now re-read and save under it.
  - `runLogout` revokes outside the lock and is now exported with a `storePath` parameter for tests.
- One existing test needed a change: the "lock contention" test used pid 1, which does not exist on Windows. It now uses the test's own (live) pid.

### WR-05: A crashed queue run blocks the queue for 6 hours, and later runs exit 0

**Files modified:** `src/social/filelock.nim` (pid check, in commit 1f927750), `src/social/queuerun.nim`, `tests/social/t_queuerun.nim`, `tests/social_e2e/test_e2e_queue.py`
**Commits:** 7e4af4e2, e87a64de (E2E)
**Applied fix:**
- `acquireLock` breaks a lock right away when the recorded pid is no longer running. On Windows this uses `OpenProcess`/`GetExitCodeProcess`; on POSIX, `kill(pid, 0)`. The 6 h age check stays as a backstop.
- A busy queue-run lock is reported with its pid and age. A live run that has held it for over an hour makes `queue run` exit 1 with an `Error!` line.
- The E2E lock test now holds the lock with a live pid. A new E2E test shows that a dead pid's lock is broken.

### WR-06: Logout leaves the removed account's tokens on disk in `social-tokens.json.bak`

**Files modified:** `src/social/tokens.nim`, `tests/social/t_tokens.nim`, `tests/social/t_auth.nim`, `tests/social/t_post_cli.nim`
**Commit:** e6a45e94
**Applied fix:**
- `writeSecretFileAtomic` no longer makes a `.bak`. The hardened temp file plus rename already protects against torn writes.
- A `.bak` or fixed-name `.tmp` left by older versions is deleted on the next save, and the temp name is now unique.
- New test: after a logout whose revoke failed, no file in the config folder holds the removed account's tokens.

### WR-07: A broken config.toml is silently ignored

**Files modified:** `src/config.nim`, `src/cmds/batch.nim`, `tests/social/t_config_social.nim`
**Commit:** 6e871d94
**Applied fix:**
- New `loadConfigStrict` raises `ConfigError` ("cannot read config.toml: <reason>", with the full path stripped).
- The social resolvers use it: post data dir, client credentials, redirect, Instagram API version and YouTube category. A typo in `config.toml` now stops posting with one `Error!` line. Before, the post log and queue silently moved to the default folder.
- Env values still win without reading the file. `resolveSocialClient` only reads the file when a field is missing from the environment.
- `batch --post` exits 1 with the same message.
- Non-social `loadConfig` callers are unchanged: they still warn and fall back.

### WR-08: `post --help` documents `{hook}`-style placeholders

**Files modified:** `src/cmds/post.nim`, `src/social/metadata.nim`, `tests/social/t_post_cli.nim`, `tests/social/t_metadata.nim`
**Commit:** cc7f05bc
**Applied fix:**
- The help text now uses `${HOOK}`, `${TRANSCRIPT}`, `${CHAPTER}` and `${VIDEO_TITLE}` and lists every placeholder.
- `renderText` warns about a bare brace token that matches a placeholder name in any case (for example `{hook}`) and names the correct spelling. The text itself is left as typed. The warning shows in the plan and in `--dry-run`.

### WR-09: Batch posting confirmation hides privacy, public platforms and payloads

**Files modified:** `src/social/batchpost.nim`, `src/social/runner.nim`, `tests/social/t_batchpost.nim`
**Commit:** 54524436
**Applied fix:**
- Before the single y/n, `runBatchPosts` plans each clip and shows its plan: title, caption, tags, privacy, timing and skip reasons.
- It then shows `Public: <clip> -> <platform>, ...` or `Nothing will be public.`.
- The prompt is skipped when every post is skipped.
- `becomesPublic()` is shared with `runPost`.

### WR-10: Local-only verbs build a TLS client and fail without TLS setup

**Files modified:** `src/http_client.nim`, `src/cmds/post.nim`, `src/cmds/batch.nim`, `tests/social/t_http_request.nim`
**Commit:** fc27e36d
**Applied fix:**
- New `LazyHttpClient` defers creating the `RealHttpClient`, and with it the TLS context, until the first request.
- `post` and the `batch --post` path use it. As a result, `--dry-run`, `list`, `accounts` and `queue cancel` work without OpenSSL or CA certificates; the stripped-PATH runs under CR-01 confirm this.

### WR-11: OAuth token requests follow redirects and re-send the body on 307/308

**Files modified:** `src/social/auth.nim`, `tests/social/t_auth.nim`
**Commit:** 759c851f
**Applied fix:**
- `postForm` (exchange, refresh, Instagram long-lived) and `revokeToken` now call `http.request("POST", ...)`, which uses `maxRedirects = 0`, with an explicit form Content-Type.
- A 3xx is returned as an error status ("token request failed (HTTP 307)"); for revoke it counts as failure. The secrets are never sent to the `Location` host.
- Tests check that a 307 or 308 is sent exactly once and that no request reaches the redirect host.

## Test results (after all fixes, rebuilt honeyclip.exe)

- `tests/social/t_*.nim`: 262 passed, 0 failed across 20 files (baseline before fixes: 218).
- `tests/unit_broll.nim` 62, `tests/unit_audio.nim` 108, `tests/unit_voice.nim` 169 and `tests/unit.nim` 410 passed, 0 failed.
- `python tests/test_social.py`: 42 ran, OK. 1 skipped: a POSIX-only file-mode test.
- `python tests/test_voice.py`: 33 ran, OK.
- `python tests/test_audio.py`: 21 ran, OK.
- `python tests/test.py` was not run because PyAV is not installed.

---

_Fixed: 2026-12-11_
_Fixer: Claude (gsd-code-fixer)_
_Iteration: 1_
