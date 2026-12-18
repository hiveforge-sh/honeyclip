---
phase: 31-hands-on-uat
plan: 03
subsystem: uat-tooling
tags: [piper, deepfilternet, comfyui, sdxl]
requires: [31-02]
provides:
  - "Installed Piper, voice, DeepFilterNet, ComfyUI and SDXL checkpoint with recorded paths (31-DECISIONS.md ## Installed)"
affects: [31-04, 31-05, 31-08]
key-files:
  modified:
    - .planning/phases/31-hands-on-uat/31-DECISIONS.md
decisions:
  - "User approved items A-F as listed on 2026-12-17; nothing else was downloaded"
metrics:
  completed: 2026-12-17
---

# Phase 31 Plan 03: Approved tool installs Summary

Piper 1.9.2 with the lessac voice, DeepFilterNet 0.5.6 (torch 2.2.2, Python 3.11), ComfyUI v0.49.0 portable and the SDXL base checkpoint are installed under `%USERPROFILE%\honeyclip-uat31\`, with every size and hash verified and the paths recorded for later plans.

## Tasks

| Task | Result | Commit |
|------|--------|--------|
| 1. Legitimacy checkpoint | User approved A-F as listed; recorded in DECISIONS | 98f73dad (research), then task 2 commit |
| 2. Install and record | All six items installed or written | see git log `docs(31-03): record approved installs and paths` |

## Results

- piper venv: `piper.exe --help` exit 0; voice synth smoke exit 0 (voice md5 values match).
- dfn-venv: `deepFilter.exe --help` exit 0. Pretrained model still downloads at first run.
- ComfyUI: 7z size and sha256 match; embedded python sees torch 2.14.1+cu130 with CUDA available. Not started.
- SDXL: size 6,938,078,334 bytes, sha256 31e35c80... equals the Hugging Face ETag.
- Workflow JSON written to git-ignored `build/uat31/comfyui_sdxl_txt2img.json` (SaveImage output).

## Deviations from Plan

- No 7-Zip on the machine; the 7z was extracted with Windows bsdtar (libarchive), which worked. Extracted tree is nested one level (`ComfyUI\ComfyUI_windows_portable`).
- The installed torch is the default PyPI 2.2.2 wheel (CPU on Windows), not the pytorch.org CPU index; same version.
- Pins added beyond the list, as the research required: numpy<2, packaging<24 (in the dfn venv).

## Notes for later plans

- The SDXL workflow outputs a still image; plan 04 (21-3) must confirm honeyclip's ComfyUI client handles SaveImage output.
- `downloads\comfy` (2.0 GB) can be deleted; the C: drive had about 51 GB free before the installs (about 20 GB used now).
- Disk: piper-venv 176 MB, dfn-venv 1.4 GB, ComfyUI 11 GB incl. checkpoint, voices 61 MB.

## Known Stubs

None.

## Self-Check: PASSED

check_uat.py --scan passed; DECISIONS contains the confirmation line; `git status` showed only DECISIONS modified before commit, with downloads, venvs and models outside the repo or ignored.
