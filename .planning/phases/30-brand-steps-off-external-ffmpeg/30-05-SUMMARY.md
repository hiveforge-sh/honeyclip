---
phase: 30-brand-steps-off-external-ffmpeg
plan: 05
subsystem: render
tags: [captions, font, libass, fontsdir, D-04, release]
requires: [30-01, 30-04]
provides:
  - assets/fonts/LiberationSans-Bold.ttf (liberation-fonts 2.1.5, SIL OFL 1.1) with license and PROVENANCE.txt
  - src/render/bundledfont.nim (BundledFontName, BundledFontLicenseName, BundledFontSha256, bundledFontDirs, bundledFontPathIn, bundledFontPath)
  - prepareCaptionFilter stages the bundled font through fontsdir when no font is given
  - nimble copyCaptionFont() in task make (every OS) and task windows
  - release assets LiberationSans-Bold.ttf and LICENSE-LiberationFonts-OFL.txt (Linux x86_64 job only)
affects: [30-07, 30-08, 30-13, 30-14]
tech-stack:
  added: [Liberation Sans Bold 2.1.5 (OFL 1.1)]
  patterns: [sha256-pinned runtime asset beside the binary, dev-tree assets/fonts fallback]
key-files:
  created:
    - assets/fonts/LiberationSans-Bold.ttf
    - assets/fonts/LICENSE-LiberationFonts-OFL.txt
    - assets/fonts/PROVENANCE.txt
    - src/render/bundledfont.nim
    - tests/batch/t_bundledfont.nim
  modified:
    - src/render/captions.nim
    - honeyclip.nimble
    - .gitignore
    - .gitattributes
    - .github/workflows/build.yml
    - tests/unit.nim
    - tests/batch_e2e/test_brand.py
decisions:
  - "Bundled font: liberation-fonts 2.1.5 TTF tarball (latest release); its sha256 was cross-checked against Homebrew's font-liberation cask pin because the release publishes no digest"
  - "Release font assets are named LiberationSans-Bold.ttf and LICENSE-LiberationFonts-OFL.txt (for 30-13's README)"
metrics:
  duration: "about 40 min"
  completed: 2026-12-16
---

# Phase 30 Plan 05: Bundle Liberation Sans Bold Summary

Liberation Sans Bold 2.1.5 (SIL OFL 1.1) is now in `assets/fonts/` with its license and recorded provenance, and its sha256 is pinned in code and in the nimble file. `nimble make` hash-checks it and copies it and the license beside honeyclip. When no font is given, `caption burn` and brand captions always stage it through `fontsdir`. If it is missing or altered, honeyclip stops with a clear error naming the file and every directory it searched.

## Tasks

| Task | Name | Commit |
|------|------|--------|
| 1 (RED) | Failing resolver test | e0bd9498 |
| 1 (GREEN) | Pinned font assets and resolver module | 3545aaf1 |
| 2 | Always stage the bundled font; copy beside the binary; release packaging | 5958d244 |

## Font provenance (D-04, T-30-08)

- **Release:** liberationfonts/liberation-fonts tag 2.1.5, the GitHub "latest" release, published 2021-09-30.
- **Asset:** `https://github.com/liberationfonts/liberation-fonts/files/7261482/liberation-fonts-ttf-2.1.5.tar.gz`, linked from the release notes.
- **No published digest.** The release has no GitHub release assets, so GitHub has no digest for it.
- **Tarball sha256:** computed `7191c669bf38899f73a2094ed00f7b800553364f90e2637010a69c0e268f25d0`. It matches the independent pin in Homebrew's `font-liberation` cask, which uses the same URL. The check was done before extraction.
- **Handling:** the tarball was downloaded into its own empty scratch directory. Its member list was inspected and has no absolute or `..` paths. It was extracted with tar into a second empty directory, and only `LiberationSans-Bold.ttf` and `LICENSE` were copied.
- **License:** `LICENSE` is the SIL Open Font License 1.1, confirmed before copying. It is stored unmodified as `LICENSE-LiberationFonts-OFL.txt`.
- **TTF sha256:** `788abee4c806d660e8aee46689dd8540cd4bb98da03dcc9d171ce3efd99a9173` (414,456 bytes). Its family name is "Liberation Sans".
- Full record: `assets/fonts/PROVENANCE.txt`.

## Release assets (for 30-13 README)

`build.yml` step "Upload caption font to Release" runs only in the `ubuntu-24.04` matrix job and uploads `LiberationSans-Bold.ttf` and `LICENSE-LiberationFonts-OFL.txt`. Release users must put `LiberationSans-Bold.ttf` beside the honeyclip binary. The YAML parses.

## Verification

- `bash tests/run_nim_test.sh tests/batch/t_bundledfont.nim`: `RUN_NIM_TEST: rc=0 ok=8 failed=0`. The RED run before the module existed failed to compile ("cannot open file: render/bundledfont").
- `bash tests/run_nim_test.sh tests/unit.nim`: `RUN_NIM_TEST: rc=0 ok=447 failed=0`.
- `nimble make`: honeyclip.exe mtime changed from 10:56:12 to 11:19:20. The log ends with "Copied LiberationSans-Bold.ttf and its OFL license next to honeyclip". Both files sit beside honeyclip.exe.
- `python tests/test_batch.py -k Font`: 4/4 OK (BundledFontTests x2, CaptionFontTests x2).
- `python tests/test_batch.py -k "test_brand."`: 18/18 OK, including CaptionBrandTests and FullFieldBrandTests, which now caption with the bundled font.
- Missing-font error text (copied app without the TTF): `Error! caption font LiberationSans-Bold.ttf not found beside honeyclip (looked in <app dir>, <app dir>\assets\fonts, <parent>\assets\fonts, <grandparent>\assets\fonts); reinstall honeyclip or run nimble make, or pass --font <file>`. Exit code 1, and no output file is left behind.
- `-k noffmpeg` after this plan: still 6/6 red for the 30-04 baseline reasons (tripwire on brand passes; no "Brand:" line in `--check`). The app copy now includes the font.

## Deviations from Plan

1. **[Rule 3 - Blocking] No published release digest.** The plan expected a digest published with the GitHub release asset. The 2.1.5 release, like every liberation-fonts release, links its tarballs from the notes and publishes no digest. The computed sha256 was cross-checked against Homebrew's independent pin for the same URL before extraction, and both are recorded in PROVENANCE.txt.
2. **[Rule 2 - Correctness] `.gitattributes` gained `*.ttf binary`.** `core.autocrlf=true` is set on this machine. The pinned hash must never be at risk from line-ending conversion.
3. **The nimble pin check moved to Task 2,** as the plan allowed, so Task 1's commit is green. It checks for the exact `CaptionFontSha256 = "<hex>"` line.
4. **Forward declaration of `getFileHash`** in honeyclip.nimble. `copyCaptionFont` sits before `task make`, which comes ahead of the existing `getFileHash` definition. `nimble tasks` still parses.

## Known Stubs
None.

## Threat Flags
None beyond the register.
- T-30-08: digest cross-check, isolated extraction, provenance recorded.
- T-30-09: runtime sha256 check in bundledFontPathIn and build-time check in copyCaptionFont.
- T-30-10: explicit error naming the file and directories.

## Self-Check: PASSED
- Files exist: assets/fonts/LiberationSans-Bold.ttf, assets/fonts/LICENSE-LiberationFonts-OFL.txt, assets/fonts/PROVENANCE.txt, src/render/bundledfont.nim, tests/batch/t_bundledfont.nim
- Commits exist: e0bd9498, 3545aaf1, 5958d244
