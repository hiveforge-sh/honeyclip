# Phase 23: AI Voice-over - Pattern Map

**Mapped:** 2026-12-11
**Files analyzed:** 17 new/modified
**Analogs found:** 16 / 17 (all Phase 22 or Phase 21 code in this repo)

## File Classification

| New/Modified File | Role | Data Flow | Closest Analog | Match Quality |
|-------------------|------|-----------|----------------|---------------|
| `src/cmds/voiceover.nim` | subcommand/controller | request-response (CLI -> file) | `src/cmds/enhance.nim` | exact |
| `src/voice/provider.nim` | provider variant | request-response | `src/audio/provider.nim` | exact |
| `src/voice/piper.nim` | service (external engine) | subprocess, file-I/O | `src/audio/deepfilter.nim` | exact |
| `src/voice/elevenlabs_tts.nim` | service (HTTP client + cost gate) | request-response | `src/audio/elevenlabs.nim` | exact |
| `src/voice/mix.nim` | utility (pure FFmpeg cmd builders) | transform | `src/audio/render.nim` (`buildMuxCmd`) | role-match |
| `src/voice/timing.nim` | utility (pure planner + PCM assembly) | transform/batch | `src/audio/ffmpeg_chain.nim` (`chunkBounds`, pure + testable) | partial |
| `src/voice/script.nim` | utility (parsers) | transform | `src/transcript/formats.nim` (writer side only) | partial (no SRT/VTT reader exists) |
| `src/voice/catalog.nim` | service (JSON catalog, download, md5) | request-response, file-I/O | `src/audio/elevenlabs.nim` (atomic write) + `src/http_client.nim` | partial |
| `src/http_client.nim` (modify) | seam | request-response | `postMultipart` `extraHeaders` in same file | exact |
| `src/audio/ffmpeg_chain.nim` (modify: export `runFf`/`ffBase` or add `runFfArgs`) | utility | subprocess | same file lines 23-28 | exact |
| `src/config.nim` (modify: `[voiceover]`) | config | CRUD (read) | `ElevenlabsSection` + `resolveElevenlabsKey` in same file | exact |
| `src/main.nim` (modify) | registration | dispatch | `enhance` entries lines 10, 33, 364 | exact |
| `src/cli.nim` (modify) | registration | dispatch | `("enhance", ...)` line 12 | exact |
| `honeyclip.nimble` (modify `test` task) | config | build | `unit_audio` lines 60/64 | exact |
| `tests/unit_voice.nim` | test | unit | `tests/unit_audio.nim` | exact |
| `tests/test_voice.py` | test | e2e | `tests/test_audio.py` | exact |
| `tests/test.py` (modify) | test | e2e runner | Phase 22 block lines 759-765 | exact |
| `README.md`, `.planning/codebase/INTEGRATIONS.md` | docs | - | Audio Enhancement section | role-match |

## Pattern Assignments

### `src/cmds/voiceover.nim` (subcommand, CLI -> file)

**Analog:** `src/cmds/enhance.nim`

**Header/imports** (lines 8-13):
```nim
import std/[parseopt, strutils, os, terminal]
import ../audio/[provider, render, ffmpeg_chain]
import ../analyze/audio_enhance
import ../config
import ../http_client
import ../log
```

**Options object + `parseArgs` returning `(opts, code)`** (lines 56-67, 76-135). Copy verbatim structure: pure `parseArgs*(args): tuple[opts, code]`, exit 2 on usage errors, `helpShown`. Key points:
```nim
  # `--flag value` and `-o value` are joined into `--flag=value` first;
  # parseopt only reliably handles the `=`/`:` forms.
  const valueFlags = ["-o", "--output", "--backend", ...]   # add --voice, --video, --mix, --speed,
                                                              # --download-voice, --length-scale, --noise-scale, ...
  ...
        of "yes": result.opts.autoYes = true
        of "q", "quiet": result.opts.quiet = true
        of "debug": result.opts.debug = true
        of "help": echo helpText; result.opts.helpShown = true; return (result.opts, 0)
        else:
          stderr.writeLine "unknown flag: " & p.key
          stderr.writeLine helpText
          return (result.opts, 2)
```
Boolean flags that take no value (`--list-voices`) must NOT be in `valueFlags`.

