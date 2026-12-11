# Phase 23: AI Voice-over - Context

**Gathered:** 2026-12-11
**Status:** Ready for planning

<domain>
## Phase Boundary

Phase 23 adds a `honeyclip voiceover` subcommand that turns text into spoken narration: from a plain text file (one continuous read) or from timed SRT/VTT/honeyclip transcript JSON (each line placed at its timestamp). It uses a local text-to-speech engine (Piper) by default, can fall back to ElevenLabs TTS behind the existing cost gate, and lets the user choose the voice (VOICE-01, VOICE-02, VOICE-03). Output is a narration audio file, optionally mixed into a video. It follows the Phase 21/22 pattern: a subcommand, a provider object variant, external engines run as subprocesses or over HTTP, nothing bundled.

Not in this phase: voice cloning, transcribing a video on the fly, translation/dubbing, multilingual tuning, or changing the main edit command.

</domain>

<decisions>
## Implementation Decisions

### Text source & timing
- **D-01:** Inputs are a plain `.txt` file (one continuous read) and timed files: SRT, VTT, and honeyclip's transcript JSON (`src/transcript/formats.nim` `exportJSON` shape). In timed mode each line starts at its timestamp.
- **D-02:** Overrun (a line's speech is longer than the gap to the next line's start): time-stretch that line faster, up to a cap of about 1.25x. If it still overruns, push later lines back and print a warning listing every line that moved and by how much.
- **D-03:** Underrun (speech is shorter than its slot): fill the rest with silence. Lines stay anchored to their timestamps; speech is never slowed to fill a slot.
- **D-04:** `voiceover` does not transcribe. Given a video with no script, it errors and points the user to `honeyclip transcript`, whose output they can edit and pass back in.

### TTS engine & fallback
- **D-05:** Default local engine is **Piper**, run as an external program (standalone binary, ONNX voice files, no Python). honeyclip does not bundle it.
- **D-06:** `--backend=auto|local|elevenlabs` (default `auto`), mirroring Phase 22: auto uses Piper if it is installed and the voice is available, else ElevenLabs if a key is configured, else exits 1 with install instructions for both. An explicit `--backend` never falls back.
- **D-07:** **ElevenLabs TTS** is the API backend in this phase. It reuses `ELEVENLABS_API_KEY` / the `[elevenlabs]` config.toml section (`resolveElevenlabsKey`), the `HttpClientLike` seam, and the cost-gate rules from Phase 22 (auto-allow up to $1, prompt on a TTY above that, refuse on non-TTY without `--yes`, never auto-approve an unknown estimate). The cost estimate is per character, not per minute.
- **D-08:** English first. Other languages work if the chosen voice supports them, but they are not tested or tuned in this phase.

### Output & mixing
- **D-09:** Default output is the narration audio file: WAV, or the format `-o` names (same rule as `enhance --audio-only`). `--video <file>` mixes the narration into that video and writes a new video (video stream copied).
- **D-10:** With `--video`, the default is to **duck** the original audio: it stays, lowered while narration plays (sidechain-style), and comes back up in the gaps.
- **D-11:** `--mix duck|replace|track` (default `duck`): `replace` swaps the original audio for the narration, and `track` keeps the original audio untouched and adds the narration as an extra audio track.
- **D-12:** The narration is loudness-normalized with the Phase 22 step (one linear gain to -16 LUFS plus the -2 dB limiter: `buildLinearLoudnessFilter` / `runLoudnormTwoPassSubprocess`), so it matches enhanced audio.

### Voices & model setup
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

</decisions>

<canonical_refs>
## Canonical References

**Downstream agents MUST read these before planning or implementing.**

### Scope and requirements
- `.planning/ROADMAP.md` — Phase 23 entry and success criteria
- `.planning/REQUIREMENTS.md` — VOICE-01..03
- `.planning/PROJECT.md` — "Local-first AI with API fallback"; Out of Scope list

### Prior phase decisions to mirror
- `.planning/phases/22-ai-audio-enhancement/22-CONTEXT.md` — provider selection, auto/explicit backend rules, ElevenLabs key resolution, cost gate, output conventions
- `.planning/phases/22-ai-audio-enhancement/22-SECURITY.md` — threats T-22-02 (key never logged), T-22-03 (quoteShell every subprocess argument), T-22-04 (cost gate before any HTTP), T-22-05 (temp-file cleanup), accepted risk AR-22-01 (external FFmpeg)
- `.planning/phases/22-ai-audio-enhancement/22-HUMAN-UAT.md` — loudness observations (linear gain + limiter landed at -17.4 LUFS on peaky speech)
- `.planning/phases/21-ai-broll-integration/21-CONTEXT.md` — subcommand pattern, config.toml location, provider interface

