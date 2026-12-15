# Project Retrospective

*A living document updated after each milestone. Lessons feed forward into future planning.*

## Milestone: v2.0 — Workflow, Performance & AI Features

**Shipped:** 2026-12-15
**Phases:** 12 (15-26) | **Plans:** 88 | **Timeline:** 2026-02-13 → 2026-12-15

### What Was Built
- Template-driven batch processing with brand settings, progress/ETA, resume and parallel workers
- Virality scoring and chapter detection with MP4 and NLE export
- 720p proxy previews at 8.5× realtime on the CPU
- AI B-roll, audio cleanup and voice-over, local-first with cost-gated API fallback
- Direct posting to YouTube, TikTok and Instagram Reels with scheduling and a double-post guard
- GPU face detection (YuNet on ONNX Runtime 1.30.1) with CUDA/CoreML/CPU fallback, now working on Windows

### What Worked
- The milestone audit before archiving: the first one found 14 unmet requirements and 4 integration breaks that the per-phase checks had passed. Phases 25 and 26 closed them, and the re-audit confirmed each with live runs.
- Code review before verification caught real blockers each phase (e.g. DLL search hijack, a duration bug introduced by a fix, OrtValue double free).
- Opt-in, user-approved checkpoints for hardware and downloads (CUDA install, ArcFace model) kept the agent off the user's system setup.
- Measuring instead of assuming: the ArcFace input-range experiment and the CPU-vs-CUDA parity tool settled questions that reading code could not.

### What Was Inefficient
- Phases 15, 16 and 19 shipped modules and unit tests that nothing called (GPU loader, buffer pool, brand templates in batch). Tests passed on code that wasn't wired in, so two whole gap-closure phases were needed.
- Early phases (15-20) predate Nyquist validation and hands-on UAT, leaving verification debt that was never paid down.
- Windows GPU setup cost several rounds: an old CUDA runtime from another app on PATH, a missing cuDNN, and installers the in-app browser couldn't download.

### Patterns Established
- Every new module needs a caller in a shipped command before its phase can pass; verify wiring, not just unit tests.
- Load native runtimes by absolute path and remove the current directory from the DLL search.
- Injectable probes (`dfAvailable`, backend probes) so fallback chains are testable without hardware.
- Tests use mocks only: no real network, keys or browsers; live checks go in HUMAN-UAT files.

### Key Lessons
1. Audit integration across phases before declaring a milestone done; per-phase verification misses unwired code.
2. A success criterion like "uses X" needs a check that runs a real command through X.
3. Record user-installed prerequisites (CUDA, cuDNN, VC++ runtime) in the README the moment they are discovered.

### Cost Observations
- Model mix: mostly Opus for orchestration, with sub-agents for execution, review and verification
- Notable: gap-closure phases (25, 26) took 33 plans, more than phases 15-22 combined (24)

---

## Cross-Milestone Trends

### Process Evolution

| Milestone | Phases | Plans | Key Change |
|-----------|--------|-------|------------|
| v1.0 | 10 | 49 | Initial GSD workflow |
| v1.1 | 4 | 10 | Tech-debt-only milestone |
| v2.0 | 12 | 88 | Milestone audit drove two gap-closure phases; code review and HUMAN-UAT added per phase |

### Top Lessons (Verified Across Milestones)

1. Debt left at a milestone close gets its own milestone or phase later (v1.0 → v1.1, v2.0 audit → phases 25-26); budget for it up front.
