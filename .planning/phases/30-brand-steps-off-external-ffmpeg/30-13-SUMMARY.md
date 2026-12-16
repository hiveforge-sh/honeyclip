---
phase: 30-brand-steps-off-external-ffmpeg
plan: 13
subsystem: docs
tags: [BRAND-09, BRAND-06, BRAND-05, goldens, full-suite, docs]
requires: [30-12]
provides:
  - Windows golden and full-suite gate on the GPL (L2) build
  - README "Which commands need an external ffmpeg" section, lookup orders, release file placement
  - CLAUDE.md brand build notes; TROUBLESHOOTING.md brand entries
affects: [30-14]
tech-stack:
  added: []
  patterns: []
key-files:
  created: []
  modified:
    - README.md
    - CLAUDE.md
    - TROUBLESHOOTING.md
decisions:
  - "Path A reference-switch task: n/a, Path B (HONEYCLIP_BRAND_FFMPEG is the documented brand-binary override)"
  - "tests/test.py not run: PyAV is missing and package installs are not auto-approved"
metrics:
  duration: "about 45 min"
  completed: 2026-12-16
requirements: [BRAND-09, BRAND-06, BRAND-05]
---

# Phase 30 Plan 13: Windows gate and BRAND-09 docs Summary

On Windows, every golden, no-ffmpeg and brand suite passes on the rebuilt GPL binary. The full Nim suite passes, 62 files with 0 failures, and the whole `tests/test_batch.py` E2E passes, 88/88. The README now has the "Which commands need an external ffmpeg" section. Its lookup orders match exe.nim, and it covers HONEYCLIP_BRAND_FFMPEG (still honoured by the code) and the release file placement. CLAUDE.md and TROUBLESHOOTING.md are updated to match.

## Branch check
This is the same check as 30-12, and it passes. 30-09, 30-10 and 30-11 are `status: skipped`, with commits 8b4fa17d, 23cd889b and 917673ac. 30-07 and 30-08 are not skipped. Path B is chosen.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 | Windows golden and full-suite gate | no file change (evidence below) |
| 2 | Path A reference-switch decision | n/a, Path B (no change) |
| 3 | BRAND-09 docs | 9d5e7799 |

## Task 1 evidence (binary from 30-12 `nimble make`, honeyclip.exe 12:51 local)

GOLDEN lines (BRAND-06 Windows). The `-k golden` run after the rebuild and the full `test_batch.py` run gave identical lines:
```
GOLDEN caption-burn ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000
GOLDEN join ssim=0.99994 psnr=69.55 dframes=0 ddur_v=0.0333 ddur_a=0.0230
GOLDEN watermark ssim=0.99912 psnr=51.51 dframes=0 ddur_v=0.0000 ddur_a=0.0000
GOLDEN batch-captions ssim=1.00000 psnr=inf dframes=0 ddur_v=0.0000 ddur_a=0.0000
```
No threshold was changed.

| Suite | Result |
|-------|--------|
| `python tests/test_batch.py -k golden` | 4/4 OK |
| `python tests/test_batch.py -k noffmpeg` | 6/6 OK |
| `python tests/test_batch.py -k "test_brand."` | 18/18 OK |
| `python tests/test_batch.py` (full) | 88/88 OK, 299 s (`build/test_batch-30-13.log`) |
| `tests/unit` | rc=0, 447 OK |
| `tests/unit_audio` | rc=0, 108 OK |
| `tests/unit_voice` | rc=0, 169 OK |
| `tests/unit_broll` | rc=0, 83 OK |
| `tests/social/t_*` (20 files) | all rc=0, 0 FAILED |
| `tests/batch/t_*` (18 files) | all rc=0, 0 FAILED |
| `tests/ml/t_*` (21 files) | all rc=0, 0 FAILED; t_cuda_parity and t_modelcache_live are opt-in and report 0 tests |
| `python tests/test.py` | **not run**: `ModuleNotFoundError: No module named 'av'` |

