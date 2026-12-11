# Phase 24: Social Posting - Pattern Map

**Mapped:** 2026-12-11
**Files analyzed:** 27 (new and modified)
**Analogs found:** 25 / 27 (2 are partial matches only)

## File Classification

| New/Modified File | Role | Data Flow | Closest Analog | Match Quality |
|-------------------|------|-----------|----------------|---------------|
| `src/http_client.nim` (MOD: add `request` method, headers, no redirects) | utility (transport seam) | request-response | itself (`get`/`post` at lines 27-41, 64-91, 125-136) | exact (extend in place) |
| `src/config.nim` (MOD: `[youtube]`/`[tiktok]`/`[instagram]`, `resolve*`) | config | request-response | itself (`ElevenlabsSection`, `resolveElevenlabsKey` 16-18, 70-78; `resolveVoicesDir` 103-119) | exact |
| `src/batch/templates.nim` (MOD: `[post]` + `[post.<plat>]`) | model/config | transform | itself (`BrandConfig` nested objects, lines 31-53) | exact |
| `src/batch/runner.nim` + `src/cmds/batch.nim` (MOD: post step, `--post`) | service/command | batch | itself (`runBatch` 182-255; arg loop `cmds/batch.nim` 5-40) | exact |
| `src/cmds/post.nim` (NEW) | command (multi-subcommand CLI) | request-response | `src/cmds/voiceover.nim` | exact |
| `src/main.nim`, `src/cli.nim` (MOD: register `post`) | config/registry | n/a | `voiceover` entries (`main.nim:10,42,373`; `cli.nim:21`) | exact |
| `src/social/types.nim` | model | n/a | `src/voice/provider.nim` types (lines 9-30) | role-match |
| `src/social/oauth.nim` | service | request-response + event-driven (loopback accept) | no network-listener analog; token POST via `post()`; env-url guard from `elevenlabsBaseUrl` | partial |
| `src/social/tokens.nim` | service (store) | file-I/O | `src/voice/catalog.nim` atomic `.part`+`moveFile` (lines 130-142) | role-match |
| `src/social/store.nim` (post log + queue + lock) | service (store) | CRUD, file-I/O | `src/batch/checkpoint.nim` (save/load) + catalog atomic write | role-match |
| `src/social/limits.nim` | utility | transform | `validateKnobs` in `src/voice/provider.nim:87` (pure check returning error string) | role-match |
| `src/social/metadata.nim` | utility | transform | `substituteVariables` in `src/metadata/parser.nim:49-77` | role-match |
| `src/social/schedule.nim` | utility | transform | none in repo for time parsing; use RESEARCH "Local time to UTC" | no analog |
| `src/social/youtube.nim` / `tiktok.nim` / `instagram.nim` | service (provider client) | request-response + streaming chunks | `src/audio/elevenlabs.nim` (base-url, cost gate, `(ok, err)` return) and `src/broll/veo.nim` (+ `QueueMock` polled LRO) | role-match |
| `src/social/runner.nim` | service (orchestrator) | batch / event-driven | `generateNarration`/`deliverNarration` in `src/voice/pipeline.nim`; per-platform isolation new | role-match |
| `tests/unit_social.nim` (aggregator) | test | n/a | `tests/unit_voice.nim` (line 1 import list) | exact |
| `tests/social/t_*.nim` | test | n/a | `tests/voice/t_tts.nim`, `t_cli.nim` | exact |
| `tests/test_social.py` | test (E2E) | request-response | `tests/test_voice.py` (`Recorder`, `MockElevenLabsTts`, `VoiceTestBase`) | exact |
| `tests/test.py` (MOD) | test registry | n/a | Phase 23 block lines 769-774 | exact |
| `honeyclip.nimble` (MOD: `-d:ssl`, test task) | config | n/a | `flags` var + `test` task lines 28-60 | exact |
| `README` docs | docs | n/a | none | n/a |

## Pattern Assignments

### `src/http_client.nim` (MOD, seam extension)

**Analog:** itself. Add ONE new base method; do not touch existing signatures.

