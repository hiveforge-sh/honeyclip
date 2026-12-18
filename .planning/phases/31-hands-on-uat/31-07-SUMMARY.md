---
phase: 31-hands-on-uat
plan: 07
subsystem: testing
tags: [uat, wsl, linux, cuda, onnxruntime, social-posting]
requires:
  - phase: 31-06
    provides: UAT rows and evidence conventions
provides:
  - Linux build of honeyclip in WSL distro Ubuntu-24.04 (DEC-5)
  - 24-13 pass (POSIX token mode 600, test_social POSIX tests)
  - 26-3 Linux pass (steps 1-5 on RTX 3090 Ti), Windows CUDA stand-in kept separate
  - Findings F-07, F-08, F-09
key-files:
  created:
    - .planning/phases/31-hands-on-uat/evidence/wsl-build.log
    - .planning/phases/31-hands-on-uat/evidence/24-13-posix-mode.log
    - .planning/phases/31-hands-on-uat/evidence/26-3-linux.log
  modified:
    - .planning/phases/31-hands-on-uat/31-UAT.md
key-decisions:
  - "DEC-5 new distro Ubuntu-24.04 at %USERPROFILE%\\wsl\\Ubuntu-24.04 (not under AppData); runner distro Ubuntu untouched"
duration: about 1h 45m
completed: 2026-12-17
---

# Phase 31 Plan 07: Linux build and WSL-conditional UAT Summary

Built honeyclip natively on Linux (WSL2 Ubuntu-24.04, CUDA 12.8.2, cuDNN 9.29, RTX 3090 Ti) and ran 24-13 and 26-3 there; both pass, with two build blockers and one intermittent crash recorded as findings.

## Results

- **Distro:** `wsl --install -d Ubuntu-24.04 --location %USERPROFILE%\wsl\Ubuntu-24.04 --no-launch`; vhdx `%USERPROFILE%\wsl\Ubuntu-24.04\ext4.vhdx` (25 GB). `Ubuntu` remained default and Running throughout; nothing else touched.
- **Downloads (sizes recorded before install):** base apt deps 171 packages, 164.3 MB; CUDA 12.8 toolkit + cuDNN 9 88 packages, 4689.2 MB (Facts gave no apt estimate, so no 2x comparison possible); ORT 1.30.1 gpu_cuda12 and source tarballs via nimble; Nim 2.2.6 via choosenim.
- **Build:** makeff took about 14 min (not 1-2 h), fetchort, makeml, make OK after the workaround for F-08. `./honeyclip --version` 29.5.0 at HEAD 22ecbd79.
- **24-13 pass:** isolated mock login wrote `social-tokens.json` mode `600`; `test_tokens_file_mode_0600` (skipped on Windows) passed; `tests/test_social.py` 46 tests OK (4 Windows-only skips).
- **26-3 Linux pass:** `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)`, `BACKENDS: PASS` (CUDA 0.81x at 720p, 1.02x at 4K 20 s, so no speedup, as on Windows), `PEAKMEM: PASS` (about 1.2-1.3 GiB), engage with whisper exit 0, libfacedetection fallback on a copy without `libonnxruntime*.so`. Windows CUDA stand-in text kept in Notes.

## Findings

- **F-08 (blocker, open: gap closure):** `nimble make` fails to link on Ubuntu 24.04 / GCC 13.3: `libSvtAv1Enc.a` holds LTO objects with an empty archive index for svt_* symbols. Workaround `gcc-ranlib build/lib/libSvtAv1Enc.a` (no code changed).
- **F-07 (blocker, open: gap closure):** `reframe --gpu cuda` on a 4K clip crashed intermittently (`Undefined constant ... in ''`, FFmpeg exit 139): 1 in the first peakmem run, 1 in 20 stress runs, 0 in 20 CPU runs. 26-3 is recorded pass because the plan's steps passed in the logged run (peakmem 6 of 7 runs), with F-07 named in Notes.
- **F-09 (cosmetic, deferred):** `libpcre3` is not installed by default and is not in bootstrap.sh.

## Deviations from Plan

- [Rule 3] Installed `libpcre3` (248 KB, Ubuntu archive) because the binary could not start; it is not on the DEC-5 list. Also fetched nimble package dependencies and the `cuda-keyring` deb to add NVIDIA's apt repo; both are implied by the approved items.
- Step 5a passed the whisper model by full path (`~/.cache/whisper/ggml-base.en.bin`), since the bare name is resolved relative to the working directory; the model was copied from Windows, no download.
- Source came from `git clone /mnt/c/...` (per the orchestrator's instruction) instead of a bundle.
- The first 26-3 run lost steps 3-5 because honeyclip consumed the script's stdin; re-run from a script file with `< /dev/null`.

## Left in the distro for the user

CUDA 12.8.2 toolkit, cuDNN, build deps, `/home/uat/honeyclip` (4.4 GB), choosenim. Remove with `wsl --unregister Ubuntu-24.04`. STATE.md and ROADMAP.md not updated, as instructed.

## Commits

- 6f4ed913: Linux build evidence (wsl-build.log)
- c1b47479: 24-13 and 26-3 results, findings F-07..F-09

## Self-Check: PASSED
