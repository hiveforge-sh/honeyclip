---
phase: 30-brand-steps-off-external-ffmpeg
plan: 06
subsystem: batch
tags: [brand, validation, capabilities, check, BRAND-07]
requires: [30-01, 30-02, 30-05]
provides:
  - BrandCaps, probeBrandCaps(), allBrandCaps(), brandNeeds(), neededFilters() in src/batch/validate.nim
  - ValidateCtx.caps and ValidateCtx.bundledFontErr (ValidateCtx.ffmpeg removed)
  - checkOutputs(..., caps) reports missing VP9/Opus once for inputs kept as .webm
  - "`batch --check` line `[batch] Brand: filters OK (...)`"
affects: [30-07, 30-08, 30-13]
tech-stack:
  added: []
  patterns: [in-process capability probe as proxy for the ffmpeg-hc built from the same tree]
key-files:
  created: []
  modified:
    - src/batch/validate.nim
    - src/cmds/batch.nim
    - tests/batch/t_validate.nim
decisions:
  - "BrandNeed carries a 4th field `ext` (logo or output extension) so decoder/encoder messages can name it"
  - "libx264 + aac are reported under field `brand`; VP9/Opus under `outputFormat`"
  - "Capability problems are skipped for NLE outputFormat (the NLE+brand refusal already covers it)"
metrics:
  duration: "about 35 min"
  completed: 2026-12-16
requirements: [BRAND-07]
---

# Phase 30 Plan 06: Brand capability probes Summary

`batch` validation no longer looks for an ffmpeg. It probes the linked libavfilter/libavcodec for exactly what the enabled brand steps need (watermark: overlay, format, scale, plus colorchannelmixer below full opacity and the png/mjpeg logo decoder; join: scale, pad, setsar, fps, format, concat, aresample, aformat, anullsrc; captions: ass and the bundled font; encoders libx264/aac, or libvpx-vp9/libopus for webm). Each missing item is one problem naming the template field, exit 2. `--check` prints `[batch] Brand: filters OK (...)` when brand steps are on.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 (RED) | Failing capability tests | cd6c22d8 |
| 1 (GREEN) | BrandCaps, needs and problems; ffmpeg field removed | 8cc05f54 |
| 2 | --check Brand line, caps passed to checkOutputs | 20b9af45 |

## Evidence

- RED: t_validate failed to compile (`undeclared field: 'caps'`).
- GREEN: `bash tests/run_nim_test.sh tests/batch/t_validate.nim` -> `RUN_NIM_TEST: rc=0 ok=36 failed=0`; `no-ffmpegBin` (validate.nim no longer imports util/exe).
- The real-build probe test passes: every filter, png/mjpeg, libx264/aac/libopus and (under enable_vpx) libvpx-vp9 are present; bundledFontErr is "".
- t_batch_cli rc=0 ok=8; t_brandsteps rc=0 ok=11; t_runner rc=0 ok=19.
- `nimble make`: honeyclip.exe mtime 11:19:20 -> 11:49:13 (spurious "Failed to execute task" as usual). Log `build/make-30-06.log`.
- `python tests/test_batch.py -k noffmpeg_check`: 2/2 OK (test_noffmpeg_check and test_noffmpeg_check_captions).
- `python tests/test_batch.py -k refuse`: 8/8 OK.
- `python tests/test_batch.py -k "test_brand."`: 18/18 OK (still on the external ffmpeg at this point).
- After this plan: `-k noffmpeg` 6 run, 4 failures (the four brand-pass tests, tripwire; 30-07). `-k golden` 4 run, 4 failures (tripwire on the new side; 30-07).

## Deviations from Plan

1. **BrandNeed has four fields** (`field, kind, name, ext`) rather than three, so the decoder and encoder messages can name the logo/output extension without recomputing it.
2. **Unused `util/exe` import removed** from validate.nim once ffmpegBin was gone.

## TDD Gate Compliance
`test(30-06)` cd6c22d8 precedes `feat(30-06)` 8cc05f54.

## Known Stubs
None.

## Threat Flags
None. T-30-11 mitigated: missing components are refused before any file is edited.

## Self-Check: PASSED
- Commits cd6c22d8, 8cc05f54, 20b9af45 exist.
- validate.nim contains `probeBrandCaps`, `avfilter_get_by_name`, `bundledFontPath(`; batch.nim contains `Brand:`.
