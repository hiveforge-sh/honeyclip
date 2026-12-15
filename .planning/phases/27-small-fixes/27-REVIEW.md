---
phase: 27-small-fixes
reviewed: 2026-12-15T00:00:00Z
depth: standard
files_reviewed: 6
files_reviewed_list:
  - src/broll/comfyurl.nim
  - src/cmds/broll.nim
  - tests/unit_broll.nim
  - tests/test_broll.py
  - tests/unit.nim
  - README.md
findings:
  critical: 0
  warning: 3
  info: 6
  total: 9
status: issues_found
---

# Phase 27: Code Review Report

**Reviewed:** 2026-12-15
**Depth:** standard
**Files Reviewed:** 6 (plus context: src/http_client.nim, src/broll/provider.nim, src/broll/comfyui.nim, src/config.nim, src/log.nim, Nim 2.2.2 std/uri `parseAuthority`)
**Status:** issues_found

## Summary

Diff reviewed against `86035e3a`. I found no blockers. The core requirements hold up when traced.

- **Bypass strings.** `isAllowedBaseUrl` and `checkComfyUrl` both use `std/uri.parseUri`, and so does `std/httpclient` when it connects. The host that is validated is therefore the host that is dialled. I traced the Nim 2.2.2 `parseAuthority` with `http://127.0.0.1@evil.com`, `http://127.0.0.1:8188@evil.com`, `http://localhost.evil.com`, `http://[::]1` (parses to `::1`, and httpclient also dials `::1`), `http://local[]host` (likewise `localhost`) and `http://:pw@host`. None of them yields a validated host that differs from the host httpclient dials. Every suffix the code appends (`/system_stats`, `/prompt`, `/history/..`, `/view?..`) starts with `/`, so appending one cannot move the authority.
- **Userinfo.** It is rejected on both paths (`username`/`password` non-empty). `http://:@host` is accepted, but it carries no credentials.
- **Opt-in scope.** `comfyInsecureOptIn` and `checkComfyUrl` are referenced only from `src/cmds/broll.nim`. `isAllowedBaseUrl` is unchanged, and the unit test asserts that the env var does not widen it.
- **Gate placement.** The URL comes from the flag, otherwise from `resolveComfyUrl()` (env, then config, then the default). That happens in `main` before `newRealHttpClient()` and `resolveProvider` (which owns the only probe, `isComfyReachable`). The gate covers `auto`, `""` and `comfyui`, the same set `resolveProvider` matches through `toLowerAscii`.
- **`-q` and faces.** `analyzeEngagement(..., useFaceDetection = brollUsesFaces(a))` depends only on `--no-faces`.
- **buffer_pool removal.** It is clean. The only remaining references are in a stale `.claude/worktrees/` copy and in build artifacts.

The remaining problems:
- the policy validates only the first URL, and HTTP redirects are still followed;
- a base URL that carries a query or fragment passes the gate and then produces broken endpoints;
- an E2E fixture address may hang on macOS.

## Warnings

### WR-01: URL policy can be bypassed by HTTP redirects (httpclient follows up to 5)

**File:** `src/cmds/broll.nim:186-200`, with `src/http_client.nim:73-75` (unchanged)
**Issue:** `checkComfyUrl` validates only the configured base URL. `newRealHttpClient` calls `newHttpClient(timeout = ...)` with the default `maxRedirects = 5`. A server that passes the strict policy (any `https://` host, or something else listening on loopback) can answer `/system_stats`, `/history/...` or `/view` with a 3xx to `http://192.168.x.x/...` or any other internal plain-http URL. That fetch goes ahead with no opt-in and no "unencrypted" warning. This contradicts the README line "Anything else exits with code 2 before honeyclip contacts it" and weakens the SSRF fix (FIX-03). The same applies to the social/OAuth callers of `isAllowedBaseUrl`.
**Fix:** Disable redirects in the real client, or re-validate each hop.
```nim
proc newRealHttpClient*(timeoutMs: int = 30_000): RealHttpClient =
  result = RealHttpClient(inner: newHttpClient(timeout = timeoutMs, maxRedirects = 0),
                          timeoutMs: timeoutMs)
```
If some caller needs redirects, follow them manually and run `isAllowedBaseUrl` or `checkComfyUrl` on each `Location`. At minimum, change the README to say that only the configured URL is checked.

### WR-02: Base URLs with a query, fragment or trailing slash pass the gate and then hit the wrong endpoints

