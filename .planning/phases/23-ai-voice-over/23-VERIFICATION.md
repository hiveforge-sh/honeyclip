---
phase: 23-ai-voice-over
verified: 2026-12-11T00:00:00Z
status: human_needed
score: 3/3 must-haves verified (automated); 4 manual items outstanding
human_verification:
  - test: "Install Piper, run `honeyclip voiceover --download-voice en_US-lessac-medium`, then run voiceover on a .txt and listen"
    expected: "Size shown, md5 verified, voice listed in --list-voices, audible narration WAV produced"
    why_human: "Needs real Piper and a 63 MB model download"
  - test: "`honeyclip voiceover script.srt --video clip.mp4 --mix duck`"
    expected: "Original audio dips under narration and recovers"
    why_human: "Perceptual"
  - test: "Run with ELEVENLABS_API_KEY and `--backend elevenlabs`"
    expected: "Cost prompt appears (unless --yes), then audio is synthesized"
    why_human: "Needs a paid API key; also exercises WR-01 (keep-alive socket reuse across the interactive prompt)"
---

# Phase 23: AI Voice-Over Verification Report

**Phase Goal:** Users can generate voice-over narration from transcript text.
**Status:** human_needed (no automated gaps)
**Re-verification:** No

## Observable Truths

| # | Truth | Status | Evidence |
|---|-------|--------|----------|
| 1 | User can generate narration from text or transcript (VOICE-01) | VERIFIED | `src/cmds/voiceover.nim` (344 lines) plus `src/voice/script.nim` (.txt/.srt/.vtt/transcript .json), `timing.nim`, `pipeline.nim`, `mix.nim`. `voiceover --help` documents all of these. `tests/test_voice.py` passes (31 tests, re-run). |
| 2 | Local TTS engine is the default (VOICE-02) | VERIFIED | `provider.nim` `resolveVoiceProvider`: auto prefers local Piper when installed with the voice. ElevenLabs is only a fallback and warns that the text is uploaded. `piper.nim` drives Piper (tested via `fake_piper.py`). Real Piper not run (manual). |
| 3 | Voice/model selectable via CLI flag (VOICE-03) | VERIFIED | `--voice`, `--model`, `--backend`, `--list-voices`, `--download-voice` and `--lang` are in the help. `catalog.nim` handles listing and download with md5 checking. Covered by tests. |

**Score:** 3/3

## Requirements Coverage

| Requirement | Plans | Status |
|-------------|-------|--------|
| VOICE-01 | 23-02, 03, 04, 09, 10, 11, 12 | SATISFIED |
| VOICE-02 | 23-01, 05, 07, 08, 09, 10, 11, 12 | SATISFIED (real Piper manual) |
| VOICE-03 | 23-01, 05, 06, 07, 08, 10, 11, 12 | SATISFIED |

All three IDs are claimed in PLAN frontmatter and match REQUIREMENTS.md. There are no orphans. They are still Pending in REQUIREMENTS.md, as intended.

## Behavioral Checks

- `python tests/test_voice.py`: 31 tests OK (re-run here).
- `./honeyclip.exe voiceover --help`: renders.
- Orchestrator evidence: `nimble test` exit 0, `nimble make` succeeds, `test_audio.py` 21 OK.
- Debt markers (TODO/FIXME/XXX/TBD) in `src/voice/*` and `voiceover.nim`: none.

## Review Warnings (23-REVIEW.md: 0 blockers, 7 warnings)

None breaks the phase goal. Worth fixing as follow-up:
- **WR-01:** the HttpClient is reused across the interactive cost prompt, so the ElevenLabs POST may hit a closed socket (intermittent failure). Affects the paid optional backend only. Fix: send `Connection: close`.
- **WR-03:** the output==input guard is case-sensitive on Windows, so ffmpeg `-y` could overwrite the source video. Use `cmpPaths`.
- WR-02 (unvalidated URL override), WR-04 (NaN passes range checks), WR-05 (missing flag value is silently dropped), WR-06 (weak download integrity), WR-07 (uncaught IO errors in the pipeline) are low impact.

## Gaps

None blocking. The remaining items are the manual checks above (real Piper, voice download, ducking, ElevenLabs live), all listed in 23-VALIDATION.md.

_Verifier: Claude (gsd-verifier)_
