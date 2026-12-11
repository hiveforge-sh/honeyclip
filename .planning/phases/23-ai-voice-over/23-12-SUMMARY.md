---
phase: 23-ai-voice-over
plan: 12
subsystem: docs
tags: [docs]
requires: ["23-10"]
provides: [README Voice-over section, codebase maps for voiceover]
key-files:
  modified: [README.md, .planning/codebase/INTEGRATIONS.md, .planning/codebase/ARCHITECTURE.md]
requirements-completed: [VOICE-01, VOICE-02, VOICE-03]
metrics:
  completed: 2026-12-11
---

# Phase 23 Plan 12: Voice-over docs Summary

README gains a `## Voice-over` section (inputs and timing, Piper install both ways, voices, backends, ElevenLabs pricing and cost gate, mixing, style knobs, config). INTEGRATIONS.md and ARCHITECTURE.md now list Piper, the piper-voices catalog, ElevenLabs TTS, the env vars and the `src/voice/` module map.

## Tasks
1. README section, commit e77c569a. Flags checked against `honeyclip voiceover --help`; all match.
2. Codebase maps, second commit (`docs(23-12): codebase maps for voiceover`).

## Deviations from Plan
- README is not UTF-8 (cp1252-style bytes), so it was edited with a latin-1 round trip to leave existing content untouched.
- INTEGRATIONS.md's "None detected" line was replaced, since it is no longer true.

## Known Stubs
None.

## Self-Check: PASSED
