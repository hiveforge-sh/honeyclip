# Phase 30: Brand Steps Off External ffmpeg - Context

**Gathered:** 2026-12-16
**Status:** Ready for planning
**Source:** ROADMAP "Decisions recorded", 30-RESEARCH.md, user answers 2026-12-16

<domain>
## Phase Boundary

Branded batches (watermark, intro/outro, burned captions) and `caption burn` run with no ffmpeg on PATH and match the previous external-ffmpeg output. `batch --check` probes the filters brand steps need. `.flv` leaves the brand containers. Docs list the commands that still need an external ffmpeg. Requirements: BRAND-05..09.

Out of scope: FFMPEG-F1 (the ~20 other external-ffmpeg call sites stay on the PATH ffmpeg).
</domain>

<decisions>
## Implementation Decisions

### D-01: Build spike first, path chosen at a checkpoint
Plan 30-01 rebuilds FFmpeg with the filters overlay, colorchannelmixer, concat, fps, setsar, ass, plus zlib (PNG decoder) and libass + FreeType + HarfBuzz + FriBidi, with no fontconfig. It fixes the build traps from research (meson per-package options, zlib static name on Windows, libass font-provider flag, nim.cfg link libs). It ends in a blocking decision checkpoint with the evidence: build success, binary sizes, license note. There the user picks:
- **Path A:** in-process libavfilter, run as a honeyclip subprocess per pass;
- **Path B:** a curated CLI.

Only the chosen path gets built. The license question (research Open Question 2) and Path A's test-only external switch (Open Question 7) are decided at the same checkpoint.

### D-02: Path B naming: `ffmpeg-hc`, brand only
If Path B wins, the CLI is built with `--progs-suffix=-hc` and shipped beside honeyclip as `ffmpeg-hc`. It is resolved only for brand steps and `caption burn`. `besideApp("ffmpeg")` and every other command keep today's resolution, so nothing else regresses. FFMPEG-F1 stays deferred.

### D-03: Gate the fps side effect
Enabling the `fps` filter must not change face analysis. `faces.nim:368` keeps its current behaviour; the fps prefilter there stays off, by a gate that does not depend on whether the filter exists. Phase 28/29 metrics stay valid.

### D-04: Bundle Liberation Sans Bold
Ship Liberation Sans Bold (SIL OFL 1.1, the same character widths as Arial) in the repo, with its license file, and copy it beside the binary. Brand captions and `caption burn` always pass it through `fontsdir` when the user gives no font, on every OS. Pin and hash-check the font file. A missing font is a clear error, never a silent blank burn.

### D-05: Cross-OS proof via a PR at phase end
- Windows goldens are verified locally.
- At the end of the phase, push a `phase-30` branch and open a PR so `smoke.yml` runs Linux (x64, arm) and macOS.
- **The executor must stop and ask the user right before pushing**: this is a checkpoint:human-action, never automatic.
- The smoke run was already red before this phase (2026-12-15). Failures unrelated to Phase 30 are recorded, not fixed here.

### D-06: `.flv` dropped
`.flv` is removed from BrandContainers. Asking for it gives a clear error naming the supported containers.

### Claude's Discretion
- Golden thresholds: duration, frame count, SSIM/PSNR. Calibrate them in the spike.
- Package build-system choices, following the research recommendations.
- Wave layout.
</decisions>

<canonical_refs>
## Canonical References

- `.planning/phases/30-brand-steps-off-external-ffmpeg/30-RESEARCH.md`: configure delta, build recipe, pitfalls 1-11, call-site list, validation architecture
- `.planning/research/SUMMARY.md`, `PITFALLS.md`: milestone-level brand risks
- `honeyclip.nimble`: makeff/makeffwin, filter whitelist (~line 1169), mesonBuild (~1020)
- `src/batch/brandsteps.nim`, `src/batch/validate.nim`, `src/batch/runner.nim`, `src/cmds/batch.nim`, `src/cmds/caption.nim`
- `.github/workflows/smoke.yml`
</canonical_refs>

<specifics>
## Specific Ideas
- Keep the existing graph strings and argv. Add an A/B golden test against the old external path, which stays as a fallback until Windows parity passes.
- Windows build quirk: compile with `bash tests/run_nim_test.sh`; never run two compiles at once; an FFmpeg rebuild takes 1-2 h and runs in the background.
</specifics>

<deferred>
## Deferred Ideas
- FFMPEG-F1: the other ~20 external-ffmpeg commands.
</deferred>

---
*Phase: 30-brand-steps-off-external-ffmpeg*
