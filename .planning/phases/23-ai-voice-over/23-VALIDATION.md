---
phase: 23
slug: ai-voice-over
status: draft
nyquist_compliant: true
wave_0_complete: false
created: 2026-12-11
---

# Phase 23 — Validation Strategy

> Per-phase validation contract for feedback sampling during execution.

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | Nim `std/unittest` (`tests/unit_*.nim`) + Python `unittest` E2E (`tests/test_*.py`) |
| **Config file** | none — `honeyclip.nimble` `test` task (add `tests/unit_voice.nim`) |
| **Quick run command** | `nim c --path:src -r tests/unit_voice` (with the Windows gcc flags the nimble task uses) |
| **Full suite command** | `nimble test` then `python tests/test.py` (includes `tests/test_voice.py`) |
| **Estimated runtime** | ~60 seconds quick, ~5 minutes full |

---

## Sampling Rate

- **After every task commit:** Run `nim c --path:src -r tests/unit_voice`
- **After every plan wave:** Run `nimble test`
- **Before `/gsd:verify-work`:** Full suite plus `python tests/test_voice.py` must be green
- **Max feedback latency:** 120 seconds

---

## Per-Task Verification Map

Per task (from the 12 plans; every task has an `<automated>` command):

| Task ID | Plan | Wave | Requirement | Threat Ref | Secure Behavior | Test Type | Automated Command | File Exists | Status |
|---|---|---|---|---|---|---|---|---|---|
| 23-01-01 | 01 | 1 | VOICE-02 | T-22-02 | key only in header; mock records headers | unit | `nim c --path:src -r tests/voice/t_seams.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-01-02 | 01 | 1 | VOICE-03 | T-23 path | voice names validated before path use | unit | `nim c --path:src -r tests/voice/t_seams.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-02-01 | 02 | 1 | VOICE-01 | — | N/A | unit | `nim c --path:src -r tests/voice/t_script.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-02-02 | 02 | 1 | VOICE-01 | — | input size cap; media file rejected | unit | `nim c --path:src -r tests/voice/t_script.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-03-01 | 03 | 1 | VOICE-01 | — | N/A | unit | `nim c --path:src -r tests/voice/t_timing.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-03-02 | 03 | 1 | VOICE-01 | — | paths quoted | unit | `nim c --path:src -r tests/voice/t_timing.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-04-01 | 04 | 1 | VOICE-01 | AR-23-01 | filter strings via quoteShell | unit | `nim c --path:src -r tests/voice/t_mix.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-04-02 | 04 | 1 | VOICE-01 | AR-23-01 | N/A | unit+ffmpeg | `nim c --path:src -r tests/voice/t_mix.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-05-01 | 05 | 2 | VOICE-02 | AR-23-01 | findExeOnPath never cwd | unit | `nim c --path:src -r tests/voice/t_piper.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-05-02 | 05 | 2 | VOICE-02 | T-23 inject | text via stdin only | unit | `nim c --path:src -r tests/voice/t_piper.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-06-01 | 06 | 2 | VOICE-03 | T-23 url | https-only override (localhost for tests) | unit | `nim c --path:src -r tests/voice/t_catalog.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-06-02 | 06 | 2 | VOICE-03 | T-23 tamper | md5 verified; atomic .part rename | unit | `nim c --path:src -r tests/voice/t_catalog.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-07-01 | 07 | 2 | VOICE-02 | T-23-03 | cost gate; unknown never auto-approved | unit | `nim c --path:src -r tests/voice/t_tts.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-07-02 | 07 | 2 | VOICE-03 | T-22-02 | key not in URL/body/errors | unit | `nim c --path:src -r tests/voice/t_tts.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-08-01 | 08 | 3 | VOICE-02 | — | no fallback on explicit backend; upload warning | unit | `nim c --path:src -r tests/voice/t_provider.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-08-02 | 08 | 3 | VOICE-03 | — | inapplicable knobs rejected | unit | `nim c --path:src -r tests/voice/t_provider.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-09-01 | 09 | 4 | VOICE-01 | T-22-05 | temp dir cleaned | unit | `nim c --path:src -r tests/voice/t_pipeline.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-09-02 | 09 | 4 | VOICE-01 | — | N/A | unit | `nim c --path:src -r tests/voice/t_pipeline.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-10-01 | 10 | 5 | VOICE-03 | — | N/A | unit | `nim c --path:src -r tests/voice/t_cli.nim` | ❌ W0 (created by plan) | ⬜ pending |
| 23-10-02 | 10 | 5 | VOICE-02 | T-23-03 | cost gate before any POST | unit+suite | `nim c --path:src -r tests/voice/t_cli.nim && nimble test` | ❌ W0 (created by plan) | ⬜ pending |
| 23-11-01 | 11 | 6 | VOICE-01 | — | N/A | e2e | `python tests/test_voice.py LocalVoiceTests SelectionTests CliSurfaceTests` | ❌ W0 (created by plan) | ⬜ pending |
| 23-11-02 | 11 | 6 | VOICE-02 | T-23-03 | non-TTY >$1 refused, no request sent | e2e | `python tests/test_voice.py` | ❌ W0 (created by plan) | ⬜ pending |
| 23-12-01 | 12 | 6 | VOICE-03 | — | N/A | docs | `grep -c "^## Voice-over" README.md` | ❌ W0 (created by plan) | ⬜ pending |
| 23-12-02 | 12 | 6 | VOICE-03 | — | N/A | docs | `grep -c "src/voice" .planning/codebase/ARCHITECTURE.md` | ❌ W0 (created by plan) | ⬜ pending |

