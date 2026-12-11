---
phase: 22
slug: ai-audio-enhancement
status: verified
threats_open: 0
asvs_level: 1
created: 2026-12-11
---

# Phase 22 — Security

> Per-phase security contract: threat register, accepted risks, and audit trail.

---

## Trust Boundaries

| Boundary | Description | Data Crossing |
|----------|-------------|---------------|
| honeyclip → external FFmpeg CLI | The audio chain runs an `ffmpeg` subprocess (HONEYCLIP_FFMPEG, the in-tree build next to the binary, then PATH; never the current directory) | User file paths and filter strings on a command line |
| honeyclip → DeepFilterNet (Python subprocess) | `deepFilter` on PATH or `python -m df.enhance` | Temp WAV paths |
| honeyclip → ElevenLabs Voice Isolator API | HTTPS multipart upload when `--backend=elevenlabs` (or auto with a key) | User audio (sensitive), API key in `xi-api-key` header, billable usage |
| Environment / config.toml → honeyclip | `ELEVENLABS_API_KEY`, then `[elevenlabs] apiKey` | Secret API key |

---

## Threat Register

| Threat ID | Category | Component | Disposition | Mitigation | Status |
|-----------|----------|-----------|-------------|------------|--------|
| T-22-00 | Denial of Service | honeyclip.nimble filter allowlist | accept | See AR-22-01. Allowlist (`honeyclip.nimble:983`) has afftdn, highpass, equalizer, deesser, loudnorm, aresample, acrossfade, silencedetect but not alimiter, amerge, channelmap, pan, which `src/audio/ffmpeg_chain.nim:181,236,242-255` use | closed |
| T-22-01 | Tampering / Info Disclosure | tests/unit_audio.nim | mitigate | `HttpClientLike.postMultipart` seam (`src/http_client.nim:15-35`) with `MockHttpClient` (`:94`); unit tests use `newMockHttpClient()`; the real client is built only in `src/cmds/enhance.nim:210` | closed |
| T-22-02 | Information Disclosure | src/config.nim, src/audio/elevenlabs.nim, README.md | mitigate | Key resolved env-first (`src/config.nim:63-71`); used only as the `xi-api-key` header (`elevenlabs.nim:57`), never in the URL or a log call; headers cleared in `finally` (`http_client.nim:55-70`); README recommends `chmod 600` (`README.md:183,304`) and uses a placeholder key | closed |
| T-22-03 | Tampering (command injection) | audio_enhance.nim, deepfilter.nim, ffmpeg_chain.nim | mitigate | Every `execCmdEx` command is built from `quoteShell`-wrapped parts: binary (`ffmpeg_chain.nim:24`), paths and filter strings (`deepfilter.nim:18-42`, `audio_enhance.nim:72-74,93-95`, `render.nim:28-43,69-70`); only ints/floats are unquoted | closed |
| T-22-04 | Elevation of Privilege (cost surprise) | elevenlabs.nim, provider.nim, enhance.nim, tests/test_audio.py | mitigate | `confirmElevenlabsCost` (`elevenlabs.nim:28-46`): auto-allows ≤ $1, prompts on TTY, refuses non-TTY > $1 without `--yes`, never auto-approves unknown duration; called before any upload (`provider.nim:196-200`); `--yes` and isatty plumbed from CLI (`enhance.nim:45,115,211`); E2E denial test (`tests/test_audio.py:443-455`) asserts nonzero exit, no requests, no output | closed |
| T-22-05 | Denial of Service (disk fill) | elevenlabs.nim, provider.nim | mitigate | Response written to `.tmp` then `moveFile` (`elevenlabs.nim:60-62`); temp dir removed in `defer` unless test-only `keepTmp` (`provider.nim:158,165-170`); `enhance.nim:188-189` removes `outDir` in `defer` | closed |

*Status: open · closed*
*Disposition: mitigate (implementation required) · accept (documented risk) · transfer (third-party)*

---

## Accepted Risks Log

| Risk ID | Threat Ref | Rationale | Accepted By | Date |
|---------|------------|-----------|-------------|------|
| AR-22-01 | T-22-00 | The allowlist only governs the FFmpeg libraries statically linked into honeyclip; `nimble makeff` passes `--disable-programs` (`honeyclip.nimble:990`), so it never produces an `ffmpeg` CLI. The Phase 22 chain runs only through an external `ffmpeg` subprocess (`ffmpegBin()`: HONEYCLIP_FFMPEG, in-tree binary, then PATH), so the missing alimiter/amerge/channelmap/pan entries cannot make `honeyclip enhance` fail. Confirmed in UAT on 2026-12-10/11: the full chain ran against the PATH FFmpeg. Revisit if an FFmpeg CLI is ever built from this allowlist or the chain moves to in-process libavfilter. | Preston Farr | 2026-12-11 |

---

## Security Audit Trail

| Audit Date | Threats Total | Closed | Open | Run By |
|------------|---------------|--------|------|--------|
| 2026-12-11 | 6 | 5 (+1 accepted) | 0 | gsd-security-auditor; T-22-00 accepted by user |

---

## Sign-Off

- [x] All threats have a disposition (mitigate / accept / transfer)
- [x] Accepted risks documented in Accepted Risks Log
- [x] `threats_open: 0` confirmed
- [x] `status: verified` set in frontmatter

**Approval:** verified 2026-12-11