Existing base-method style (lines 27-41):
```nim
method get*(c: HttpClientLike, url: string,
            extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse {.base.} =
  raise newException(CatchableError, "abstract")
```
Real client discipline to copy (lines 78-91): clear headers, `Connection: close`, `finally` resets headers and closes the socket.
```nim
  hdrs["Connection"] = "close"  # WR-01: never reuse a socket that may have gone stale
  c.inner.headers = hdrs
  try:
    let resp = c.inner.post(url, body = body)
    result = (resp.code.int, resp.body)
  finally:
    c.inner.headers = newHttpHeaders()  # never leak API-key headers to later requests
    c.inner.close()
```
Mock pattern (lines 112-136, 147-150): `register(meth, urlSubstring, status, body)`, `lookup` by method + substring, `calls`, `callCount`. Add `HttpResponseEx` (status, body, headers) plus `registerEx`. `newRealHttpClient` (line 58-59) builds `newHttpClient(timeout = timeoutMs)`; the new `request` needs a client created with `maxRedirects = 0` (308 is "resume incomplete"). Use `newRealHttpClient(timeoutMs = 300_000)` for uploads, as `voiceover.nim:196`.

Existing subclasses override only `get`/`post` (`PagedMock`, `LoopMock` in `tests/voice/t_tts.nim:8-26`; `QueueMock` in `tests/unit_broll.nim:301-344`). They only break if base signatures change, so adding a new base method is safe. Rebuild all three as a regression check. Comment from `unit_broll.nim:323-324`: "Signatures must match HttpClientLike exactly (incl. extraHeaders), or these stop overriding the base methods".

### `src/config.nim` (MOD)

**Analog:** itself.

Section type + root object (lines 16-28):
```nim
  ElevenlabsSection* = object
    apiKey*: string
  HoneyclipConfig* = object
    api*: ApiSection
    elevenlabs*: ElevenlabsSection
    voiceover*: VoiceoverSection
```
Env-first resolve (lines 70-78):
```nim
proc resolveElevenlabsKey*(pathOverride: string = ""): string =
  result = getEnv("ELEVENLABS_API_KEY")
  if result == "":
    try:
      result = loadConfig(pathOverride).elevenlabs.apiKey
    except CatchableError:
      result = ""
```
Data dir for the post log/queue: copy `resolveVoicesDir` (lines 103-119: env override, then TOML `dataDir`, then `%LOCALAPPDATA%` / `$XDG_DATA_HOME` + `honeyclip/<sub>`). Use `post` as the sub-folder. Tokens file sits beside `configPath()` (`parentDir(configPath())`). Rule at file header: secrets never go through `log` calls.

### `src/batch/templates.nim` (MOD, `[post]`)

**Analog:** itself. `BatchTemplate` (lines 37-53) nests plain objects via `Toml.loadFile(path, BatchTemplate)` (lines 55-60); `BrandConfig` is the nesting precedent:
```nim
  BrandConfig* = object
    watermark*: WatermarkConfig
    introOutro*: IntroOutroConfig
  BatchTemplate* = object
    ...
    brand*: BrandConfig
```
Add `PostSection` (`enabled`, `title`, `description`, `tags: seq[string]`, `privacy`, plus `youtube`/`tiktok`/`instagram: PostOverride`) and a `post*: PostSection` field. Missing fields stay zero-valued, so existing templates keep loading. Extend `validateTemplate` (lines 147-169, returns `seq[string]` of warnings) with post checks (bad privacy value). Do NOT add post fields to `toArgs`; they are not CLI args for the editor.

### `src/batch/runner.nim` + `src/cmds/batch.nim` (MOD, D-13 batch step)

**Analog:** itself. Hook point is after the summary loop in `runBatch` (runner.nim:225-255): `results[i]` has `.success`, `.path`; `state.markCompleted(r.path)`. Collect outputs from the completed results and call `social/runner` once after `state.printSummary()` when `config.post` or `config.tmpl.post.enabled`. Flag parsing copies `cmds/batch.nim` lines 5-40 (`case arg: of "--dry-run": dryRun = true`). Add `--post`, `--yes`. runner.nim imports use relative `../log`, `../util/exe`. Note `processOneFile` runs under malebolgia `spawn` threads; run the post step on the main thread after workers finish, never inside `processOneFile`.

### `src/cmds/post.nim` (NEW, command with subcommands)

**Analog:** `src/cmds/voiceover.nim`

