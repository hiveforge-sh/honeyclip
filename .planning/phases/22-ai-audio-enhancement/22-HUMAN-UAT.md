---
status: complete
phase: 22-ai-audio-enhancement
source: [22-VERIFICATION.md]
started: 2026-10-24T22:05:00Z
updated: 2026-12-11T00:00:00Z
---

## Current Test

[testing complete]

## Tests

### 1. Local backend with real DeepFilterNet
Run `honeyclip enhance <video> --backend=local` on a machine with `pip install deepfilternet`.
expected: Output file produced with audibly reduced noise, loudness normalized, A/V in sync
result: passed (2026-10-28, measured, not listened to)
note: DeepFilterNet 0.5.6 in a Python 3.11 venv with CPU torch/torchaudio 2.2.2 plus `soundfile` (without it torchaudio has no backend on Windows and DeepFilterNet fails; honeyclip correctly exits 1). On Windows-TTS speech mixed with pink noise, `--backend=local` raised the speech-to-noise gap from 21.8 dB to 30.8 dB (FFmpeg-only chain: 25.9 dB). Stereo input stayed stereo with distinct channels; DeepFilterNet handled stereo natively, so the per-channel fallback did not run. Found one gap, below.
Phase 31 (2026-12-17): pass - re-run on the DeepFilterNet venv, speech-to-noise gap 23.0 -> 40.5 dB (ffmpeg-only 29.1), -16.0 LUFS, measured not listened; see 31-UAT.md row 22-1

### 2. ElevenLabs backend with a real API key
Run `honeyclip enhance <short clip> --backend=elevenlabs --yes` with a real ELEVENLABS_API_KEY; then once without `--yes` to see the cost prompt.
expected: Voice Isolator response accepted, decoded and loudness-normalized into the output; cost prompt appears without --yes
result: skipped
reason: no ElevenLabs API key yet
Phase 31 (2026-12-18): deferred - DEC-2 not run (no spend on paid APIs); see 31-UAT.md row 22-2

### 3. Listening test and long-file chunking
Listen to ffmpeg-backend and neural-backend output; check chunking on a real file longer than one hour.
expected: No audible seams at chunk crossfades; A/V stays in sync over the full duration
result: pass (2026-12-11, ffmpeg backend, synthetic file)
reported: "the background hiss sounds consistent across the test, it never completely goes away, but it works."
note: Listened on synthetic files, since the earlier outputs and the DeepFilterNet venv were gone: 51 s of Windows-TTS speech with pink noise and 60/120/180 Hz hum, and a 65-min video (on-screen clock, white flash plus 1 kHz beep at every whole minute) built from the same mix. `--backend=ffmpeg` output was 3900.003 s for a 3900.000 s input. No seams heard at the six chunk boundaries. Residual hiss stays at a steady level throughout (expected from afftdn; not pumping). The neural backend was not listened to: DeepFilterNet was not installed for this run.
observation: silencedetect in chunkAtSilence uses a fixed -30 dB threshold on the pre-cleanup audio. On this file the noise bed sat above it, no silences were found, and every chunk was a hard cut at an exact 600 s multiple. Crossfades still hid the cuts, but on noisy input chunking never aligns with pauses.
observation: the short sample came out at -17.4 LUFS integrated with true peak -2.0 dB, not -16; the -2 dB limiter appears to take the last 1.4 dB on peaky speech.
note: Sync and track preservation were measured (not listened to) on a copy of a 2h49m, 6-track OBS recording with `--backend=ffmpeg`: every track 2:49:36.00, tracks 2-6 bit-identical. The listening part is still open.
Phase 31 (2026-12-18): pass - verified by user 2026-12-18, A/B listen of original vs ffmpeg vs neural via run-visual-audio.cmd; see 31-UAT.md row 22-3

## Summary

total: 3
passed: 2
issues: 0
pending: 0
skipped: 1
blocked: 0

## Gaps

### G-1: loudnorm falls back to dynamic mode and lifts residual noise
status: resolved (2026-10-28)
resolution: the second loudness pass is now one constant gain plus a 4x-oversampled peak limiter at -2 dB, so it can never go dynamic. Re-measured on the same speech: DeepFilterNet 35.2 dB speech-to-noise (raw DeepFilterNet 35.5, was 30.8), FFmpeg-only 30.1 dB (was 26.0), output -16.2 / -16.3 LUFS with true peak -2.0 dB. Regression test: "loudness step is one constant gain, so quiet noise is not lifted" in tests/unit_audio.nim (the old pass fails it by 13.7 dB).
found_by: test 1
detail: DeepFilterNet alone left a 35.5 dB speech-to-noise gap; after honeyclip's chain it was 30.8 dB. The two-pass `loudnorm` asks for `linear=true`, but when the gain needed for -16 LUFS would push true peak above -1.5 dBTP (here input_tp -3.24 dB, gain +4 dB), FFmpeg silently switches to dynamic normalization, which raises quiet passages and with them the leftover noise. Affects every backend; also why the 2h49m test file ended at -17.4 LUFS instead of -16.
fix_idea: apply the gain linearly and handle peaks with a true-peak limiter (or lower the target) so loudnorm never falls back to dynamic mode.
