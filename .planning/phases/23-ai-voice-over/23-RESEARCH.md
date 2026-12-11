# Phase 23: AI Voice-over - Research

**Researched:** 2026-12-11
**Domain:** Local TTS (Piper) + ElevenLabs TTS API, timeline placement, FFmpeg ducking, in a Nim CLI
**Confidence:** MEDIUM-HIGH (Piper CLI forms and ElevenLabs details verified from current docs/source; Piper console-script name and legacy-binary flags partly ASSUMED)

<user_constraints>
## User Constraints (from CONTEXT.md)

### Locked Decisions
- **D-01:** Inputs are a plain `.txt` file (one continuous read) and timed files: SRT, VTT, and honeyclip's transcript JSON (`src/transcript/formats.nim` `exportJSON` shape). In timed mode each line starts at its timestamp.
- **D-02:** Overrun (a line's speech is longer than the gap to the next line's start): time-stretch that line faster, up to a cap of about 1.25x. If it still overruns, push later lines back and print a warning listing every line that moved and by how much.
- **D-03:** Underrun (speech is shorter than its slot): fill the rest with silence. Lines stay anchored to their timestamps; speech is never slowed to fill a slot.
- **D-04:** `voiceover` does not transcribe. Given a video with no script, it errors and points the user to `honeyclip transcript`, whose output they can edit and pass back in.
- **D-05:** Default local engine is **Piper**, run as an external program (standalone binary, ONNX voice files, no Python). honeyclip does not bundle it.
- **D-06:** `--backend=auto|local|elevenlabs` (default `auto`), mirroring Phase 22: auto uses Piper if it is installed and the voice is available, else ElevenLabs if a key is configured, else exits 1 with install instructions for both. An explicit `--backend` never falls back.
- **D-07:** **ElevenLabs TTS** is the API backend in this phase. It reuses `ELEVENLABS_API_KEY` / the `[elevenlabs]` config.toml section (`resolveElevenlabsKey`), the `HttpClientLike` seam, and the cost-gate rules from Phase 22 (auto-allow up to $1, prompt on a TTY above that, refuse on non-TTY without `--yes`, never auto-approve an unknown estimate). The cost estimate is per character, not per minute.
- **D-08:** English first. Other languages work if the chosen voice supports them, but they are not tested or tuned in this phase.
- **D-09:** Default output is the narration audio file: WAV, or the format `-o` names (same rule as `enhance --audio-only`). `--video <file>` mixes the narration into that video and writes a new video (video stream copied).
- **D-10:** With `--video`, the default is to **duck** the original audio: it stays, lowered while narration plays (sidechain-style), and comes back up in the gaps.
- **D-11:** `--mix duck|replace|track` (default `duck`): `replace` swaps the original audio for the narration, and `track` keeps the original audio untouched and adds the narration as an extra audio track.
- **D-12:** The narration is loudness-normalized with the Phase 22 step (one linear gain to -16 LUFS plus the -2 dB limiter: `buildLinearLoudnessFilter` / `runLoudnormTwoPassSubprocess`), so it matches enhanced audio.
- **D-13:** Piper voice models are downloaded **only on request**: `honeyclip voiceover --download-voice <name>` shows the size, then fetches the voice into honeyclip's data folder. Nothing downloads automatically. A missing voice is an error that names this command.
- **D-14:** `--voice` takes the backend's own names (Piper voice names such as `en_US-lessac-medium`; ElevenLabs voice names or IDs). `--list-voices` lists what is available for the chosen backend: installed and downloadable Piper voices, or the account's ElevenLabs voices.
- **D-15:** Default voice when `--voice` is omitted: one fixed, well-rated English Piper voice (the researcher picks it). It can be overridden with `[voiceover] voice` in config.toml.
- **D-16:** Style controls: `--speed` (supported by every backend) plus backend-specific knobs: Piper's noise and length scales, and ElevenLabs stability/style. A knob that doesn't apply to the active backend is rejected with a clear message (not silently ignored), the same way Phase 22 handled `--voice-isolation` on non-ElevenLabs backends.

### Claude's Discretion
- Exact flag names for the engine-specific knobs, and whether they are separate flags or a `--tts-opt key=value` form.
- Duck depth, attack and release defaults for `--mix duck`, and whether to expose a `--duck-db` flag.
- The overrun speed cap's exact value (around 1.25x) and whether it's a flag.
- Internal structure of the provider (`VoiceProvider` object variant mirroring `AudioProvider` / `BrollProvider`).
- How `.txt` input is split into synthesis units (by paragraph or sentence) to keep each engine call small.

### Deferred Ideas (OUT OF SCOPE)
- Voice cloning; auto-transcribing inside `voiceover`; multilingual tuning and per-language tests; a second local engine (Kokoro) or OS voices; SSML / script markup for pauses and emphasis.
</user_constraints>

<phase_requirements>
## Phase Requirements

| ID | Description | Research Support |
|----|-------------|------------------|
| VOICE-01 | Generate voice-over narration from text/transcript | Script parsers (txt/SRT/VTT/JSON), unit splitting, deterministic placement planner, raw-PCM timeline assembly |
| VOICE-02 | Voice-over uses local TTS engine | Piper detection + invocation (both the new `piper-tts` CLI and the legacy binary), voice download with md5 check |
| VOICE-03 | User can select voice style/model | `--voice`, `--list-voices`, `--download-voice`, `--speed`/`--length-scale`/`--noise-*`, ElevenLabs `voice_settings` |
</phase_requirements>

## Summary

**Piper distribution changed, and this matters for D-05 ("standalone binary, no Python").** `rhasspy/piper` was archived read-only on 2025-10-06; development moved to `OHF-Voice/piper1-gpl` (GPL-3.0). The new project ships **only Python wheels + sdist on GitHub releases** (latest v1.9.1, 2026-12-11; win_amd64, macOS x86_64/arm64, manylinux x86_64/aarch64 wheels), published to PyPI as `piper-tts`. No standalone zip/tarball is attached. The last standalone binaries are the archived rhasspy release `2023.11.14-2` (linux x86_64 26.5 MB, linux aarch64 26.0 MB, macOS x64/aarch64 19.1 MB, windows_amd64 22.5 MB). [VERIFIED: github.com/rhasspy/piper, api.github.com releases for both repos] So "installed Piper" realistically means either (a) the frozen 2023.11.14-2 binary on PATH, or (b) `pip install piper-tts`. honeyclip must treat Piper as an external command and support both invocation shapes through one flag subset that both accept.

**The compatible flag subset** (accepted by the new Python CLI incl. underscore aliases, and by the legacy binary): `-m <model.onnx>`, `-f <out.wav>` (also `--output_file`), `--length_scale F`, `--noise_scale F`, `--noise_w F` (new CLI also accepts `--noise-w-scale`), `--sentence_silence F`, `-s/--speaker N`, text on **stdin**. The new CLI (verified from `src/piper_tts/__main__.py`) reads stdin line by line, strips lines and skips blank ones; the legacy binary reads stdin as text. Legacy-binary flag names are ASSUMED from training knowledge (its docs page was not fetchable). Recommended design: one Piper process per synthesis unit, text on stdin as a single line, `-f` to a temp WAV. All voice management (list, download, md5) is done by honeyclip itself from the public `rhasspy/piper-voices` Hugging Face repo, so it does not depend on which Piper flavor is installed.