**Imports** (lines 7-13):
```nim
import std/[math, parseopt, strutils, os, terminal, unicode]
import ../voice/[script, provider, ...]
import ../config
import ../http_client
import ../log
```
**helpText + options object + pure `parseArgs` returning `(opts, code)`** (lines 15-190). Key traits to copy:
- value flags pre-joined as `--flag=value` so `parseopt` handles `--flag value` (lines 120-135), including WR-05 "missing value" check (exit 2).
- `case p.key.toLowerAscii`, `of "yes": autoYes = true`, `of "help": echo helpText; helpShown = true; return (opts, 0)`, unknown flag -> `stderr.writeLine` + help + `(opts, 2)`.
- mutually exclusive flag checks after the loop return 2 (lines 181-186).
- numeric/value parse helper that raises `ValueError` caught into exit 2 (lines 95-101).
For `post`, the first positional is a verb (`login|logout|accounts|list|queue`) or a clip path; dispatch on it before the generic option loop. Subcommand parsing should be a pure proc so it is unit-testable like `t_cli.nim`.

**run/main shape** (lines 189-198, 362-364):
```nim
proc run*(args: seq[string]): int =
  let (opts, code) = parseArgs(args)
  if code != 0: return code
  if opts.helpShown: return 0
  if opts.quiet: quiet = true
  if opts.debug: isDebug = true
  let http = newRealHttpClient(timeoutMs = 300_000)
  defer: http.close()
  let tty = isatty(stdin) and isatty(stdout)
...
proc main*(args: seq[string]) =
  let code = run(args)
  if code != 0: quit(code)
```
**Error convention:** `stderr.writeLine "Error! " & msg; return 1`; usage errors return 2. Wrap I/O in `try ... except CatchableError as e: stderr.writeLine "Error! post failed: " & e.msg; return 1` (lines 346-358, WR-07) so no stack traces. Path safety: `isSamePath` (lines 103-111), `fileExists` checks before work. Temp dirs: `createPrivateTempDir` (`src/analyze/audio_enhance.nim:33`).

### `src/main.nim` / `src/cli.nim` (MOD)

Add `post as postCmd` to the import list (`main.nim:10`), `("post", postCmd.main),` in `cmdHandlers` (`main.nim:26-45`, alphabetical, between `meta` and `preview`), a line in the `printHelp` text list near `main.nim:373`, and `("post", "Upload clips to YouTube, TikTok and Instagram")` in `cli.nim` commands list (line 21 style, alphabetical).

### `src/social/youtube.nim`, `tiktok.nim`, `instagram.nim` (NEW, provider clients)

**Analog:** `src/audio/elevenlabs.nim` for base URL + secrets + return convention; `src/broll/veo.nim` + `QueueMock` for poll loops.

**Base URL override guarded by `isAllowedBaseUrl`** (elevenlabs.nim:11-20):
```nim
proc elevenlabsBaseUrl*(): string =
  let o = getEnv("HONEYCLIP_ELEVENLABS_URL")
  if o == "": return elevenlabsBase
  let u = o.strip(leading = false, chars = {'/'})
  if not isAllowedBaseUrl(u):
    raise newException(ValueError,
      "HONEYCLIP_ELEVENLABS_URL must be https (or localhost for tests)")
  u
```
Copy per platform (`HONEYCLIP_YOUTUBE_URL`, `HONEYCLIP_YOUTUBE_AUTH_URL`, `HONEYCLIP_TIKTOK_URL`, `HONEYCLIP_INSTAGRAM_URL`, `HONEYCLIP_INSTAGRAM_UPLOAD_URL`). Important: when a platform returns a session URI (YouTube `Location`, TikTok `upload_url`, IG `uri`), validate that URI with `isAllowedBaseUrl` before sending the bearer token to it (Phase 23 URL allow-listing lesson).

**Client proc shape** (elevenlabs.nim:53-70): takes `http: HttpClientLike` first, returns `tuple[ok: bool, err: string]` (extend with id/link), checks empty credentials first with an actionable message, wraps all in `try/except CatchableError as e: return (false, e.msg)`, error messages carry only the HTTP code (`&"ElevenLabs returned HTTP {code}"`), never body or headers. Secrets only in the header (`[(key: "xi-api-key", val: apiKey)]`) -> use `Authorization: Bearer` the same way. Keep the T-22-02 header comment "key only sent as header; never logged".

**Polling pattern:** see `QueueMock` (`tests/unit_broll.nim:297-344`) and `src/broll/veo.nim` for LRO polling. Inject a `sleepFn: proc(ms: int)` so tests run instantly (RESEARCH `HONEYCLIP_RETRY_SCALE=0`).

### `src/social/runner.nim` (NEW, orchestrator + D-15 gate)