**File:** `src/broll/comfyurl.nim:23-35`; the concatenation is in `src/broll/comfyui.nim:24,53,65,81`
**Issue:** The policy accepts any path, query or fragment, but every caller builds endpoints by string concatenation (`baseUrl & "/system_stats"`).
- `http://127.0.0.1:8188#x` and `http://127.0.0.1:8188?t=1` produce `...#x/system_stats` and `...?t=1/system_stats`. Both requests go to `/`, which ComfyUI answers with 200 (its index page). `auto` therefore reports ComfyUI as reachable, and the later `POST /prompt` goes to `/` and fails.
- The unit test explicitly accepts `http://127.0.0.1:8188/`, which turns into `//system_stats`. aiohttp returns 404 for that, so `auto` silently falls back to Veo, a paid service.
- A query string is also the most likely place for a token, and `provider.nim:50,53,56` echoes `comfyUrl` verbatim in info and error messages. That undercuts the "messages never include the URL" intent stated in `comfyurl.nim`.
**Fix:** In `checkComfyUrl`, reject `u.query != "" or u.anchor != ""` on both paths. Normalise a trailing `/` away in `main` before using the URL.
```nim
if u.query != "" or u.anchor != "":
  return "ComfyUI URL rejected: it must not contain a query string or #fragment"
```
Also add `http://127.0.0.1:8188?x` and `#x` to the strict-reject and opt-in-reject test lists.

### WR-03: E2E opt-in tests dial 127.0.0.2, which can hang on macOS

**File:** `tests/test_broll.py:147-149` (`_opt_in_args`), used by `test_opt_in_flag_passes_gate`, `test_opt_in_env_passes_gate` and `test_warning_survives_quiet`
**Issue:** Linux and Windows route all of 127/8 to loopback, so the connection to `127.0.0.2:1` is refused quickly. macOS configures only `127.0.0.1` on `lo0` by default, so the SYN can go unanswered until the 30 s `newRealHttpClient` timeout. `subprocess.run(timeout=15)` then raises `TimeoutExpired`, and the tests error out instead of checking anything.
**Fix:** Use an address that the opt-in needs and that fails fast on every OS, for example a host in the reserved `.invalid` TLD, which fails DNS lookup immediately:
```python
"--comfy-url", "http://comfy.invalid:8188"
```
You could also catch `subprocess.TimeoutExpired` and fail the test with a clear message.

## Info

### IN-01: Exit-code and error-path inconsistency in `usageExit`

**File:** `src/cmds/broll.nim:161-169`
**Issue:** `usageExit` copies the formatting from `log.error`, but it skips the `errorRaises` hook, `closeTempDir()` and `conwrite("")`, and it exits 2. Every other usage error (unknown option, missing value, bad integer) still exits 1 through `error`. This is harmless today because no temp dir exists yet, but the two can drift.
**Fix:** Add an `exitCode` parameter to `log.error` (or a `usageError(msg, code = 2)` in `log.nim`) and call that.

### IN-02: In `auto` mode, a rejected env or config URL is now fatal even when the user relies on the Veo fallback

**File:** `src/cmds/broll.nim:187-191`
**Issue:** Before this change, a LAN `HONEYCLIP_COMFYUI_URL` in `auto` mode failed the probe and fell back to Veo. Now it exits 2. That is defensible, since the probe itself would contact the host, but the rejection message does not mention `--backend veo` as a way out.
**Fix:** Add "or pass --backend veo to skip ComfyUI" to the strict rejection text.

### IN-03: README overstates the scope of the gate

**File:** `README.md:318-322`
**Issue:** "Anything else exits with code 2" is true only for `--backend auto|comfyui`. With `--backend veo` the URL is not checked (that is intended and tested by `test_veo_backend_ignores_comfy_url`). The sentence also ignores redirects (WR-01).
**Fix:** Change it to: "...when the ComfyUI backend is used (`--backend auto` or `comfyui`)".

### IN-04: Strict policy rejects some legitimate loopback forms

**File:** `src/http_client.nim:70` (via `comfyurl.nim:26`)
**Issue:** `127.0.0.2`, `localhost.` (trailing dot) and `[::ffff:127.0.0.1]` are rejected without the opt-in. This fails closed, so it is safe, but users may be confused.
**Fix:** Document it, or leave it as is. Do not widen `isAllowedBaseUrl` for this.

### IN-05: Source-grep unit test depends on the working directory and is brittle

**File:** `tests/unit_broll.nim:707-710`
**Issue:** `readFile("src/cmds/broll.nim")` resolves relative to the CWD. If the binary runs from `tests/`, it raises `IOError` and the test fails. The test also asserts on literal source text, so a harmless rename such as `brollUsesFaces(args)` breaks it. The `parseBrollArgs` and `brollUsesFaces` tests already cover the behaviour.
**Fix:** Remove the test, or use `currentSourcePath().parentDir / "../src/cmds/broll.nim"`.

### IN-06: No E2E coverage for a URL sourced from config.toml

**File:** `tests/test_broll.py:115-176`
**Issue:** The flag and env sources are tested, but a config.toml `[api] comfyuiUrl` is not, even though the test already points `APPDATA`/`XDG_CONFIG_HOME` at a temp dir. The code path is correct (`resolveComfyUrl()` runs before the gate), but a regression would go unnoticed.
**Fix:** Write `honeyclip/config.toml` with `[api]\ncomfyuiUrl = "http://192.168.1.50:8188"` into the temp config dir and assert exit code 2.

---

_Reviewed: 2026-12-15_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