- The full Nim run took 1640 s; the log is `build/fullsuite-30-13.log`.
- It used the same file set as `nimble test` (unit, unit_audio, unit_voice, social, batch, ml), compiled one at a time.
- Failure classification: there were no failures, so there was nothing to classify as Phase 30, pre-existing or unclassified.
- **tests/test.py:** neither Python 3.14 nor 3.11 has PyAV. `C:\Users\Preston\AppData\Local\Temp\hcvenv` exists but is empty. Installing `av` is a package install, which the executor rules exclude from auto-fixes, so this suite is an open gap. Phase 25-09 ran it from a throwaway venv after `pip install av`; that run had 10 failures that were never classified, in non-brand commands.

## Task 2
n/a, Path B. HONEYCLIP_BRAND_FFMPEG stays in `src/util/exe.nim` and `src/batch/validate.nim` as the documented override for the brand binary.

## Task 3 evidence
- The plan's verify chain printed `docs-ok`:
  - the heading exists;
  - every command is inside the section: enhance, voiceover, broll, ffprobe, reframe, clips, analyze, chapters, export, meta, caption burn;
  - HONEYCLIP_BRAND_FFMPEG is in both src and README.
- Non-ASCII bytes in the added lines, checked with Python: README 0, CLAUDE.md 0, TROUBLESHOOTING.md 0. README is still valid cp1252, and TROUBLESHOOTING.md keeps CRLF.
- **README:**
  - The new top-level section sits before "Face detection and GPU". It has a Q6 table for Path B and the external lookup order from exe.nim: HONEYCLIP_FFMPEG, then beside the app, `build/`, `build/bin/`, then absolute PATH entries, with ffprobe from beside that ffmpeg.
  - It gives the ffmpeg-hc lookup: HONEYCLIP_BRAND_FFMPEG, then beside the app, then `build/bin`, with no PATH or HONEYCLIP_FFMPEG fallback.
  - It lists the release files: `ffmpeg-hc-<os>-<arch>` saved as `ffmpeg-hc`, and the Windows `.exe` with its MinGW DLLs (from 30-08); `LiberationSans-Bold.ttf` with `LICENSE-LiberationFonts-OFL.txt` (from 30-05); `THIRD_PARTY_NOTICES.md` (from 30-12).
  - It names the default caption font.
  - The enhance "Requirement" paragraph, with its wrong `build/ffmpeg` order, is fixed and links to the new section.
  - The batch brand bullets say brand steps use ffmpeg-hc and the bundled font.
- **CLAUDE.md:** a "Brand build (Phase 30)" subsection covers:
  - the zlib, FreeType, FriBidi, HarfBuzz and libass packages and the brand filters;
  - `--enable-gpl` (L2) and `HONEYCLIP_FF_DEPS_ONLY=1`;
  - ffmpeg-hc, and that `nimble make` copies ffmpeg-hc, the DLLs and the font.
- **TROUBLESHOOTING.md:** a "Brand Steps and Captions" section (also in the table of contents) covers the missing ffmpeg-hc message, the "this build lacks the 'X' filter (rebuild with nimble makeff)" message and its override variant, and the caption font not-found and sha256-mismatch errors.

## Deviations from Plan
1. **[Gap] `python tests/test.py` was not run,** because PyAV is missing (see above). It needs the user's approval to `pip install av` into a throwaway venv.
2. **[Order] The docs were drafted while the 30-12 FFmpeg build ran.** That was a docs-only edit with no compile. They were committed after Tasks 1-2.
3. **[Note] No separate `nimble test` invocation.** The full-suite script compiles the same test files one at a time, with the plan's flags.

## Known Stubs
None.

## Threat Flags
None. T-30-26 is mitigated: the docs gate ties HONEYCLIP_BRAND_FFMPEG in the README to its presence in src. T-30-27 needed no classification, because nothing failed.

## Self-Check: PASSED
- Commit 9d5e7799 exists.
- README has the section, and `docs-ok` printed.
- The logs `build/fullsuite-30-13.log` and `build/test_batch-30-13.log` exist.
