---
phase: 23-ai-voice-over
reviewed: 2026-12-11T00:00:00Z
depth: standard
files_reviewed: 20
files_reviewed_list:
  - src/cmds/voiceover.nim
  - src/voice/catalog.nim
  - src/voice/elevenlabs_tts.nim
  - src/voice/mix.nim
  - src/voice/paths.nim
  - src/voice/pipeline.nim
  - src/voice/piper.nim
  - src/voice/provider.nim
  - src/voice/script.nim
  - src/voice/timing.nim
  - src/http_client.nim
  - src/config.nim
  - src/audio/elevenlabs.nim
  - src/audio/deepfilter.nim
  - src/main.nim
  - src/cli.nim
  - honeyclip.nimble
  - tests/test_voice.py
  - tests/fixtures/fake_piper.py
findings:
  critical: 0
  warning: 7
  info: 3
  total: 10
status: issues_found
---

# Phase 23: Code Review Report

**Reviewed:** 2026-12-11
**Depth:** standard
**Files Reviewed:** 20 (script.nim, timing.nim, deepfilter.nim, cli.nim, nimble, tests were only skimmed or not opened; the review concentrated on the HTTP, catalog, ElevenLabs, provider, piper, mix, pipeline and command files)

## Summary

The security properties asked about hold:

- **API key:** it only travels in the `xi-api-key` header. Headers are reset in `finally`. Error strings contain only the HTTP status or `e.msg`, never the key or the body.
- **Cost gate:** the gate (voiceover.nim:319) runs before the first synthesis POST. Only the voice-list GET precedes it. Unknown prices are never auto-approved.
- **quoteShell:** every path and model argument in piper.nim and mix.nim goes through it. Script text goes to Piper on stdin only.
- **Voice names:** `isSafeVoiceName` runs before any path or URL use. The ElevenLabs voice ID is validated in `ttsUrl`.
- **Temp dir:** `defer removeDir` covers every return path in `run`.

No BLOCKERs were found. The keep-alive question is answered under WR-01. The remaining findings are WARNINGs.

## Warnings

### WR-01: One HttpClient is reused across requests, with no stale-connection handling (keep-alive question)

**File:** `src/http_client.nim:43-86`; call sequence in `src/cmds/voiceover.nim:302-331`
**Classification:** WARNING. The hang the E2E executor saw is mostly a test-mock artifact, but a real, narrower risk remains.

**Why the mock hung.** `tests/test_voice.py` builds the mock on Python's `BaseHTTPRequestHandler`, which defaults to HTTP/1.0 and closes the socket after every response. Nim's `std/httpclient` keeps `connected = true` and reuses the socket for the next request to the same host:port. It does not detect a peer-side close. Nim also does not retry, so the second request goes onto a dead socket and fails or waits out the 300 s timeout. `Connection: close` in the mock makes Nim drop the socket. I did not run this, so the exact Nim version behaviour is inferred.

**Real servers.** A well-behaved keep-alive server that sends `Content-Length` or chunked encoding does not misread bodies. Nim parses the framing correctly and the next response is read cleanly. The ElevenLabs POST returns `Content-Length` or chunked audio, and Hugging Face does the same. Bodies are not misread.

**Real hang or failure risk.** The sequence is voices GET, then the interactive cost prompt, then the synthesis POST on the same socket. The user can sit at `[y/N]` for minutes. Servers and load balancers close idle keep-alive sockets after seconds to a minute. The POST then goes onto a half-closed socket. That usually gives an immediate reset or `ProtocolError`. A silently dropped socket instead waits the full 300 s timeout, because `newRealHttpClient(timeoutMs = 300_000)` is passed in. The failure is intermittent, and the user sees "Got disconnected" and nothing is synthesized. `catalog.fetchCatalog` and `list-voices` are not affected, because they make a single request.

**Fix:** make each request independent, for example by sending `Connection: close`:
```nim
# in RealHttpClient get/post/postMultipart
hdrs["Connection"] = "close"
```
Alternatively, give `RealHttpClient` a `newHttpClient` per call and `close()` it in `finally`. Also call `c.inner.close()` on exit; it is never closed today. With this change the mock no longer needs `Connection: close` to be valid, but keep it anyway.

### WR-02: HONEYCLIP_ELEVENLABS_URL is unvalidated, and the localhost allowlist in the catalog check is bypassable

**File:** `src/audio/elevenlabs.nim:11-15`, `src/voice/catalog.nim:28-29`
**Issue:**
- `elevenlabsBaseUrl()` accepts any value, including `http://` to a remote host. The `xi-api-key` header and the script text then go out in cleartext or to an arbitrary host. `voicesBaseUrl()` enforces https or localhost, so the two overrides are inconsistent.
- The allowlist in `voicesBaseUrl()` uses `startsWith("http://localhost")` and `startsWith("http://127.0.0.1")`. `http://localhost.evil.com` and `http://127.0.0.1.evil.com` pass.
- The variables are user-controlled, so the impact is low, but a poisoned environment such as CI could silently redirect uploads.