Requirement-level map (from 23-RESEARCH.md):

| Requirement | Behavior | Test Type | Automated Command | File Exists | Status |
|-------------|----------|-----------|-------------------|-------------|--------|
| VOICE-01 | text/SRT/VTT/JSON -> narration audio with timestamp placement, overrun stretch/push, underrun silence | unit + e2e | `nim c --path:src -r tests/unit_voice`; `python tests/test_voice.py` | ❌ W0 | ⬜ pending |
| VOICE-02 | local Piper by default; auto selection; no silent fallback on explicit backend; cost gate before any ElevenLabs call | unit (provider/cost) + e2e (fake Piper, localhost mock) | same | ❌ W0 | ⬜ pending |
| VOICE-03 | `--voice`, `--list-voices`, `--download-voice` (size shown, md5 verified), `--speed` and engine knobs (inapplicable knobs rejected) | unit + e2e | same | ❌ W0 | ⬜ pending |

*Status: ⬜ pending · ✅ green · ❌ red · ⚠️ flaky*

---

## Wave 0 Requirements

- [ ] `tests/unit_voice.nim` — parser, placement, provider, cost, knob, command-builder tests
- [ ] `tests/test_voice.py` — E2E with fake Piper via `HONEYCLIP_PIPER` and localhost ElevenLabs/voices mocks
- [ ] Fixtures: `tests/fixtures/voices_small.json`, sample `.srt/.vtt/.json/.txt`, raw PCM ElevenLabs response
- [ ] Fake-piper launcher fixture (records argv, writes sine WAV)
- [ ] `HttpClientLike.post/get` header support + mock header recording
- [ ] `honeyclip.nimble` test task compiles and runs `unit_voice`

---

## Manual-Only Verifications

| Behavior | Requirement | Why Manual | Test Instructions |
|----------|-------------|------------|-------------------|
| Real Piper synthesis on Windows | VOICE-02 | Needs Piper install and a 63 MB voice model | Install Piper, `honeyclip voiceover --download-voice en_US-lessac-medium`, run on a .txt, listen |
| Real voice download | VOICE-03 | Network + 63 MB download | Confirm size prompt, md5 verified, voice listed by `--list-voices` |
| Audible ducking | VOICE-01 | Perceptual | `--video clip.mp4 --mix duck`, confirm original audio dips under narration and recovers |
| ElevenLabs live TTS | VOICE-02 | Needs a paid API key | Run with `ELEVENLABS_API_KEY` set and `--backend elevenlabs` |

---

## Validation Sign-Off

- [x] All tasks have `<automated>` verify or Wave 0 dependencies
- [x] Sampling continuity: no 3 consecutive tasks without automated verify
- [x] Wave 0 covers all MISSING references
- [x] No watch-mode flags
- [ ] Feedback latency < 120s
- [x] `nyquist_compliant: true` set in frontmatter

**Approval:** pending