**ElevenLabs TTS**: `POST {base}/v1/text-to-speech/{voice_id}?output_format=pcm_24000`, JSON body `{text, model_id, voice_settings{stability, similarity_boost, style, speed, use_speaker_boost}}`, header `xi-api-key`. List price $0.08 per 1K characters (Multilingual v2 and v3), $0.04 per 1K (Flash/Turbo). Per-request character limits: multilingual_v2 10,000, flash_v2_5 40,000, v3 5,000. Voices list: `GET /v2/voices` (paged, `has_more`/`next_page_token`).

Placement should NOT use a giant `adelay`/`amix` filtergraph (command-line length on Windows, N inputs). Instead normalize each synthesized clip to raw mono s16le at a fixed rate (24000 Hz) with an FFmpeg subprocess, measure duration from byte length, run a **pure placement planner** (ms integers, unit-testable, no TTS needed), and assemble the narration timeline in Nim by writing clips into a sample buffer at computed offsets, then write one WAV. Only the final mix (`--video`) needs an FFmpeg filtergraph (2-3 inputs, fixed size).

**Primary recommendation:** Piper via external command (`HONEYCLIP_PIPER` env, then `piper` on PATH, then `python -m piper_tts`), default voice `en_US-lessac-medium` (63 MB), honeyclip-managed voice downloads verified by md5 from `voices.json`, ElevenLabs `pcm_24000` output, pure `planPlacement` + Nim PCM assembly, `sidechaincompress=threshold=0.03:ratio=4:attack=15:release=300` for ducking (measured about -12 dB).

## Architectural Responsibility Map

| Capability | Primary Tier | Secondary Tier | Rationale |
|------------|-------------|----------------|-----------|
| Script parsing (txt/SRT/VTT/JSON) | honeyclip (Nim, pure) | - | Pure string -> `seq[ScriptLine]`, unit-testable |
| Unit splitting, placement planning | honeyclip (Nim, pure) | - | Deterministic integer-ms math; durations injected |
| Speech synthesis (local) | External Piper process | honeyclip subprocess wrapper | Engine is external, never bundled (D-05) |
| Speech synthesis (cloud) | ElevenLabs HTTP API | `HttpClientLike` seam | Reuses Phase 22 key/cost-gate/seam |
| Voice catalog + download + integrity | honeyclip (Nim) | Hugging Face HTTPS | Independent of Piper flavor; md5 from voices.json |
| Clip normalization, atempo, loudness, mux/duck | External FFmpeg subprocess | honeyclip command builders | Matches Phase 22 (AR-22-01); filters not in linked-lib allowlist, not needed |
| Timeline assembly | honeyclip (Nim, PCM buffer) | - | Avoids huge filtergraph and Windows cmdline limit |
| Cost gate | honeyclip | TTY | Per-character variant of `confirmElevenlabsCost` |

## Standard Stack

### Core
| Component | Version | Purpose | Why Standard |
|-----------|---------|---------|--------------|
| Piper (`piper-tts` pip, or legacy 2023.11.14-2 binary) | piper-tts 1.9.1 (2026-12-11) / 2023.11.14-2 | Local neural TTS | Locked (D-05). New: GPL-3.0 Python package. Legacy: frozen self-contained binaries. [VERIFIED: github.com/OHF-Voice/piper1-gpl releases; rhasspy/piper releases] |
| `rhasspy/piper-voices` on Hugging Face | n/a (data) | Voice models (.onnx + .onnx.json) and `voices.json` catalog | Piper's canonical voice repo [VERIFIED: huggingface.co API fetch] |
| ElevenLabs TTS API | v1 `text-to-speech` | Cloud backend | Locked (D-07) [CITED: elevenlabs.io/docs/api-reference/text-to-speech/convert] |
| External FFmpeg (`ffmpegBin()`) | any with sidechaincompress/atempo/amix `normalize` (FFmpeg 4.4+) | Clip normalize, atempo, loudness, mux/duck | Phase 22 pattern; local FFmpeg 9.0 verified to have all filters [VERIFIED: ffmpeg -filters] |
| Nim stdlib | 2.2.2+ | `std/md5`, `std/json`, `std/httpclient` (via `http_client`), `std/osproc`, `std/parseutils` | No new Nim dependencies needed |

### Supporting
| Component | Purpose | When |
|-----------|---------|------|
| `src/http_client.nim` (`HttpClientLike`, `MockHttpClient`) | HTTP seam for ElevenLabs + voices.json | All network code; offline tests |
| `src/audio/ffmpeg_chain.nim` | `ffBase`-style subprocess, `probeAudio`, `buildLinearLoudnessFilter`, `runLoudnormTwoPassSubprocess`, `resampleFromWav` | D-12 loudness; reuse `runFf`-like helper (it is currently private: export or add a thin `runFfArgs`) |
| `src/audio/render.nim` | `writeAudioOnly` for `-o` format rule (D-09) | Audio-only output |

### Alternatives Considered
| Instead of | Could Use | Tradeoff |
|------------|-----------|----------|
| Per-unit Piper process | Piper `--output-dir` + `--input-file` batch (new CLI only) | Faster (one model load) but filenames are timestamp/text based and legacy binary lacks it; revisit if per-line startup cost hurts (see Open Questions) |
| Nim PCM timeline assembly | One FFmpeg filtergraph with N `adelay` + `amix` | Command length on Windows (~32K cmd limit) and N-input amix scaling; rejected |
| `sidechaincompress` ducking | `volume=...:enable='between(t,..)'` windows | Deterministic but abrupt, no attack/release; D-10 says sidechain-style |

**Installation (user-side, documented not executed):**
```bash
pip install piper-tts          # new distribution (GPL-3.0)
# or unpack the legacy standalone release (archived):
# https://github.com/rhasspy/piper/releases/tag/2023.11.14-2  (piper_windows_amd64.zip, 22.5 MB)
```
**Version verification:** versions above read from the GitHub releases API on 2026-12-11. The phase installs no packages itself.

## Package Legitimacy Audit

This phase installs no external packages into the project (no new nimble dependency). Piper is an external program the user installs. Recommended tags:

| Package | Registry | Age | Source Repo | slopcheck | Disposition |
|---------|----------|-----|-------------|-----------|-------------|
| `piper-tts` | PyPI | active 2025-2026 | github.com/OHF-Voice/piper1-gpl | not run (nothing installed by phase) | `[ASSUMED]` that PyPI name is `piper-tts` as stated in the repo README ("pip install piper-tts"); user-installed, documented in README/error text only |

**Packages removed:** none. **Flagged:** none. Because honeyclip only prints install instructions, no planner checkpoint is needed.

## Architecture Patterns

### System Architecture Diagram