**D-16 knob rejection** (mirrors `enhance.nim` lines 149-153 and `applyProviderStages` in `src/audio/provider.nim` lines 93-94): return exit 2 with a message naming the knob and the backend, e.g.
```nim
  if opts.deReverb == smOn:
    stderr.writeLine "Error! --de-reverb=on is not supported: ..."
    return 2
```

**`run*` flow** (lines 137-247), in this order, copy it:
1. `parseArgs`, `helpShown`, empty input -> `helpText` + return 2, `fileExists` else `Error! file not found` return 1.
2. `if opts.quiet: quiet = true` / `if opts.debug: isDebug = true`.
3. `ffmpegBin() == ""` -> `Error! ffmpeg not found: set HONEYCLIP_FFMPEG or put ffmpeg on PATH`, return 1.
4. Provider resolve in try/except ValueError -> `Error! ` & e.msg, return 1 (lines 158-163).
5. Private temp dir with cleanup (lines 184-189):
```nim
  let outDir = try: createPrivateTempDir("honeyclip_enhance_")
               except OSError as e:
                 stderr.writeLine "Error! could not create a temporary directory: " & e.msg
                 return 1
  defer:
    try: removeDir(outDir) except CatchableError: discard
```
6. HTTP + TTY (lines 210-211):
```nim
  let http = newRealHttpClient(timeoutMs = 300_000)
  let tty = isatty(stdin) and isatty(stdout)
```
7. Output: wav-by-default / format named by `-o` via `writeAudioOnly`; `--video` via mux. Error on failure `Error! could not write output: ` and final `info "... output: " & finalOut`; `main*` = `let code = run(args); if code != 0: quit(code)` (lines 249-251).

