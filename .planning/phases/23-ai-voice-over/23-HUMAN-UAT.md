---
status: complete
phase: 23-ai-voice-over
source: [23-VERIFICATION.md]
started: 2026-12-11
updated: 2026-12-18
---

## Current Test

[testing complete]

## Tests

### 1. Real Piper synthesis and voice download
Install Piper (`pip install piper-tts`, or the rhasspy 2023.11.14-2 standalone release via HONEYCLIP_PIPER), run `honeyclip voiceover --download-voice en_US-lessac-medium`, then run `honeyclip voiceover script.txt` and listen.
expected: Size shown before download, md5 verified, voice listed in `--list-voices`, audible narration WAV produced
result: pass (verified by user 2026-12-18)
Phase 31 (2026-12-18): pass - Piper voice narration 38.57 s, 24 kHz mono; voice already installed (md5 checked in pre-check); see 31-UAT.md row 23-1

### 2. Audible ducking
`honeyclip voiceover script.srt --video clip.mp4 --mix duck`
expected: Original audio dips under narration and recovers between lines
result: pass (verified by user 2026-12-18)
Phase 31 (2026-12-18): pass - ducking audible, original tone dips about 11 dB under narration and recovers; separate finding F-10 (blocker, open: gap closure): output audio ends with the narration (7.9 s) while the video runs 10 s; see 31-UAT.md row 23-2

### 3. ElevenLabs live TTS
Run with ELEVENLABS_API_KEY set and `--backend elevenlabs`; wait at the cost prompt a while before answering yes.
expected: Cost prompt appears (unless --yes), then audio is synthesized. Also exercises review finding WR-01 (keep-alive socket reuse across the prompt).
result: skipped
reason: DEC-2 not run (no spend)
Phase 31 (2026-12-18): deferred - DEC-2 not run (no spend on paid APIs); see 31-UAT.md row 23-3

## Summary

total: 3
passed: 2
issues: 0
pending: 0
skipped: 1
blocked: 0

## Gaps
