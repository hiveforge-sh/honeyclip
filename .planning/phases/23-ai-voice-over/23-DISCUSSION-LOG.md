# Phase 23: AI Voice-over - Discussion Log

> **Audit trail only.** Do not use as input to planning, research, or execution agents.
> Decisions are captured in CONTEXT.md — this log preserves the alternatives considered.

**Date:** 2026-12-11
**Phase:** 23-ai-voice-over
**Areas discussed:** Text source & timing, TTS engine & fallback, Output & mixing, Voices & model setup

---

## Text source & timing

| Option | Description | Selected |
|--------|-------------|----------|
| Text + SRT/JSON | Plain .txt plus timed SRT/VTT or transcript JSON | ✓ |
| Timed files only | SRT/VTT/JSON only | |
| Plain text only | One continuous narration, no timing | |

| Option (overrun) | Description | Selected |
|--------|-------------|----------|
| Speed up, cap, warn | Stretch up to ~1.25x, then push later lines back and warn | ✓ |
| Always push later lines | Never change speed; timing drifts | |
| Fail with a report | Exit listing overrunning lines | |

| Option (underrun) | Description | Selected |
|--------|-------------|----------|
| Silence | Lines start at their timestamps | ✓ |
| Slow down to fill | Stretch slower with a floor | |

| Option (auto-transcribe) | Description | Selected |
|--------|-------------|----------|
| No, needs a text file | Run `honeyclip transcript` first | ✓ |
| Yes, transcribe if needed | Run whisper inside voiceover | |

**User's choice:** all recommended options.

---

## TTS engine & fallback

| Option (local engine) | Description | Selected |
|--------|-------------|----------|
| Piper | Fast CPU, many voices, standalone, no Python | ✓ |
| Kokoro | More natural, Python install | |
| OS built-in voices | Zero install, robotic, per-OS | |

| Option (engine missing) | Description | Selected |
|--------|-------------|----------|
| Try next engine, else error | Local → API if key → exit 1 (Phase 22 rule) | ✓ |
| Fall back to OS voices | Always produce something | |
| Hard error | No automatic fallback | |

| Option (API backend) | Description | Selected |
|--------|-------------|----------|
| ElevenLabs TTS | Reuse Phase 22 key, seam and cost gate | ✓ |
| None this phase | Local only | |

| Option (languages) | Description | Selected |
|--------|-------------|----------|
| English first | Others work if the voice supports them | ✓ |
| Multilingual | First-class languages | |

**User's choice:** all recommended options.

---

## Output & mixing

| Option (default output) | Description | Selected |
|--------|-------------|----------|
| Audio file; --video to mux | WAV by default; --video mixes into a video | ✓ |
| Always needs a video | Video plus script in, video out | |
| Audio file only | Never touches video | |

| Option (mix) | Description | Selected |
|--------|-------------|----------|
| Duck under narration | Original lowered while narration speaks | ✓ |
| Replace | Narration replaces original audio | |
| Separate track | Narration as an extra track | |

| Option (mix flag) | Description | Selected |
|--------|-------------|----------|
| Yes: --mix duck\|replace\|track | Other modes by flag | ✓ |
| No, one mode only | | |

| Option (loudness) | Description | Selected |
|--------|-------------|----------|
| Reuse Phase 22 loudness | Linear gain + limiter to -16 LUFS | ✓ |
| Leave engine output as is | | |

**User's choice:** all recommended options.

---

## Voices & model setup

| Option (voice models) | Description | Selected |
|--------|-------------|----------|
| Download on request | --download-voice shows size, then fetches | ✓ |
| Auto-download on first use | Fetch automatically with a notice | |
| User installs manually | User points honeyclip at files | |

| Option (--voice) | Description | Selected |
|--------|-------------|----------|
| Backend's own names | Engine names; --list-voices per backend | ✓ |
| honeyclip presets | Preset names mapped per backend | |

| Option (default voice) | Description | Selected |
|--------|-------------|----------|
| One fixed English voice | Researcher picks; config override | ✓ |
| Require --voice | | |

| Option (style) | Description | Selected |
|--------|-------------|----------|
| Speed only | --speed for every backend | |
| Speed + engine extras | Also Piper noise/length scales, ElevenLabs stability/style | ✓ |
| Voice choice only | | |

**User's choice:** recommended options except style, where the user chose "Speed + engine extras".

---

## Claude's Discretion

- Flag names/form for engine-specific knobs
- Duck depth/attack/release defaults and whether to expose them
- Exact overrun speed cap
- Provider internals and how .txt is split into synthesis units

## Deferred Ideas

- Voice cloning
- Auto-transcribe inside voiceover
- Multilingual tuning
- Kokoro or OS voices as extra backends
- SSML/script markup for pauses and emphasis