### Codebase maps
- `.planning/codebase/ARCHITECTURE.md` — CLI pipeline and subcommand dispatch
- `.planning/codebase/INTEGRATIONS.md` — update for Piper and ElevenLabs TTS when execution lands

</canonical_refs>

<code_context>
## Existing Code Insights

### Reusable Assets
- `src/audio/elevenlabs.nim`: `elevenlabsBaseUrl`, `confirmElevenlabsCost` pattern (needs a per-character estimate variant for TTS)
- `src/config.nim`: `loadConfig`, `resolveElevenlabsKey`; add a `[voiceover]` section (default voice, data folder)
- `src/http_client.nim`: `HttpClientLike` / `MockHttpClient`, so tests stay offline
- `src/audio/ffmpeg_chain.nim`: `probeAudio`, `buildLinearLoudnessFilter`, `runLoudnormTwoPassSubprocess`, `resampleFromWav`, and FFmpeg resolution via `ffmpegBin()` (HONEYCLIP_FFMPEG, in-tree, PATH)
- `src/audio/render.nim`: `buildMuxCmd` / `muxEnhancedAudio` / `writeAudioOnly` as the basis for `--video` muxing and audio-only output
- `src/analyze/audio_enhance.nim` / `src/audio/deepfilter.nim`: `findExeOnPath` pattern for detecting an external engine (Piper)
- `src/transcript/formats.nim`: `exportJSON` defines the transcript JSON shape to read back. **There is no SRT/VTT parser yet**: one must be added (reading, not writing).

### Established Patterns
- One subcommand per feature (`src/cmds/enhance.nim`, `src/cmds/broll.nim`), registered in `src/main.nim` and `src/cli.nim`
- Provider object variant with auto/explicit backend selection (`src/audio/provider.nim`, `src/broll/provider.nim`)
- Every subprocess argument goes through `quoteShell`; temp work goes in a private temp dir removed in a `defer`
- Unit tests in `tests/unit_audio.nim` style with mocks; Python E2E in `tests/test_audio.py` style

### Integration Points
- New `src/cmds/voiceover.nim`, plus a `src/voice/` module group (provider, piper, elevenlabs TTS, timing/placement, script parsers)
- `src/main.nim` / `src/cli.nim` subcommand registration
- README: a Voice-over section next to Audio Enhancement

</code_context>

<specifics>
## Specific Ideas

- In timed mode, the overrun warning should list each moved line (its index or timestamp, and how far it moved) so the user can shorten that text.
- Workflow the user expects for re-voicing a video: `honeyclip transcript video.mp4` → edit the JSON/SRT → `honeyclip voiceover edited.srt --video video.mp4 --mix replace`.

</specifics>

<deferred>
## Deferred Ideas

- Voice cloning (e.g. from a sample of the speaker): new capability, its own phase
- Auto-transcribing a video inside `voiceover`: rejected for this phase (D-04)
- Multilingual tuning and per-language tests
- A local second engine (Kokoro) or OS voices as extra backends
- SSML or script markup for pauses and emphasis

</deferred>

## Open questions for the researcher

1. Piper's current distribution (the project moved from rhasspy/piper to OHF-Voice): is there still a standalone binary for Windows, macOS and Linux, how is it invoked (stdin text → WAV), and how are speed (length scale) and noise scales passed?
2. Where the Piper voice catalog lives (Hugging Face `rhasspy/piper-voices`?), the file layout (`.onnx` plus `.onnx.json`), how to show a size before download, and how to verify integrity.
3. Which English voice to make the default (quality versus size).
4. The ElevenLabs TTS endpoint, its request shape, pricing per character, output formats, voice listing, and which voice settings (stability, style, speed) it accepts.
5. FFmpeg filters for ducking (`sidechaincompress`) and time-stretch (`atempo`), with sensible duck defaults. The external FFmpeg has them, but they are not in honeyclip's linked-library allowlist (see AR-22-01).
6. How to make the timeline placement deterministic and unit-testable without running a TTS engine (inject durations).

---

*Phase: 23-ai-voice-over*
*Context gathered: 2026-12-11*
