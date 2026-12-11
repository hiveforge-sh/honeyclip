---
phase: 23
slug: ai-voice-over
status: draft
nyquist_compliant: false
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

Filled in by the planner/executor per task. Requirement-level map (from 23-RESEARCH.md):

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

- [ ] All tasks have `<automated>` verify or Wave 0 dependencies
- [ ] Sampling continuity: no 3 consecutive tasks without automated verify
- [ ] Wave 0 covers all MISSING references
- [ ] No watch-mode flags
- [ ] Feedback latency < 120s
- [ ] `nyquist_compliant: true` set in frontmatter

**Approval:** pending
