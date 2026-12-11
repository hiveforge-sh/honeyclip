---
status: partial
phase: 23-ai-voice-over
source: [23-VERIFICATION.md]
started: 2026-12-11
updated: 2026-12-11
---

## Current Test

[awaiting human testing]

## Tests

### 1. Real Piper synthesis and voice download
Install Piper (`pip install piper-tts`, or the rhasspy 2023.11.14-2 standalone release via HONEYCLIP_PIPER), run `honeyclip voiceover --download-voice en_US-lessac-medium`, then run `honeyclip voiceover script.txt` and listen.
expected: Size shown before download, md5 verified, voice listed in `--list-voices`, audible narration WAV produced
result: [pending]

### 2. Audible ducking
`honeyclip voiceover script.srt --video clip.mp4 --mix duck`
expected: Original audio dips under narration and recovers between lines
result: [pending]

### 3. ElevenLabs live TTS
Run with ELEVENLABS_API_KEY set and `--backend elevenlabs`; wait at the cost prompt a while before answering yes.
expected: Cost prompt appears (unless --yes), then audio is synthesized. Also exercises review finding WR-01 (keep-alive socket reuse across the prompt).
result: [pending]

## Summary

total: 3
passed: 0
issues: 0
pending: 3
skipped: 0
blocked: 0

## Gaps