**Cost gate analog:** `src/audio/elevenlabs.nim:25-51`:
```nim
proc readAnswer*(readLineFn: proc(): string): string =
  try:
    result = if readLineFn != nil: readLineFn() else: stdin.readLine()
  except EOFError, IOError:
    result = ""

proc confirmElevenlabsCost*(durationSec: float; isTty, autoYes: bool;
                            readLineFn: proc(): string = nil): bool =
  if autoYes: return true
  ...
  if not isTty:
    warning &"... refusing without --yes on non-TTY"
    return false
  echo &"... Continue? [y/N]"
  return readAnswer(readLineFn).strip.toLowerAscii in ["y", "yes"]
```
Copy as `confirmPost(summary, isTty, autoYes, readLineFn)`: reuse `readAnswer` (import it from `../audio/elevenlabs`), injectable `readLineFn`, EOF = no, non-TTY without `--yes` = refuse. Queue runs skip the prompt. Pipeline analog for staged orchestration returning `ok/err` records: `src/voice/pipeline.nim` (`generateNarration`, `deliverNarration`). Per-platform results: loop over platforms in a `try/except` each, collect `seq[PostResult]`, exit 1 if any failed (D-16).

### `src/social/metadata.nim` (NEW, placeholders)

**Analog:** `src/metadata/parser.nim:49-77` `substituteVariables` (nested `proc substitute(s)` chaining `replace("${VIDEO_TITLE}", title)`; title = `extractFilename(path).changeFileExt("")`). Reuse names `${VIDEO_TITLE}`, `${FILENAME}`, `${DATE}`, add `${CLIP_INDEX}`, hook/chapter/transcript. Difference to enforce (D-10): after substitution, any leftover `${...}` or no-data placeholder becomes empty plus `warning`, never posted literally. Pure functions, take a `now` argument for testing.

### `src/social/tokens.nim`, `store.nim` (NEW, state files)

**Analog:** `src/voice/catalog.nim:130-142` atomic write pattern:
```nim
      let part = dest & ".part"
      if fileExists(part): removeFile(part)
      ...
      moveFile(part, dest)
```
and `elevenlabs.nim:65-67` (`writeFile(outPath & ".tmp", body); moveFile(...)`). Set owner-only permissions on the `.tmp` BEFORE writing secrets, then move. JSON via `std/json` (as `catalog.nim` imports `std/json`, `parseJson`, wraps parse errors into `ValueError` lines 33-41). Hash files with `checksums/sha2` (catalog uses `checksums/md5`, line 6, with `md5File` at line 90 as the file-hash pattern; stream the file, do not `readFile` a whole video). Data dir from `resolve...Dir` analog in config.

### `src/social/limits.nim` (NEW)

**Analog:** `validateKnobs` (`src/voice/provider.nim:87`): pure function returning `""` for OK or a message. Return `seq[LimitProblem]` (severity skip/warn, reason, hint such as `honeyclip reframe`). Input: `MediaInfo` (`src/media.nim:42-49`: `duration`, `bitrate`, `v: seq[VideoStream]`, `getRes()`), file size from `getFileSize`. Probe with `initMediaInfo(path)` (`media.nim:142`).

### Tests

**Unit aggregator** (`tests/unit_voice.nim:1`): one `import voice/[t_seams, ..., t_cli]` line. Create `tests/unit_social.nim` with `import social/[t_http_request, t_oauth, t_tokens, ...]`.

**Suite style** (`tests/voice/t_cli.nim:1-46`): `import std/[unittest, ...]`, `import ../../src/cmds/post`, `suite "post args": test "defaults": let (o, c) = parseArgs(...)`, `check c == 2` for usage errors, "help text mentions every flag" loop over flag names.

**Mock seams** (`tests/voice/t_tts.nim:8-26`, `tests/unit_broll.nim:297-344`): subclass `HttpClientLike` and override only needed methods with exact signatures. For chunk-protocol tests, build a `QueueMock` equivalent that also overrides the new `request` method with a per-key FIFO. Env var setup/teardown (`t_tts.nim:28-30`): `setup: delEnv(...)`.

**E2E:** `tests/test_voice.py` `Recorder` class (lines 71-118): threaded `http.server` on `127.0.0.1:0`, records requests, `reply(...)` helper; extend with `do_PUT`, response headers (`Location`, `Range`), and `Connection: close` + `Content-Length` on every reply. `VoiceTestBase` (line 180) for setUp env isolation (point `APPDATA`/`LOCALAPPDATA`/`XDG_*` at a temp dir). `find_binary`/`find_ffmpeg` (lines 35-53). Register in `tests/test.py` after line 774:
```python
    # Phase 24 - social posting subcommand
    print("\nRunning Phase 24 social posting E2E...")
    social_result = subprocess.run(
        [sys.executable, str(Path(__file__).parent / "test_social.py")],
        capture_output=False)
    if social_result.returncode != 0:
        sys.exit(social_result.returncode)
```