```
CLI args --> parse flags/validate knobs vs backend (reject inapplicable, D-16)
   |
   +-- --list-voices / --download-voice --> VoiceCatalog (voices.json via HttpClientLike) --> size shown --> download+md5 --> data dir
   |
   v
script file --> detect by ext/content --> parseTxt | parseSrt | parseVtt | parseTranscriptJson
   |                                       => seq[ScriptLine(startMs, text)] (txt: startMs = -1 => sequential)
   v
splitUnits (paragraph -> sentence, <= maxChars) => seq[Unit(text, lineIdx)]
   v
resolveProvider(backend, key, piperAvailable, voiceInstalled) -> VoiceProvider{vpPiper | vpElevenlabs}
   v
[cost gate: chars * $/char]  (ElevenLabs only; BEFORE any HTTP)
   v
for each unit: synth -> temp file (Piper WAV | EL pcm_24000)  --ffmpeg--> clip.raw (s16le mono 24k) -> durationMs
   v
planPlacement(durations, startMs, cap=1.25)  [PURE]  -> Placement(startMs, tempo, movedBy) + warnings
   v
apply atempo to overrun clips (ffmpeg on raw) -> assemble PCM buffer at sample offsets -> narration.wav
   v
loudness (probe + buildLinearLoudnessFilter, D-12) -> narration_norm.wav
   v
no --video: writeAudioOnly(-o)           --video: mix duck|replace|track -> ffmpeg mux (video -c:v copy)
```

### Recommended Project Structure
```
src/voice/
  script.nim      # ScriptLine, parseTxt/parseSrt/parseVtt/parseTranscriptJson, detectFormat, splitUnits (pure)
  timing.nim      # planPlacement (pure), Placement, overrun warnings, assembleTimeline (PCM)
  piper.nim       # findPiper, buildPiperCmd (pure), runPiper, voice paths
  catalog.nim     # parseVoicesJson, voiceFiles, sizes, md5 verify, downloadVoice (seam)
  elevenlabs_tts.nim  # elevenlabsTtsUrl, buildTtsBody (pure), estimateTtsCost, confirmTtsCost, synth, listVoices
  provider.nim    # VoiceProvider variant, resolveProvider(forceBackend, key, piperAvail, voiceInstalled)
  mix.nim         # buildDuckMixCmd / buildReplaceCmd / buildTrackCmd (pure strings)
src/cmds/voiceover.nim
tests/unit_voice.nim   tests/test_voice.py
```
Add `unit_voice` to the `nimble test` task (both Windows and non-Windows branches, `--path:src`, as `unit_audio`). Register in `src/main.nim` import list + command table, and `src/cli.nim` description table.

### Pattern 1: Pure placement planner (answers open question 6)
**What:** All timing logic is a pure function over integer milliseconds. TTS durations are *inputs*, so tests need no engine.
```nim
type
  Slot* = object
    startMs*: int64          # requested start (from the script)
    durMs*: int64            # natural synthesized duration (injected)
  Placement* = object
    idx*: int
    startMs*: int64          # actual start
    tempo*: float            # 1.0 or in (1.0, cap]
    endMs*: int64            # startMs + durMs/tempo
    movedMs*: int64          # actualStart - requestedStart (>0 => pushed back)

proc planPlacement*(slots: openArray[Slot]; cap = 1.25): seq[Placement] =
  var cursor = 0'i64
  for i, s in slots:
    let start = max(s.startMs, cursor)
    let nextStart = if i + 1 < slots.len: slots[i+1].startMs else: high(int64)
    var tempo = 1.0
    if nextStart != high(int64) and start + s.durMs > nextStart:
      let avail = nextStart - start
      tempo = if avail <= 0: cap else: min(cap, s.durMs.float / avail.float)
      tempo = max(tempo, 1.0)
    let endMs = start + int64(round(s.durMs.float / tempo))
    result.add Placement(idx: i, startMs: start, tempo: tempo, endMs: endMs,
                         movedMs: start - s.startMs)
    cursor = endMs
```
Rules: tempo only ever >= 1.0 (D-03: never slow); a line is "moved" when `movedMs > 0`; the warning lists `idx`, requested timestamp and `movedMs` for each (D-02 / specifics). Round tempo to 3 decimals before building the `atempo` string so tests are stable. Text mode: `startMs` = running cursor + paragraph gap (suggest 400 ms between paragraphs, sentence gaps via Piper `--sentence_silence 0.2`), i.e. use the same planner with `startMs` = cursor so nothing overlaps.

### Pattern 2: Clip normalization and PCM assembly
Each synth output is converted by FFmpeg to raw PCM so Nim never parses WAV/MP3:
`ffmpeg -y -i clip.wav -ac 1 -ar 24000 -f s16le clip.raw` (apply `-af atempo=1.1234` in the same call once tempo is known; run a first call without it to get duration = bytes / 2 / 24000). For ElevenLabs request `output_format=pcm_24000` and write the body directly as raw s16le (no MP3 decode, no probing). Assembly: allocate `seq[int16]`/byte buffer of length `max(endMs) * 24`, copy each clip at `startMs * 24` samples (24 samples per ms at 24 kHz, integer exact), write a 44-byte WAV header (mono, 24000, 16-bit) or feed the raw file to FFmpeg with `-f s16le -ar 24000 -ac 1 -i narration.raw`. Writing raw + letting FFmpeg wrap it is the least code.

### Pattern 3: Provider variant mirroring `AudioProvider`
```nim
type
  VoiceProviderKind* = enum vpLocal, vpElevenlabs
  VoiceProvider* = object
    fromAuto*: bool
    case kind*: VoiceProviderKind
    of vpLocal: piperCmd*: string; modelPath*: string
    of vpElevenlabs: apiKey*: string
proc resolveProvider*(forceBackend, apiKey: string; piperAvailable, voiceInstalled: bool): VoiceProvider
```
Inject `piperAvailable` and `voiceInstalled` (same trick as `dfAvailable` in `src/audio/provider.nim`). Rules: explicit `local` raises ValueError naming `--download-voice` (voice missing) or the Piper install line (binary missing); explicit `elevenlabs` raises without key; `auto`: local if both available; else ElevenLabs if key (call `alwaysWarn` that text is uploaded, as Phase 22 did, since -q must not hide an upload); else error listing both install paths. No fallback after an explicit choice.