**Fix:** parse with `std/uri` and require `scheme == "https"` or `(scheme == "http" and hostname in ["localhost", "127.0.0.1", "::1"])`. Apply it to both functions.

### WR-03: Output-equals-input guard is case-sensitive on Windows

**File:** `src/cmds/voiceover.nim:271-275`
**Issue:** `absOut == absolutePath(opts.video)` compares strings. On Windows, `-o C:\v\Clip.MP4 --video c:\v\clip.mp4` passes the guard. The mix then runs ffmpeg with `-y` writing to the file it is reading, which corrupts the user's video.
**Fix:**
```nim
if cmpPaths(absOut, absolutePath(opts.scriptPath)) == 0 or
   (opts.video != "" and cmpPaths(absOut, absolutePath(opts.video)) == 0):
```
Also guard with `sameFile` when the output already exists. `ffmpeg -y` overwrites any existing output silently, so consider writing to a temp name next to the output and renaming.

### WR-04: NaN passes every numeric range check

**File:** `src/cmds/voiceover.nim:95-99`, `src/voice/piper.nim:54-66`, `src/voice/elevenlabs_tts.nim:86-94`
**Issue:** `parseFloat("nan")` succeeds, and all `<` / `>` comparisons with NaN are false, so `--speed nan` is accepted. For ElevenLabs it becomes `nan` in the JSON body, which is invalid. The server returns 400 after the cost gate and the voice lookup. For Piper the flag is silently ignored.
**Fix:** reject non-finite values in `parseFloatFlag`: `if v.classify in {fcNan, fcInf, fcNegInf}: raise ...`.

### WR-05: A value flag with no value is silently dropped

**File:** `src/cmds/voiceover.nim:115-120`
**Issue:** `--voice`, `-o` or `--download-voice` as the last argument is not joined. `initOptParser` then yields an empty value. `-o` with no value falls back to the default output, and `--download-voice` with no value falls through to normal script handling. The user gets no usage error.
**Fix:** for a flag in `valueFlags` with no following argument, print "missing value for X" and return 2.

### WR-06: Download integrity and path checks are weak

**File:** `src/voice/catalog.nim:105-135`
**Issue:**
- The md5 check is skipped when the catalog entry has no `md5_digest` (line 129). A file with an empty md5 is then installed unverified. Treat a missing digest as an error, or at least warn.
- `f.path` is appended to the URL unchanged. It only rejects `?` and `#`, so `..`, `%2e%2e` or `\` segments in a catalog path are accepted. The file name is checked, but the URL path is not.
- `realDownload` returns only a bool, so every failure reads "download failed for X". The HTTP status or network error is lost, which makes failures hard to diagnose.

**Fix:** validate each `/`-separated segment of `f.path` with `isSafeVoiceName`. Have `DownloadFn` return the error message. Require a digest.

### WR-07: The generation pipeline is not wrapped in an exception handler

**File:** `src/voice/pipeline.nim:20-63`, `src/cmds/voiceover.nim:331-338`
**Issue:** `readFile`, `getFileSize`, `writeWav16Mono` and `probeAudio` can raise `IOError` or `OSError`, for example on a full disk or a locked file on Windows. Nothing in `run` or `main` catches these, so the user sees a raw Nim stack trace instead of an "Error!" line. The temp dir is still removed, because `defer` runs on unwinding.
**Fix:** wrap the `generateNarration` and `deliverNarration` calls in `try ... except CatchableError as e: stderr.writeLine "Error! " & e.msg; return 1`.

## Info

### IN-01: Windows reserved device names pass `isSafeVoiceName`

**File:** `src/voice/paths.nim:7-12`
**Issue:** names such as `CON`, `NUL`, `AUX` or `COM1`, and names ending in `.`, pass validation. Windows treats `CON.onnx` as a device and strips trailing dots. This is only reachable through a hostile catalog or `--download-voice`, so the risk is low.
**Fix:** reject reserved stems and a trailing `.` or space under `when defined(windows)`.

### IN-02: A redirect can forward the `xi-api-key` header

**File:** `src/http_client.nim:51-56`
**Issue:** Nim's client follows redirects and re-sends the custom headers. ElevenLabs does not redirect today. A future 30x, or a hostile override URL (see WR-02), would carry the key to the redirect target. Consider `maxRedirects = 0` for the API client.

### IN-03: `md5File` reads the whole model into memory

**File:** `src/voice/catalog.nim:91-92`
**Issue:** `toMD5(readFile(path))` loads a 60+ MB file into memory. Out of v1 scope as a performance matter, but a streaming digest would avoid the spike on small machines.

---

_Reviewed: 2026-12-11_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