### `honeyclip.nimble` (MOD)

`flags` is a single shared string (lines 28-39: `var flags = ""; flags &= "-d:enable_vpx "`). Adding `flags &= "-d:ssl "` once covers `test` (lines 54-66), `make` (106-111) and `bench`. Verify `windows` and cross-compile tasks, which may build their own `nim c` line (grep `nim c` in the file). Add to the `test` task for both branches:
```nim
    exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r tests/unit_social"
    ...
    exec &"nim c {flags} --path:src -r tests/unit_social"
```
Mirror the existing four-line pairs (Windows branch lines 57-61, else branch 63-66).

## Shared Patterns

### Secrets never logged
**Source:** `src/config.nim:3-5` header, `src/audio/elevenlabs.nim:2` T-22-02, `http_client.nim:75`
**Apply to:** all `src/social/*` and `post.nim`. Tokens only in `Authorization` headers, error strings carry HTTP code or platform `error.code` only, add a `redact()` helper before printing platform messages (RESEARCH Pitfall 13). `dry-run` prints metadata only.

### Env-overridable base URLs
**Source:** `src/audio/elevenlabs.nim:11-20`, `src/voice/catalog.nim:24-31`
**Apply to:** every platform client and the OAuth endpoints so E2E mocks work. Always run through `isAllowedBaseUrl` (https or exact loopback).

### Clean error output
**Source:** `voiceover.nim` (`stderr.writeLine "Error! ..."`, return 1; usage 2; whole body in try/except CatchableError)
**Apply to:** `post.nim` and every subcommand. No stack traces.

### Connection hygiene
**Source:** `http_client.nim:69,84,103` + `test_voice.py` mocks
**Apply to:** `RealHttpClient.request` and every Python mock (`Connection: close`, `Content-Length`).

### Injected time and sleep for tests
**Source:** `readLineFn` injection in `confirmElevenlabsCost`
**Apply to:** `schedule.nim` (`now`), retry/poll helpers (`sleepFn`), `confirmPost` (`readLineFn`).

### Atomic state writes
**Source:** `catalog.nim:133-142`, `elevenlabs.nim:65-67`
**Apply to:** tokens.json, post-log.json, post-queue.json.

## No Analog Found

| File | Role | Data Flow | Reason |
|------|------|-----------|--------|
| `src/social/oauth.nim` (loopback listener, PKCE) | service | event-driven | No local HTTP server or socket listener exists. Use RESEARCH "Loopback listener skeleton" and "PKCE + state" examples; token exchange itself can copy the elevenlabs `post(...)` call with `contentType="application/x-www-form-urlencoded"`. |
| `src/social/schedule.nim` | utility | transform | No local-time or ISO parsing code exists. Use RESEARCH "Local time to UTC" example. |
| Per-file lock / `queue run` overlap guard | utility | file-I/O | No lock-file precedent. Use RESEARCH Pitfall 9. |
| Owner-only file permissions | utility | file-I/O | No precedent; `createPrivateTempDir` (`audio_enhance.nim:33`) is the nearest permission-aware helper, check it for the Unix chmod idiom. |

## Metadata

**Analog search scope:** `src/`, `src/cmds`, `src/voice`, `src/batch`, `src/audio`, `src/metadata`, `tests/`, `tests/voice`, `honeyclip.nimble`
**Files read:** http_client.nim, config.nim, elevenlabs.nim, templates.nim, runner.nim (182-255), cmds/voiceover.nim, catalog.nim (head), parser.nim (40-100), unit_broll.nim (QueueMock), t_tts.nim (mocks), test_voice.py (head), test.py (745-790), honeyclip.nimble (25-120)
**Not re-read (relied on grep only):** `src/broll/veo.nim`, `src/voice/pipeline.nim`, `src/voice/provider.nim`, `src/batch/checkpoint.nim`; planner should open these for exact excerpts.
**RESEARCH.md note:** only lines 1-471 of 569 were read; the remaining tail (likely sources and security sections) was not consulted.
**Pattern extraction date:** 2026-12-11