**Differences to apply:** NO fallback after backend failure (D-06: explicit never falls back; and Phase 22's auto fallback block lines 214-223 is not needed since the spec says auto only chooses at resolve time). D-04: input that is a media file -> error pointing to `honeyclip transcript`. `--download-voice` / `--list-voices` are early-exit modes handled before the script is required.

---

### `src/voice/provider.nim` (provider variant)

**Analog:** `src/audio/provider.nim`

**Variant + injected availability** (lines 8-19, 27-31, 39-77):
```nim
type
  AudioProviderKind* = enum apLocal, apElevenlabs, apFfmpeg
  AudioProvider* = object
    fromAuto*: bool
    case kind*: AudioProviderKind
    of apLocal, apFfmpeg: discard
    of apElevenlabs: apiKey*: string

proc alwaysWarn*(msg: string) =
  try: stderr.writeLine "Warning! " & msg
  except IOError: discard

proc resolveProvider*(forceBackend, apiKey: string; dfAvailable: bool): AudioProvider =
  case forceBackend.toLowerAscii
  of "local":
    if not dfAvailable:
      raise newException(ValueError, "Backend 'local' requires DeepFilterNet: pip install deepfilternet")
    return AudioProvider(kind: apLocal)
  of "elevenlabs":
    if apiKey == "":
      raise newException(ValueError,
        "Backend 'elevenlabs' requires ELEVENLABS_API_KEY env var or config.toml [elevenlabs] apiKey")
    return AudioProvider(kind: apElevenlabs, apiKey: apiKey)
  of "auto", "":
    if dfAvailable: return AudioProvider(kind: apLocal, fromAuto: true)
    if apiKey != "":
      alwaysWarn "--backend=auto: ... will be uploaded to ElevenLabs (" & elevenlabsBaseUrl() & ") ..."
      return AudioProvider(kind: apElevenlabs, apiKey: apiKey, fromAuto: true)
    ...
  else:
    raise newException(ValueError, "Unknown --backend: " & forceBackend)

proc resolveProvider*(forceBackend, apiKey: string): AudioProvider =
  let needsDf = forceBackend.toLowerAscii in ["local", "auto", ""]
  resolveProvider(forceBackend, apiKey, needsDf and isDeepFilterAvailable())   # lazy detection wrapper
```
Voice version: kinds `vpLocal` (fields `piperCmd`, `modelPath`) / `vpElevenlabs`; inject `piperAvailable, voiceInstalled`; in `auto` with neither, **raise** (exit 1) with both install hints (differs from Phase 22 which falls back to ffmpeg). Keep two overloads (injected + lazy wrapper). `alwaysWarn` already exported from `audio/provider.nim`; import it rather than duplicating.

---

### `src/voice/piper.nim` (external engine, subprocess)

**Analog:** `src/audio/deepfilter.nim`

**Detection** (lines 12-36): `findExeOnPath` (never cwd, CR-02), probe with `--help` and require exit 0, whole thing in `try/except CatchableError`, return a quoted command prefix or `""`:
```nim
proc whichDeepFilter*(): string =
  try:
    let dfExe = findExeOnPath("deepFilter")
    if dfExe != "":
      let (_, code1) = execCmdEx(quoteShell(dfExe) & " --help")
      if code1 == 0:
        return quoteShell(dfExe)
    let py = pythonExe()
    if py != "":
      let (_, code2) = execCmdEx(quoteShell(py) & " -c \"import df.enhance\"")
      if code2 == 0:
        return quoteShell(py) & " -m df.enhance"
  except CatchableError:
    discard
  return ""
proc isDeepFilterAvailable*(): bool =
  try: whichDeepFilter() != ""
  except CatchableError: false
```
Add the `HONEYCLIP_PIPER` env override first (also the E2E fake-engine hook; RESEARCH "Piper availability" snippet). `pythonExe()` is private in deepfilter.nim (lines 6-10): copy it or export it.

**Pure command builder** (lines 38-42): `&"{cmdPrefix} --no-suffix -o {quoteShell(outDir)} {quoteShell(inputWav)}"`. Piper version: RESEARCH Pattern 4 `buildPiperCmd` (pin exact string in unit test). Text goes via `execCmdEx(cmd, input = text)`.

**Run wrapper** returning `tuple[ok: bool, outputPath: string, err: string]` (lines 61-78): `createDir(outDir)`, missing engine -> install-instruction error text, nonzero exit -> `(false, "", output)`, output file missing -> explicit "finished (rc=0) but wrote no output" error.

---

### `src/voice/elevenlabs_tts.nim` (HTTP client + cost gate)

**Analog:** `src/audio/elevenlabs.nim`

**Reuse, do not copy:** `elevenlabsBaseUrl()` (lines 11-15, honors `HONEYCLIP_ELEVENLABS_URL`, strips trailing `/`) and the private `readAnswer` (lines 20-26; it is not exported, so either export it or duplicate with the same EOF -> "no" behavior, WR-08).

**Cost gate to clone with per-character estimate** (lines 28-46):
```nim
proc confirmElevenlabsCost*(durationSec: float; isTty, autoYes: bool;
                            readLineFn: proc(): string = nil): bool =
  if autoYes: return true
  if durationSec <= 0.0:                       # unknown: never auto-approved (WR-01)
    if not isTty:
      warning "Cannot determine ... pass --yes to upload anyway"
      return false
    echo "... Continue? [y/N]"
    return readAnswer(readLineFn).strip.toLowerAscii in ["y", "yes"]
  let cost = estimateElevenlabsCost(durationSec)
  if cost <= 1.0 + 1e-9: return true
  if not isTty:
    warning &"ElevenLabs would cost ~${cost:.2f} for ...; refusing without --yes on non-TTY"
    return false
  echo &"... ~${cost:.2f} USD. Continue? [y/N]"
  return readAnswer(readLineFn).strip.toLowerAscii in ["y", "yes"]
```
`confirmTtsCost(chars, modelId, isTty, autoYes, readLineFn)`: `chars <= 0` or unknown model price = unknown estimate.

**HTTP call + atomic write + error shape** (lines 48-65):
```nim
  if apiKey == "": return (false, "ElevenLabs requires ELEVENLABS_API_KEY env var or config.toml [elevenlabs]")
  try:
    let (code, body) = http.postMultipart(url, ..., [(key: "xi-api-key", val: apiKey)])
    if code notin 200 .. 299:
      return (false, &"ElevenLabs returned HTTP {code}")      # status only, no headers (T-22-02)
    writeFile(outPath & ".tmp", body)
    moveFile(outPath & ".tmp", outPath)                         # atomic (T-22-05)
    return (true, "")
  except CatchableError as e:
    return (false, e.msg)
```
Header `xi-api-key` only; never in URL/body/log. Cost gate must be called before the first `http.post` (T-22-04; Phase 22 does it in `enhance()` at provider.nim lines 195-200, then returns `err = "ElevenLabs cost not confirmed"`).

---

### `src/http_client.nim` (modify: headers on `post`/`get`)

**Analog:** `postMultipart` in the same file (lines 34-39, 55-70, 94-101).

Base method, real impl, mock impl pattern to extend `post` and `get` with `extraHeaders: openArray[tuple[key, val: string]] = @[]`:
```nim
method postMultipart*(c: HttpClientLike, ..., extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse {.base.} =
  raise newException(CatchableError, "abstract")
# Real:
  var hdrs = newHttpHeaders()
  for (k, v) in extraHeaders: hdrs[k] = v
  c.inner.headers = hdrs
  try:
    let resp = c.inner.post(url, multipart = mp)
    result = (resp.code.int, resp.body)
  finally:
    c.inner.headers = newHttpHeaders()  # never leak API-key headers to later requests
# Mock:
  c.calls.add (meth: "POST_MULTIPART", url: url, body: ...)
  c.lastHeaders = @extraHeaders
  result = c.lookup("POST", url)
```
Existing `post` (lines 48-53) sets only Content-Type and resets after; add the key header into the same `newHttpHeaders({...})` and move the reset into `finally`. Keep existing positional callers compiling (new param is defaulted, last). Note the mock currently records `calls` with meth "POST" for `post`; set `lastHeaders` there too. Binary bodies are fine (Nim strings).

---

### `src/audio/ffmpeg_chain.nim` (modify: expose subprocess helper)

`ffBase()` and `runFf()` are private (lines 23-28):
```nim
proc ffBase(): string = quoteShell(ffmpegBin()) & " -hide_banner -nostats -y"
proc runFf(args: string): bool =
  let (_, code) = execCmdEx(ffBase() & " -loglevel error " & args)
  code == 0
```
Export both (add `*`) or add `runFfArgs*`. Voice code then builds clip normalization (`-i clip.wav -ac 1 -ar 24000 -f s16le clip.raw`, `-af atempo=...`) the same way as `resampleTo48k` (lines 223-228): every path/filter through `quoteShell`. Reuse as-is: `probeAudio`, `buildLinearLoudnessFilter`, `runLoudnormTwoPassSubprocess` (lines 184-211, D-12), `resampleFromWav`.

---

### `src/voice/mix.nim` (pure FFmpeg command builders: duck / replace / track)

**Analog:** `src/audio/render.nim` `buildMuxCmd` (lines 12-43) and `buildAudioOnlyCmd`/`writeAudioOnly` (lines 66-83).

Pattern: pure string function, head built from `quoteShell(ffmpegBin()) & " -hide_banner -loglevel error -y -i " & quoteShell(video) ...`, `-c:v copy`, container-dependent codec:
```nim
  let ext = outputPath.splitFile.ext.toLowerAscii
  let mp4Family = ext in [".mp4", ".m4v", ".mov", ".m4a"]
  let kbps = aacBitrateK(channels)
  let audioCodec = if mp4Family: &" -c:a aac -b:a {kbps}k" else: ""
  ... " -map 0:v? -map 1:a" & extra & " " & quoteShell(outputPath)
  let encoder = if ext == ".webm": &"libopus -b:a:{t} 160k" else: &"aac -b:a:{t} {kbps}k"
```
- `replace`: call `buildMuxCmd(video, narrationWav, out)` with `trackCount = 1` (all audio replaced); reuse `muxEnhancedAudio` (lines 45-64) including its retry-without-subtitles-and-warn fallback.
- `track`: new builder, `-map 0 -map 1:a -c copy -c:a:<n> aac ...` with `<n>` = `probeAudio(video).audioTracks`; copy the `.webm -> libopus` rule above.
- `duck`: `-filter_complex` string from RESEARCH "FFmpeg graphs" (sidechaincompress, `amix=...:normalize=0`), wrapped with `quoteShell`, same `extra`/`keepExtra` handling. Narration is NOT shifted by `audioStartOffset` (RESEARCH Pitfall 8).
- Audio-only output: reuse `writeAudioOnly(narrationWav, finalOut)` unchanged (D-09).

---

### `src/voice/timing.nim` (pure placement planner + PCM assembly)

**Analog (style only):** `chunkBounds*` in `src/audio/ffmpeg_chain.nim` (lines 270-292): a pure, exported function over numbers, with a doc comment spelling out edge rules, unit-tested without running FFmpeg. No existing PCM assembler; take `planPlacement` and the byte-buffer assembly from RESEARCH Patterns 1-2 (integer ms, durations injected, tempo rounded to 3-4 decimals before building `atempo=`).

---

### `src/voice/script.nim` (parsers) and `src/voice/catalog.nim`

**No reader analog.** Transcript JSON shape to read back: `src/transcript/formats.nim` `exportJSON` lines 118-167 writes `captions[]` objects with keys `text`, `start_ms`, `end_ms`, `speaker`, `speaker_changed` (plus top-level `language`, `duration_ms`, `words[]`). SRT/VTT writers (formats.nim lines 17-115) define what must round-trip: SRT lines prefixed `- Speaker N: ` (line 43), low-confidence words suffixed `[?]` (lines 54, 111), VTT `<v Speaker{N}>` tags (line 100).

Style to copy: pure `proc parseX*(content: string): seq[ScriptLine]`, `std/json` for JSON (as `ffmpeg_chain.nim` line 196 `parseJson(...)`, key access via `m["x"].getStr`), `try/except CatchableError` around parsing.

`catalog.nim`: atomic `.part`/`.tmp` then `moveFile` per `elevenlabs.nim` lines 60-62; network only via `HttpClientLike` (`get` for `voices.json`) and an injectable download proc for big files; `HONEYCLIP_VOICES_URL`/`HONEYCLIP_VOICES_DIR` env overrides follow the `HONEYCLIP_ELEVENLABS_URL` precedent (elevenlabs.nim lines 11-15).

---

### `src/config.nim` (modify)

**Analog:** same file.

Section type + field on root (lines 16-21), resolver with env first then TOML in try/except (lines 63-71):
```nim
  ElevenlabsSection* = object
    apiKey*: string
  HoneyclipConfig* = object
    api*: ApiSection
    elevenlabs*: ElevenlabsSection

proc resolveElevenlabsKey*(pathOverride: string = ""): string =
  result = getEnv("ELEVENLABS_API_KEY")
  if result == "":
    try:
      result = loadConfig(pathOverride).elevenlabs.apiKey
    except CatchableError:
      result = ""
```
Add `VoiceoverSection* = object  voice*, dataDir*, piper*: string` and `voiceover*: VoiceoverSection`; add `resolveVoiceoverVoice` / `resolveVoicesDir` (env `HONEYCLIP_VOICES_DIR`, then config, then platform default using the `when defined(windows)` split from `configPath()` lines 23-34). The unit test "secret never co-occurs with log calls in config.nim" (unit_audio.nim lines 69-73) greps `src/config.nim` for `apiKey`/`ELEVENLABS_API_KEY` near log calls, so keep new code free of that.

---

### `src/main.nim` and `src/cli.nim` (registration)

- `src/main.nim` line 10: add `voiceover as voiceoverCmd` to the `import cmds/[...]` list (alias style as `enhance as enhanceCmd`).
- `src/main.nim` lines 23-43: add `("voiceover", voiceoverCmd.main),` to `cmdHandlers` (alphabetical, after `transcript`).
- `src/main.nim` ~line 364: add a `voiceover` line to the usage text next to `enhance` (line 364 format: `  enhance     Enhance audio quality ...`).
- `src/cli.nim` line 12: add `("voiceover", "Generate AI voice-over narration from text or subtitles"),` to the same tuple table as `("enhance", ...)`.

---

### `honeyclip.nimble` (modify `test` task)

Lines 59-64: add one line in **both** branches:
```nim
    exec &"nim c {flags} --gcc.exe:\"{gcc}\" --gcc.linkerexe:\"{gcc}\" --path:src -r tests/unit_voice"   # windows
    exec &"nim c {flags} --path:src -r tests/unit_voice"                                                 # else
```

---

### `tests/unit_voice.nim` (unit)

**Analog:** `tests/unit_audio.nim`

Style: `import std/[unittest, json, os, strutils, osproc, strformat]`, then `import ../src/<module>` per suite, one `suite "..."` per concern, `check`/`expect`. Run from repo root (fixtures read as `tests/fixtures/...`; `readFile("src/config.nim")`).

Copy these shapes:
- Cost gate truth table (lines 222-242): autoYes, `<= $1` non-TTY ok, `> $1` non-TTY denied, TTY `y`/`n` via `proc(): string = "y"`, EOF `raise newException(EOFError, "EOF")` counts as no, unknown estimate never auto-approved.
- Provider truth table (lines 288-318): `expect ValueError`, `try/except ValueError as e: check "..." in e.msg` for error text (assert text contains `--download-voice` and both install hints), `fromAuto` flags.
- MockHttpClient (lines 4-37 and the `elevenlabs provider` suite at line 244): `m.register("POST", "/text-to-speech", 200, bytes)`, `m.lastHeaders[0].key == "xi-api-key"`, `m.callCount("POST", ...)`; assert 0 calls when cost gate denies.
- Config (lines 41-73): temp dir `getTempDir() / "honeyclip_unit_voice_cfg"`, `setup`/`teardown` with `delEnv`, `loadConfig` TOML written inline.
- Pure command-string pins for `buildPiperCmd`, `buildDuckMixCmd`, `buildTrackCmd`, `ttsUrl`, `voicesUrl`; `planPlacement` tables; parsers on string fixtures.

Fixtures dir `tests/fixtures/` (existing `audio_stats.json`, `elevenlabs_isolator_response.bin`): add `voices_small.json`, sample `.srt/.vtt/.json/.txt`, raw PCM response.

---

### `tests/test_voice.py` (e2e)

**Analog:** `tests/test_audio.py`

Copy wholesale and adapt:
- Header docstring + `find_binary()` (lines 31-36), `find_ffmpeg()` (lines 39-49), `probe()` (lines 52-67).
- `MockElevenLabs` (lines 70-103): localhost `ThreadingHTTPServer`, records `(self.path, self.headers.get("xi-api-key"))`, URL `http://127.0.0.1:{port}/v1` fed via `HONEYCLIP_ELEVENLABS_URL`; change the response to raw PCM and add a `GET /v2/voices` handler (note the mock URL ends in `/v1`; voices URL swaps to `/v2`, so root the mock above `/v1` or let the handler accept both).
- Stub-engine approach (lines 114-190): Phase 22 shadows `python3` with a `.cmd`/`sh` launcher on PATH and a stub module; for Piper, use `HONEYCLIP_PIPER` pointing at a tiny launcher script (same `.cmd` on `os.name == "nt"` / `#!/bin/sh` + `chmod(0o755)` pattern, lines 167-174) that reads stdin and writes a sine WAV to the `-f` path.
- Env isolation (lines 192-215): pop `ELEVENLABS_API_KEY`/URL, point `APPDATA`/`XDG_CONFIG_HOME`/`HOME`/`USERPROFILE` at an empty temp dir, set `HONEYCLIP_FFMPEG`; add `HONEYCLIP_VOICES_DIR` and `HONEYCLIP_PIPER`.
- `run_*` helper with `stdin=subprocess.DEVNULL` (non-TTY, so cost-gate denial is testable), `encoding="utf-8", errors="replace"` (lines 217-221).
- CLI-surface tests (lines 235-258): help text lists flags, unknown flag -> 2, bad enum -> 2, missing input -> 1, inapplicable knob -> 2 with the flag name in stderr.
- Register in `tests/test.py` after line 765 following the Phase 22 block (lines 759-765):
```python
    # Phase 23 - voice-over subcommand
    print("\nRunning Phase 23 voice-over E2E...")
    voice_result = subprocess.run(
        [sys.executable, str(Path(__file__).parent / "test_voice.py")],
        capture_output=False)
    if voice_result.returncode != 0:
        sys.exit(voice_result.returncode)
```

## Shared Patterns

### Subprocess safety (T-22-03)
**Source:** `src/audio/deepfilter.nim` lines 38-42, `src/audio/ffmpeg_chain.nim` throughout
**Apply to:** every file that builds a command (`piper.nim`, `mix.nim`, `timing.nim` clip conversion, `voiceover.nim`)
Every path and every filter string goes through `quoteShell`; command construction is a pure `build*Cmd` function pinned by a unit test; only the Piper script text is sent via `execCmdEx(cmd, input = text)` stdin. FFmpeg resolved via `ffmpegBin()` / `findExeOnPath` (`src/util/exe.nim` lines 8-58, never cwd).

### Cost gate before any HTTP (T-22-04) and key hygiene (T-22-02)
**Source:** `src/audio/elevenlabs.nim` lines 28-46, 48-65; `src/audio/provider.nim` lines 195-200
**Apply to:** `elevenlabs_tts.nim`, `voiceover.nim`
Gate then HTTP; key only as `xi-api-key` header; errors carry status only; `alwaysWarn` (unhideable by `-q`) when auto selects the upload path.

### Temp files and atomic writes (T-22-05, WR-07)
**Source:** `enhance.nim` lines 184-189; `elevenlabs.nim` lines 60-62; `src/analyze/audio_enhance.nim` line 33 `createPrivateTempDir`
**Apply to:** `voiceover.nim`, `catalog.nim`, `elevenlabs_tts.nim`
Private temp dir with `defer: removeDir`; write `<name>.tmp`/`.part`, then `moveFile`.

### Error/exit-code convention
**Source:** `enhance.nim` lines 137-247
**Apply to:** `voiceover.nim`
Usage errors -> exit 2 (`stderr.writeLine`, help text); runtime errors -> `Error! ...` on stderr and exit 1; `warning` (honors `-q`) for non-fatal; `info` for the final output line; `debug` for diagnostics (`../log`).

### Testability via injection
**Source:** `resolveProvider(..., dfAvailable: bool)` (provider.nim lines 39-77), `readLineFn` param (elevenlabs.nim line 29), `HttpClientLike`/`MockHttpClient` (http_client.nim)
**Apply to:** `provider.nim` (`piperAvailable`, `voiceInstalled`), cost gate, `planPlacement` (durations as input), download proc seam.

## No Analog Found

| File / piece | Role | Data Flow | Reason |
|------|------|-----------|--------|
| SRT/VTT reader in `src/voice/script.nim` | parser | transform | `formats.nim` only writes; use RESEARCH "Script parsing" edge-case list |
| `planPlacement` + PCM assembly in `timing.nim` | planner | batch | No timeline-placement code exists; use RESEARCH Patterns 1-2 (style analog: `chunkBounds`) |
| Voice catalog / md5 download in `catalog.nim` | service | file-I/O | No downloader exists in repo; use RESEARCH "Voice catalog and download" |
| Multi-input `-filter_complex` sidechain graph | utility | transform | Only closest is `buildJoinChannelsCmd` (ffmpeg_chain.nim lines 240-257, `amerge` with `quoteShell(filter)`) and `reassembleWithCrossfade` (lines 337-356, builds `fc` list joined with `;`) for graph-string construction style |

## Metadata

**Analog search scope:** `src/cmds`, `src/audio`, `src/analyze`, `src/util`, `src/transcript`, `src/config.nim`, `src/http_client.nim`, `src/main.nim`, `src/cli.nim`, `tests/`, `honeyclip.nimble`
**Files read:** 14
**Pattern extraction date:** 2026-12-11
**Gotchas for the planner:** `runFf`/`ffBase` are private in `ffmpeg_chain.nim`; `readAnswer` is private in `elevenlabs.nim`; `pythonExe` is private in `deepfilter.nim`; `HttpClientLike.post`/`get` have no headers parameter yet (Wave 0 change); unit tests read files relative to the repo root (`tests/fixtures/...`, `src/config.nim`).