### Pattern 4: Piper command construction (pure, quoteShell everywhere)
```nim
proc buildPiperCmd*(exe, model, outWav: string; lengthScale, noiseScale, noiseW: float;
                    sentenceSilence: float): string =
  # exe is already a quoted prefix (like whichDeepFilter): quoteShell(path) or `quoted python -m piper_tts`
  result = exe & " -m " & quoteShell(model) & " -f " & quoteShell(outWav)
  if lengthScale > 0: result.add &" --length_scale {lengthScale:.3f}"
  if noiseScale >= 0: result.add &" --noise_scale {noiseScale:.3f}"
  if noiseW >= 0: result.add &" --noise_w {noiseW:.3f}"
  if sentenceSilence > 0: result.add &" --sentence_silence {sentenceSilence:.3f}"
```
Text goes in through `execCmdEx(cmd, input = text)` (stdin), never on the command line (avoids quoting/length problems, T-22-03 style). Set `PYTHONUTF8=1` (`putEnv`) before the spawn so the Python CLI decodes stdin as UTF-8 on Windows (Python's piped stdin otherwise uses the ANSI code page) [ASSUMED standard CPython behavior; cheap and harmless for the legacy binary]. `-m` must point at the `.onnx`; the `.onnx.json` is found next to it (both CLIs look for `<model>.onnx.json`). `--speed S` maps to `--length_scale = 1/S` (length_scale >1 slower) [CITED: piper1-gpl docs/API_PYTHON.md: "higher is slower"]. Default `--length_scale` is the voice's own value, so only pass it when `--speed != 1.0` or the user gave `--length-scale` (explicit `--length-scale` plus `--speed` together: reject as conflicting).

### Pattern 5: ElevenLabs TTS request (reuse seam)
```nim
# POST {elevenlabsBaseUrl()}/text-to-speech/{voiceId}?output_format=pcm_24000
# headers: xi-api-key (only header with secret, T-22-02), Content-Type: application/json
let body = %*{"text": t, "model_id": modelId,
              "voice_settings": {"stability": st, "similarity_boost": 0.75,
                                  "style": sty, "speed": spd, "use_speaker_boost": true}}
```
`elevenlabsBaseUrl()` already returns `https://api.elevenlabs.io/v1` (and honors `HONEYCLIP_ELEVENLABS_URL` for E2E). **Gap:** `HttpClientLike.post(url, body, contentType)` has no extra-headers parameter (only `postMultipart` does). Plan task: add an `extraHeaders` param to `post` (and a `get` with headers for voices listing) on the base class, `RealHttpClient` and `MockHttpClient`, mirroring `postMultipart` (including clearing headers in `finally` and recording `lastHeaders` so tests can assert the key goes only in `xi-api-key`). Do not put the key in URL or logs.
- Model: default `eleven_multilingual_v2` (10,000 chars/request) [CITED: elevenlabs.io/docs/overview/models]; `--model` optional (flash_v2_5 is half price, 40,000 chars). Split units so each request stays under ~4,000 chars (safe for all models incl. v3's 5,000).
- Voice settings: `stability` (default 0.5), `similarity_boost` (0.75), `style` (0), `speed` (1.0), `use_speaker_boost` (true). [CITED: convert endpoint docs]. The documented accepted range for `speed` (about 0.7-1.2) is ASSUMED, not on the fetched page: clamp/validate `--speed` for ElevenLabs to 0.7-1.2 and error clearly otherwise.
- Cost: `chars * 0.00008` for multilingual_v2/v3, `chars * 0.00004` for flash/turbo [CITED: elevenlabs.io/pricing/api, 2026-12-11]. Plans/overage can differ from list price, so label output "~$X (list price)". Count characters of the text actually sent (after splitting, before synthesis). Unknown estimate (0 chars, or unknown model price) is never auto-approved. Add `estimateTtsCost(chars, modelId)` and `confirmTtsCost(chars, modelId, isTty, autoYes, readLineFn)` copying `confirmElevenlabsCost`'s structure; the "<= $1 auto-allow" threshold is unchanged (about 12,500 chars on multilingual_v2).
- Voices: `GET {base_without_v1}/v2/voices?page_size=100` with `xi-api-key`, loop while `has_more` using `next_page_token`; fields `voices[].voice_id`, `voices[].name`. Note `elevenlabsBaseUrl()` ends in `/v1`; the v2 path needs the base with `/v1` swapped for `/v2` (helper). `--voice` accepts name or id: if it matches no `voice_id` in the listing, resolve by case-insensitive name (one extra GET, free); if the arg looks like an id (20-char alphanumeric, ASSUMED) and listing fails, use it as the id.
- Response: raw audio bytes (200); non-2xx -> error with status only, never echo request headers. Write atomically (`.tmp` + `moveFile`) like `elevenlabsIsolate` (T-22-05).

### Anti-Patterns to Avoid
- **Passing text on the command line to Piper.** Quoting/length/encoding hazards; use stdin.
- **Multi-line stdin to one Piper call per unit.** The new CLI treats stdin lines as separate utterances; collapse each unit to one line (replace `\r\n`/`\n` with a space) and keep one process per unit.
- **Building one FFmpeg filtergraph with an `adelay` per line.** Windows command-length limit; use the PCM assembler.
- **Auto-downloading voices or Piper.** D-13: only `--download-voice`.
- **Using `loudnorm` pass 2.** Use the Phase 22 linear-gain + limiter step (D-12).
- **Silently ignoring inapplicable knobs.** Reject (D-16): e.g. `--noise-scale` with elevenlabs, `--stability` with local.

## Don't Hand-Roll

| Problem | Don't Build | Use Instead | Why |
|---------|-------------|-------------|-----|
| Sample-rate/format conversion, MP3/WAV decode, time-stretch | Own DSP / WAV parsers | FFmpeg subprocess (`-f s16le`, `atempo`) | Already the project pattern; WAV headers have variants (LIST chunks, extensible) |
| Pitch-preserving speed-up | Resampling | `atempo` (0.5-2.0 per instance safe; 1.25 cap is well inside) | Preserves pitch |
| Duck envelope | Per-frame gain curve | `sidechaincompress` | Attack/release smoothing built in |
| md5 | Custom | `std/md5` (`toMD5`/`$`) | stdlib |
| JSON | Custom | `std/json` | stdlib; voices.json is large (~260 KB+) |
| Phonemization / TTS | Anything | Piper / ElevenLabs | Locked |
| Loudness | New algorithm | `buildLinearLoudnessFilter` + the measurement part of `runLoudnormTwoPassSubprocess` | D-12 |

**Key insight:** the only genuinely new logic is script parsing, the placement planner, and the voice catalog; everything audio-heavy delegates to FFmpeg.

## Common Pitfalls

### Pitfall 1: Piper "standalone binary" no longer exists for current releases
**What goes wrong:** Docs/error text telling users to download a Piper binary from `rhasspy/piper` point to an archived 2023 release (still works, but frozen and unmaintained).
**How to avoid:** Error text lists both: `pip install piper-tts` and the legacy archive URL; detection order `HONEYCLIP_PIPER` (explicit exe), `findExeOnPath("piper")`, then `python -m piper_tts --version`. Whether the pip package installs a `piper` console script is **not confirmed** (the `__main__.py` only runs as a module) [ASSUMED]; the `python -m piper_tts` probe covers that case. Mirror `whichDeepFilter` (`findExeOnPath` never searches the cwd, CR-02). Probe with `--version` or `--help` and require exit 0 (don't trust `ldd`-style proxies; Phase 22 lesson).
**Warning signs:** `piper --help` exits 0 but synthesis fails (missing espeak-ng data); surface Piper's stderr in the error.

### Pitfall 2: Legacy vs new flag spellings
Use the underscore spellings `--length_scale --noise_scale --noise_w --sentence_silence` (accepted by the new CLI as aliases [VERIFIED] and by the legacy binary [ASSUMED]). Avoid `--input-file`, `--volume`, `--output-dir` (new-only), and `--json-input` (legacy-only). Add a unit test pinning the exact command strings.

### Pitfall 3: `--sentence_silence` inserted after every sentence including the last
The new CLI doc says "added to all but the last sentence"; the `--help` string says "after each sentence". Either way trailing silence is trimmed or measured: after normalizing to raw PCM, optionally strip trailing silence (`silenceremove`) is NOT needed; durations are measured from the file as-is. Keep `--sentence_silence` small (0.2 s) for timed mode so slot fitting isn't skewed.

### Pitfall 4: Windows Python stdin encoding
Non-ASCII text from a UTF-8 file garbles through the ANSI code page. Set `PYTHONUTF8=1` in the child environment [ASSUMED fix; verify in UAT with an accented string].

### Pitfall 5: HttpClientLike lacks headers on `post`/`get`
Needs the seam extension described in Pattern 5 before the TTS client can be written; `MockHttpClient` must record headers (it has `lastHeaders`) and a binary body. Voices catalog GET needs no headers (public HF) but large downloads should not be held through the mock; inject a `downloadFn: proc(url, dest: string): bool` seam for the 63 MB model files and use `HttpClientLike.get` only for `voices.json`.

### Pitfall 6: Huge `voices.json`
It lists every voice (hundreds of KB). Fetch it only for `--list-voices` / `--download-voice` (never during synthesis). For synthesis, locate `<dataDir>/<voice>.onnx` and `.onnx.json` directly. Parse key shape: `key`, `language.code`, `quality`, `num_speakers`, `files{<path>{size_bytes, md5_digest}}`, `aliases` [VERIFIED: huggingface voices.json fetch]. Multi-speaker voices (`num_speakers > 1`): support `-s` (not required in v1; document as unsupported or add `--speaker`).

### Pitfall 7: amix level changes
`amix` divides inputs by N by default and its `normalize=0` option only exists in FFmpeg 4.4+. Always pass `normalize=0` and add FFmpeg version note to errors if the filter graph fails to parse. Ducking also needs both inputs at the same sample rate/layout: `aresample=48000` (or the video's rate) on both before `sidechaincompress`.

### Pitfall 8: A/V offset
`render.nim`'s mux uses `audioStartOffset` + `-itsoffset` to preserve source A/V offset. Narration is anchored to **timeline time zero**, which equals video time zero; do not apply the source audio's start offset to narration, only to the original track in `duck`/`track` modes if its start is nonzero (use `-af adelay`/`-itsoffset` on that input only).

### Pitfall 9: Narration longer than the video
In `--video` modes pick policy: output duration = video duration (`-shortest` with video first, or `apad`/`atrim`). Recommend: truncate narration at video end and warn with the clipped line indices.

### Pitfall 10: ElevenLabs on cost gate ordering
Gate must run after text splitting (chars known) and before the first HTTP call (T-22-04), and before listing voices is fine (free). `--yes` skips gate; non-TTY above $1 refuses.

## Script parsing (answers SRT/VTT edge cases)

Data: `ScriptLine = object startMs, endMs: int64; text: string` (txt: start/end = -1). `parseSrt(content)` / `parseVtt(content)` / `parseTranscriptJson(content)` are pure (string in, lines out) for tests; file reading and format detection (`.srt`/`.vtt`/`.json`/`.txt`, else sniff: `WEBVTT` header, `-->`, leading `{`) in `detectFormat`.

Edge cases to handle (each a unit test):
1. UTF-8 BOM at file start; `\r\n` and lone `\r` newlines.
2. SRT index line may be missing or non-numeric; blocks separated by blank lines (tolerate multiple blank lines, trailing whitespace).
3. Timestamps: SRT `HH:MM:SS,mmm`; accept `.` too; VTT allows `MM:SS.mmm` (hours optional); 1-3 digit fractions (`00:01.5` = 500 ms); arrow with arbitrary spacing; VTT cue settings after the end time (`align:start position:10%`) ignored.
4. VTT: header `WEBVTT` plus optional text; skip `NOTE`, `STYLE`, `REGION` blocks; optional cue identifier line before the timing line.
5. Multi-line cue text joined with a single space; empty cue text skipped.
6. Markup stripping: `<i>`, `<b>`, `<u>`, `<c.class>`, `<v Speaker>` (drop tag; keep text), `<00:00:01.000>` inline timestamps, ASS-style `{\an8}`, then HTML entities (`&amp; &lt; &gt; &nbsp; &quot;`).
7. **honeyclip's own exports must round-trip** (the documented workflow is `transcript` -> edit -> `voiceover`): `exportSRT` prefixes `- Speaker N: ` and appends `[?]` to low-confidence words; strip both (`^-\s*Speaker \d+:\s*` and `\[\?\]`). VTT export writes `<v SpeakerN>` (covered by tag stripping).
8. Out-of-order or overlapping cues: stable-sort by start; planner handles overlap by pushing back. End time < start or missing: ignore the end (planner uses next start). Duplicate identical start times: both kept in order (the second is pushed back).
9. Negative/garbage timestamps: skip the cue with a warning naming the cue index, don't abort.
10. Transcript JSON: read `captions[]` with `text`, `start_ms`, `end_ms` (verified shape in `src/transcript/formats.nim exportJSON`); if `captions` is absent or empty, error with a clear message (the file may be word-only; do not silently group words). Use `std/json`; tolerate missing optional fields. Also strip the same `[?]` marker.
11. `.txt`: split on blank lines into paragraphs, then sentences (`.?!` followed by whitespace; keep abbreviation false-splits acceptable) when a paragraph exceeds the per-unit cap (Piper: ~500 chars; ElevenLabs: ~4,000). Normalize internal newlines to spaces. Empty file: error.
12. D-04: if the input path is a media file (probe by extension `.mp4/.mkv/.mov/.webm/.mp3/.wav/...` or failed UTF-8/no text), error: "voiceover needs a script; run `honeyclip transcript <file>` and pass its output".

## Voice catalog and download (answers open questions 2 and 3)

- Catalog: `https://huggingface.co/rhasspy/piper-voices/resolve/main/voices.json` (raw JSON, `.../raw/main/voices.json` also works). [VERIFIED]
- File URLs: `https://huggingface.co/rhasspy/piper-voices/resolve/main/<path>` where `<path>` is a key of the entry's `files` map, e.g. `en/en_US/lessac/medium/en_US-lessac-medium.onnx` and `.onnx.json` (plus a `MODEL_CARD`, not needed). [VERIFIED]
- Size shown before download = sum of `size_bytes` of the `.onnx` + `.onnx.json` files in voices.json (lessac-medium: 63,201,294 + 4,885 bytes; amy-medium .onnx 63,221,984). [VERIFIED]
- Integrity: each file has `md5_digest` in voices.json; verify with `std/md5` after download, write to `<name>.part` then `moveFile` (atomic, T-22-05 style), delete on mismatch. The HF API also exposes LFS sha256 for the `.onnx` (lessac-medium `5efe09e69902187827af646e1a6e9d269dee769f9877d17b16b1b46eeaaf019f`), but md5-from-voices.json is sufficient and needs a single request.
- Data folder: new `[voiceover]` config section `{voice: string, dataDir: string, piper: string}`; default dataDir `%LOCALAPPDATA%\honeyclip\voices` on Windows, `$XDG_DATA_HOME/honeyclip/voices` (else `~/.local/share/honeyclip/voices`) elsewhere; env `HONEYCLIP_VOICES_DIR` override (also what tests use). Add `VoiceoverSection` to `HoneyclipConfig` in `src/config.nim` with a `resolveVoiceoverVoice`-style accessor; keep the never-log rule.
- Aliases: voices.json entries have `aliases`; resolve a user-provided name via key first, then aliases.
- Installed listing = scan dataDir for `*.onnx` with a sibling `.onnx.json`. `--list-voices` for local backend prints installed (marked) plus downloadable English entries (filter `language.family == "en"` by default; `--list-voices` with a `--lang` filter is optional discretion), with size and quality.
- **Default voice (D-15): `en_US-lessac-medium`.** Reasons: Piper's reference/most-used English voice, 63 MB, single speaker, 22.05 kHz "medium" quality, md5 and size verified in the catalog. Alternatives: `en_US-amy-medium` (63 MB), `en_GB-alan-medium`, `en_US-ryan-high` (larger, higher fidelity; size not verified here). Voice dataset licenses vary per voice (see MODEL_CARD), so document that honeyclip downloads on request only. [Quality ranking is informed by general community usage: ASSUMED]
- TLS: HF redirects to a CDN; `std/httpclient` follows redirects (default 5) and honeyclip is already built with SSL for ElevenLabs. A 63 MB body in memory via `HttpClientLike.get` is acceptable but prefer a streaming `downloadFile`-style function behind an injectable proc for the big files.

## FFmpeg graphs (answers open question 5)

All verified on local FFmpeg 9.0 (gyan build): `sidechaincompress` (options below), `atempo`, `adelay`, `amix` present; the external-FFmpeg model (AR-22-01) means the honeyclip linked-library allowlist is irrelevant, as in Phase 22. Document the same accepted-risk note and keep the allowlist untouched.

`sidechaincompress` options [VERIFIED: `ffmpeg -h filter=sidechaincompress`]: `threshold` 0.000976563-1 (default 0.125, linear), `ratio` 1-20 (default 2), `attack` 0.01-2000 ms (20), `release` 0.01-9000 ms (250), `makeup` 1-64, `knee` 1-8, `link`, `detection` peak|rms, `level_sc` 0.015625-64, `mix`.

**Duck (default, D-10)**, inputs `0` = original audio, `1` = narration (already -16 LUFS normalized, mono -> upmix to original layout):
```
[1:a]aresample=48000,aformat=channel_layouts=stereo,asplit=2[sc][nar];
[0:a]aresample=48000,aformat=channel_layouts=stereo[orig];
[orig][sc]sidechaincompress=threshold=0.03:ratio=4:attack=15:release=300:makeup=1[ducked];
[ducked][nar]amix=inputs=2:normalize=0:duration=first[aout]
```
Use the original's actual layout (from `probeAudio(...).layout`/channels) instead of hard-coded stereo; for multichannel originals, `pan`/`channelmap` the mono narration to FC or duplicate to FL/FR (decision for planner; simplest: narration `aformat` to the same layout via `aresample`+`pan=<layout>|c0=c0...`, or restrict v1 to mixing down to stereo and say so). Measured with synthetic signals (orig RMS -23 dB, narration about -17 dB RMS): `threshold=0.03:ratio=4` ducks about 11.9 dB (ratio 3: 10.6 dB; threshold 0.02:ratio 8: 17 dB). Recommend default **ratio 4, threshold 0.03, attack 15 ms, release 300 ms (about -12 dB)**, no `--duck-db` flag in v1 (expose later); confirm audibly in UAT. Keep `duration=first` so the mix tracks the original length; put narration `apad` only if it is shorter and the video must not end early (`duration=first` already covers this since narration is shorter, and `amix` pads ended inputs with silence).

**Replace (`--mix replace`)**: `-map 0:v? -map 1:a` with the narration encoded like `buildMuxCmd` (reuse `muxEnhancedAudio`-style call: `buildMuxCmd(video, narrationWav, out)`; it already copies video, subtitles, chapters and handles mp4 AAC). Multi-track originals: with `trackCount > 1` that function replaces one track in place; for `replace` pass `trackCount=1`-style semantics deliberately (document: replaces all audio with narration).
**Track (`--mix track`)**: keep every original audio stream and add narration as a new stream: `-i video -i narration -map 0 -map 1:a -c copy -c:a:<n> aac -b:a:<n> 192k -metadata:s:a:<n> title="Voice-over" -metadata:s:a:<n> language=eng`, with `<n>` = original audio stream count (from `probeAudio.audioTracks`). Container caveat: `.webm` needs opus; reuse `render.nim` ext rules.
**Loudness (D-12)**: measure narration with the pass-1 `loudnorm ... print_format=json` run, then `buildLinearLoudnessFilter(measuredI, rate)`. `runLoudnormTwoPassSubprocess(in, out)` already does both; call it on the assembled narration WAV (silence between lines is gated out of integrated loudness, so it measures speech only; a fully silent input is copied through). Apply loudness before mixing, once, on the narration only.
**atempo**: one instance covers 0.5-100 in modern FFmpeg and 0.5-2.0 in old versions; the 1.25 cap is safe everywhere. Format tempo with 4 decimals (`atempo=1.1832`). Cap as constant `maxSpeedup = 1.25`, optionally `--max-speedup` (discretion; recommend constant only, keeps the surface small).
**Why not `adelay` for placement**: it works (`adelay=<ms>|<ms>` per channel, `all=1` shorthand in newer builds) but needs one input and filter chain per clip; replaced by Nim assembly.

## Code Examples

### Piper availability + invocation (mirrors `deepfilter.nim`)
```nim
proc whichPiper*(): string =
  ## Quoted command prefix or "". HONEYCLIP_PIPER names an exe explicitly.
  let envExe = getEnv("HONEYCLIP_PIPER")
  if envExe != "" and fileExists(envExe): return quoteShell(envExe)
  let exe = findExeOnPath("piper")
  if exe != "":
    let (_, c) = execCmdEx(quoteShell(exe) & " --help")
    if c == 0: return quoteShell(exe)
  let py = findExeOnPath("python3"); let py2 = if py == "": findExeOnPath("python") else: py
  if py2 != "":
    let (_, c) = execCmdEx(quoteShell(py2) & " -m piper_tts --help")
    if c == 0: return quoteShell(py2) & " -m piper_tts"
  ""
```
(The `HONEYCLIP_PIPER` override is also how E2E tests inject a fake engine.)

### ElevenLabs TTS URL helpers
```nim
proc ttsUrl*(voiceId, fmt: string): string =
  &"{elevenlabsBaseUrl()}/text-to-speech/{voiceId}?output_format={fmt}"   # fmt = "pcm_24000"
proc voicesUrl*(pageToken = ""): string =
  # base ends in /v1; the list endpoint is /v2/voices
  let b = elevenlabsBaseUrl()
  let root = if b.endsWith("/v1"): b[0 ..< b.len-3] else: b
  root & "/v2/voices?page_size=100" & (if pageToken != "": "&next_page_token=" & pageToken else: "")
```
(Percent-encode the token; voice ids are validated `[A-Za-z0-9]+` before being placed in a URL path.)

## State of the Art

| Old Approach | Current Approach | When Changed | Impact |
|--------------|------------------|--------------|--------|
| rhasspy/piper standalone binaries (MIT) | OHF-Voice/piper1-gpl, `piper-tts` pip package, GPL-3.0, wheels only | rhasspy repo archived 2025-10-06 | D-05 "binary, no Python" now means the frozen 2023 binary or Python; honeyclip only shells out so GPL does not affect honeyclip's licence |
| `eleven_turbo_v2_5` | `eleven_flash_v2_5` (turbo deprecated) | 2025-2026 | Offer flash as the cheap model |
| ElevenLabs `GET /v1/voices` | `GET /v2/voices` (paged) | current docs | Use v2 |
| loudnorm dynamic pass 2 | linear gain + limiter | Phase 22 | reuse as is |

**Deprecated/outdated:** ElevenLabs `optimize_streaming_latency` query param; `eleven_turbo_v2_5`.

## Runtime State Inventory
Not a rename/refactor phase: skipped.

## Assumptions Log

| # | Claim | Section | Risk if Wrong |
|---|-------|---------|---------------|
| A1 | `pip install piper-tts` provides a `piper` console script (only `python -m piper_tts` confirmed to run) | Pitfall 1 | Detection falls back to `python -m piper_tts` probe; low risk |
| A2 | Legacy binary 2023.11.14-2 accepts `-m -f --length_scale --noise_scale --noise_w --sentence_silence` and reads stdin text | Summary / Pitfall 2 | Legacy users get a failed synth; confirm with `piper --help` of that release in UAT |
| A3 | ElevenLabs `voice_settings.speed` valid range about 0.7-1.2 | Pattern 5 | Validation window too narrow/wide; API would return 422 |
| A4 | `PYTHONUTF8=1` fixes Windows stdin decoding for the Python CLI | Pitfall 4 | Garbled non-ASCII; verify in UAT |
| A5 | List price per char matches the user's actual billing (plan/overage rates can differ) | Pattern 5 | Estimate off; label as list price |
| A6 | `pcm_24000` is available on all tiers (docs only restrict 44.1 kHz PCM/WAV to Pro+, 192 kbps MP3 to Creator+) | Pattern 5 | If rejected (HTTP 4xx), fall back to `mp3_44100_128` + ffmpeg decode; add as a handled error |
| A7 | `en_US-lessac-medium` is a "well-rated" default | Voice catalog | Preference only |
| A8 | ElevenLabs voice IDs are 20-char alphanumeric | Pattern 5 | Name-vs-id heuristic misfires; resolve by listing first |
| A9 | New Piper CLI with `-f` and one-line stdin writes a single WAV (multi-line behavior not tested) | Anti-patterns | Design avoids it (one line per unit) |

## Open Questions (RESOLVED)

1. **Per-unit Piper process startup cost on long timed scripts.**
   - Known: each process loads the ONNX model (roughly 1-2 s, ASSUMED); 100 cues could take minutes. New CLI has `--input-file` + `--output-dir` (one WAV per non-empty line, numeric/timestamp names), legacy binary has `--json-input`.
   - Recommendation: ship v1 with one process per unit and a simple progress counter; optionally run up to 2-4 processes in parallel later. Note as a follow-up, not a blocker.
   - RESOLVED: plan 23-09 runs one Piper process per unit with a progress counter; parallel runs are a later follow-up.
2. **Multichannel originals in `duck`/`track`.** Recommend mixing narration into the original's layout via `pan`, or state "duck mixes down to stereo" for >2 channels. Planner decision; verify with a 5.1 fixture only if cheap.
   - RESOLVED: plan 23-04 `duckFilterGraph(rate, layout)` converts narration to the original's layout with `aformat`; no stereo mixdown.
3. **ElevenLabs default model.** Recommend `eleven_multilingual_v2` (10k char limit, best stability) with `--model` override; flash is half price.
   - RESOLVED: plan 23-07 defaults to `eleven_multilingual_v2` with a `--model` override.

## Environment Availability

| Dependency | Required By | Available | Version | Fallback |
|------------|------------|-----------|---------|----------|
| FFmpeg CLI (external) | all audio steps | yes (WinGet link) | 9.0 gyan full | none needed; `HONEYCLIP_FFMPEG` |
| sidechaincompress, atempo, adelay, amix | ducking/placement | yes | 9.0 | none |
| Piper | local backend | not probed (user-installed; do not install in research) | - | ElevenLabs; tests use a fake via `HONEYCLIP_PIPER` |
| Python 3 | E2E tests | yes (project tests already use it) | - | - |
| Network | voices.json, HF download, ElevenLabs | not needed for tests | - | mocks |

**Missing dependencies with no fallback:** none for planning; real Piper is needed only for manual UAT (human-verify: real voice download, audible ducking, Windows Piper run).

## Validation Architecture

### Test Framework
| Property | Value |
|----------|-------|
| Unit | Nim `std/unittest`-style files `tests/unit_*.nim`, run via `nimble test` (add `tests/unit_voice.nim` with `--path:src`, both Windows/non-Windows branches, like `unit_audio`) |
| E2E | Python `unittest`, `tests/test_voice.py` modeled on `tests/test_audio.py` (localhost mock via `HONEYCLIP_ELEVENLABS_URL`, ffmpeg located via `HONEYCLIP_FFMPEG`/build/PATH), invoked from `tests/test.py` |
| Config file | none (nimble task); add compile of `unit_voice` |
| Quick run | `nim c --path:src -r tests/unit_voice` (add the Windows gcc flags the nimble task uses) |
| Full suite | `nimble test` then `python tests/test.py` |

### Unit-testable seams (no Piper, no network)
- Parsers: string -> lines (all edge cases above, including honeyclip's own `- Speaker N:` and `[?]` output).
- `splitUnits`, `detectFormat`.
- `planPlacement(slots)`: exact expectations (no overrun; overrun within cap -> tempo; overrun beyond cap -> tempo = cap and next line `movedMs`; zero/negative slot; chained pushes; last line; identical starts; underrun leaves gap).
- Warning formatter for moved lines.
- `buildPiperCmd`, `buildDuckMixCmd`, `buildTrackCmd`, `buildTtsBody`, `ttsUrl`, `voicesUrl` string builders (assert `quoteShell`d paths, flags, ordering, `normalize=0`).
- `resolveProvider(force, key, piperAvail, voiceInstalled)` truth table (auto/local/elevenlabs, error texts naming `--download-voice` and both install paths).
- `estimateTtsCost` + `confirmTtsCost` (boundary at $1, TTY prompt via injected `readLineFn`, non-TTY refusal, zero chars never auto-approved).
- Knob validation per backend (D-16 rejections).
- `parseVoicesJson` on a small fixture (2-3 entries), size summing, alias resolution, md5 verify (write temp file, compare), installed-voice scan.
- ElevenLabs synth with `MockHttpClient`: status 200 writes file, 401/422/500 errors, header `xi-api-key` present only in headers (assert `lastHeaders`, assert key not in URL/body), call count 0 when cost gate denies.
- PCM assembly: build buffer from synthetic raw clips and assert sample offsets/length.

### E2E (needs honeyclip binary + ffmpeg, not Piper)
- Fake Piper: `HONEYCLIP_PIPER` points at a tiny launcher that reads stdin and writes a sine WAV of length proportional to text length to the `-f` path (python script wrapped in `.cmd` on Windows / `#!/bin/sh` elsewhere, or a compiled helper); records its argv for flag assertions.
- Fake voice: empty `.onnx` and `.onnx.json` in a temp `HONEYCLIP_VOICES_DIR`.
- Scenarios: txt -> WAV; SRT -> WAV with duration/placement checked via ffmpeg probing; overrun -> warning text on stderr; `--video ... --mix duck|replace|track` (assert stream counts/codecs, video copied); ElevenLabs path against the localhost mock returning raw PCM, including the cost-gate denial test (non-TTY, > $1, no `--yes`: nonzero exit, no request received); `--backend=local` with no voice -> exit 1 naming `--download-voice`; auto with neither -> exit 1 with both install hints; `--download-voice` against a localhost mock of voices.json + files (override via `HONEYCLIP_VOICES_URL`, add this env var in the catalog code) incl. md5 mismatch.

### Phase Requirements -> Test Map
| Req ID | Behavior | Test Type | Automated Command | File Exists? |
|--------|----------|-----------|-------------------|-------------|
| VOICE-01 | text/SRT/VTT/JSON -> narration audio, timestamp placement | unit + e2e | `nim c --path:src -r tests/unit_voice`; `python tests/test_voice.py` | Wave 0 |
| VOICE-02 | local Piper default; auto selection; no-fallback on explicit | unit (provider) + e2e (fake Piper) | same | Wave 0 |
| VOICE-03 | `--voice`, `--list-voices`, `--download-voice`, speed/knobs | unit + e2e | same | Wave 0 |

### Sampling Rate
- Per task commit: `unit_voice` compile+run. Per wave: `nimble test`. Phase gate: full suite + `tests/test_voice.py` green; manual UAT items: real Piper on Windows, real voice download, audible duck.

### Wave 0 Gaps
- [ ] `tests/unit_voice.nim`, `tests/test_voice.py`, fixtures (`tests/fixtures/voices_small.json`, sample `.srt/.vtt/.json/.txt`, raw PCM response for ElevenLabs mock)
- [ ] fake-piper launcher fixture
- [ ] `HttpClientLike.post/get` header support + mock recording
- [ ] nimble test task update

## Security Domain

Applicable ASVS: V5 Input Validation (yes), V6 Cryptography (no, only md5 integrity check against catalog; not a security boundary, TLS is the transport guarantee), V2/V3/V4 (no), V8 data protection (API key).

| Pattern | STRIDE | Standard Mitigation |
|---------|--------|---------------------|
| Command injection via script text / paths / voice name | Tampering | text only via stdin; every path, voice file and filter string through `quoteShell`; voice names validated against `^[A-Za-z0-9_.-]+$` before use in a path (blocks `..` and separators); ElevenLabs voice id validated alphanumeric before URL use (T-22-03) |
| Path traversal in `--download-voice` / catalog paths | Tampering | Only write `<dataDir>/<basename>`; ignore directory components from voices.json `files` keys (use `extractFilename`) |
| API key disclosure | Info disclosure | `xi-api-key` header only, never URL/log/error; clear headers after request (T-22-02) |
| Unexpected spend | EoP/cost | per-character gate before any synthesis request; unknown estimate never auto-approved (T-22-04) |
| Uploading the user's script without noticing | Info disclosure | `alwaysWarn` when auto selects ElevenLabs (text uploaded), as Phase 22 did |
| Temp-file residue / disk fill | DoS | private temp dir removed in `defer`; atomic `.tmp`/`.part` writes (T-22-05) |
| Corrupt/tampered voice download | Tampering | md5 from catalog verified before the file becomes visible; HTTPS only; reject non-HTTPS override except localhost test env var |
| Oversized input | DoS | cap script size (e.g., 1 MB) and unit count with a clear error |
| Untrusted Piper binary on PATH / cwd | EoP | `findExeOnPath` (never cwd); documented accepted risk like AR-22-01 for external engine |

New accepted risk to record (AR-23-01): external FFmpeg/Piper executed as subprocesses; GPL Piper is invoked, not linked.

## Project Constraints (from CLAUDE.md)
- Nim 2.2.2+, nimble tasks (`nimble make`, `nimble test`, `python3 tests/test.py`); new unit test file must be added to the `test` task.
- FFmpeg is built with `--disable-programs`: no `ffmpeg` CLI in-tree; the external-subprocess approach (`ffmpegBin()`) is the established path (AR-22-01), and the linked-library filter allowlist must not be relied on.
- Windows native build: LTO off, ML stubbed (irrelevant here: no ML libraries used). Windows paths and cmd quoting matter: use `quoteShell` and avoid long command lines.
- Register new subcommand in `src/main.nim` and `src/cli.nim`; update `.planning/codebase/INTEGRATIONS.md` and README (Voice-over section next to Audio Enhancement).
- Global instruction: keep any user-specific details out of external requests (none used in this research).

## Sources

### Primary (HIGH confidence)
- github.com/OHF-Voice/piper1-gpl (README, docs/CLI.md, docs/API_PYTHON.md, `src/piper_tts/__main__.py` flag list, releases API: v1.9.1 2026-12-11)
- github.com/rhasspy/piper (archived 2025-10-06; releases API: 2023.11.14-2 asset names and sizes)
- huggingface.co/rhasspy/piper-voices (tree API for lessac-medium: sizes and LFS sha256; `voices.json` shape, md5 digests, sizes)
- elevenlabs.io/docs/api-reference/text-to-speech/convert (endpoint, params, voice_settings, output formats)
- elevenlabs.io/docs/api-reference/voices/search (`/v2/voices`, pagination)
- elevenlabs.io/docs/overview/models (model ids, per-request char limits)
- Local `ffmpeg -h filter=sidechaincompress` and measured duck tests (FFmpeg 9.0)
- In-repo: `src/audio/{elevenlabs,provider,deepfilter,render,ffmpeg_chain}.nim`, `src/config.nim`, `src/http_client.nim`, `src/transcript/formats.nim`, `.planning/phases/22-*/22-SECURITY.md`, `tests/test_audio.py`

### Secondary (MEDIUM)
- elevenlabs.io/pricing/api ($0.08 / $0.04 per 1K chars, fetched 2026-12-11)

### Tertiary (LOW / ASSUMED)
- Legacy Piper binary flag set; `piper` console script existence; `speed` range; PYTHONUTF8 behavior (see Assumptions Log)

## Metadata

**Confidence breakdown:**
- Standard stack: MEDIUM-HIGH. Piper layout/flags verified; legacy binary and console-script naming assumed.
- Architecture: HIGH. Follows Phase 22 patterns with verified FFmpeg behavior.
- Pitfalls: MEDIUM-HIGH.

**Research date:** 2026-12-11
**Valid until:** 2026-12-25 for Piper (fast-moving, v1.9.1 released today); 30 days for the rest.
