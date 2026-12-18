# Phase 31 Decisions (DEC-1..DEC-6)

Gathered 2026-12-17 from metadata only (PyPI JSON, GitHub release API, Hugging Face `voices.json`, HTTP HEAD requests, `wsl -l -v`, `wsl --list --online`, honeyclip.nimble). Nothing was downloaded or installed. Sizes are MB (1 MB = 1,000,000 bytes).

## Facts

### Piper TTS (items 23-1, 23-2, 24-12)

- Latest `piper-tts` 1.9.2, requires Python >=3.9. Source: https://pypi.org/pypi/piper-tts/json
- Wheel `piper_tts-1.9.2-cp39-abi3-win_amd64.whl`: 34.8 MB
- Runtime dependencies (from `info.requires_dist`, extras skipped), latest compatible with the default Python 3.14 on this machine (Python 3.11 is also installed):
  - `onnxruntime` 1.32.0, `onnxruntime-1.32.0-cp314-cp314-win_amd64.whl`: 17.1 MB (https://pypi.org/pypi/onnxruntime/json)
  - `pathvalidate` 3.3.1, `pathvalidate-3.3.1-py3-none-any.whl`: 0.02 MB (https://pypi.org/pypi/pathvalidate/json)
  - onnxruntime pulls in (https://pypi.org/pypi/onnxruntime/json):
    - `numpy` 2.5.5, `numpy-2.5.5-cp314-cp314-win_amd64.whl`: 12.7 MB
    - `protobuf` 7.37.0, `protobuf-7.37.0-cp310-abi3-win_amd64.whl`: 0.47 MB
    - `flatbuffers` 26.12.11, `flatbuffers-26.12.11-py3-none-any.whl`: 0.03 MB
    - `packaging` 26.4, `packaging-26.4-py3-none-any.whl`: 0.14 MB
- Total piper-tts plus dependencies: about 65.3 MB.
- Piper voice `en_US-lessac-medium`, downloaded ONCE into the single shared voices dir `build/uat31/voices`. Source base `https://huggingface.co/rhasspy/piper-voices/resolve/main` (honeyclip `defaultVoicesBase`, src/voice/catalog.nim); catalog `voices.json` from the same base.
  - `en/en_US/lessac/medium/en_US-lessac-medium.onnx`: 63.2 MB (63,201,294 bytes), md5 2fc642b535197b6305c7c8f92dc8b24f
  - `en/en_US/lessac/medium/en_US-lessac-medium.onnx.json`: 0.005 MB (4,885 bytes), md5 c1f2b7bddefe113f3255ff9ef234cfd3
  - Voice total: about 63.2 MB.

### DeepFilterNet (items 22-3, 22-1 re-run)

- Python 3.11 is already installed (`py -0p` lists 3.11 and 3.14), so no Python installer download is needed.
- `deepfilternet` 0.5.6 (Python >=3.8,<4), `deepfilternet-0.5.6-py3-none-any.whl`: 0.11 MB (https://pypi.org/pypi/deepfilternet/json)
- Its dependencies, for the Python 3.11 venv:
  - `deepfilterlib` 0.5.6, `DeepFilterLib-0.5.6-cp311-none-win_amd64.whl`: 0.52 MB (https://pypi.org/pypi/deepfilterlib/0.5.6/json)
  - `torch` 2.2.2, `torch-2.2.2-cp311-cp311-win_amd64.whl`: 198.6 MB (https://pypi.org/pypi/torch/2.2.2/json)
  - `torchaudio` 2.2.2, `torchaudio-2.2.2-cp311-cp311-win_amd64.whl`: 2.4 MB (https://pypi.org/pypi/torchaudio/2.2.2/json)
  - `numpy` 1.26.4 (deepfilternet needs <2.0), `numpy-1.26.4-cp311-cp311-win_amd64.whl`: 15.8 MB
  - `soundfile` 0.13.1: 0.03 MB; `loguru` 0.7.3: 0.06 MB; `appdirs` 1.4.4: 0.01 MB; `requests` 2.34.0: 0.07 MB; `packaging` 23.2: 0.05 MB
  - torch's own dependencies: `sympy` 1.14.0 6.3 MB, `networkx` 3.7 2.1 MB, `mpmath` 1.4.1 0.57 MB, `filelock` 4.6.2 0.25 MB, `fsspec` 2026.9.0 0.22 MB, `jinja2` 3.1.6 0.13 MB, `typing-extensions` 4.16.0 0.05 MB, plus small helpers (markupsafe, urllib3, certifi, idna, charset-normalizer, cffi, about 1 MB together)
- Total: about 228 MB. DeepFilterNet also fetches its pretrained model on first run (size not in PyPI metadata; shown by the tool when it runs).

### ComfyUI (item 21-3)

- Latest release v0.49.0, https://api.github.com/repos/comfyanonymous/ComfyUI/releases/latest (repo comfyanonymous/ComfyUI). Windows assets:
  - `ComfyUI_windows_portable_nvidia.7z`: 2,061.7 MB (2.06 GB)
  - `ComfyUI_windows_portable_nvidia_cu126.7z`: 1,953.4 MB
  - `ComfyUI_windows_portable_amd.7z`: 1,679.0 MB
  - `ComfyUI_windows_portable_intel.7z`: 1,493.8 MB
  - `ComfyUI_windows_portable_nvidia_arm64.7z`: 1,895.9 MB
- SDXL base 1.0 checkpoint `sd_xl_base_1.0.safetensors`: 6,938,078,334 bytes (about 6.9 GB), measured 2026-12-17 by HTTP HEAD (x-linked-size) from https://huggingface.co/stabilityai/stable-diffusion-xl-base-1.0/resolve/main/sd_xl_base_1.0.safetensors. Not downloaded.
- `tests/fixtures/comfyui_workflow.json` is a MOCK workflow, so a real render also needs a model checkpoint the user chooses (size depends on the model, typically 2 to 7 GB), and the workflow would need to match it.
- Third option: a local mock ComfyUI server written by Claude in Python (no download). It proves the honeyclip side (audio kept, `_broll.json` sidecar, `-q` keeps faces) against honeyclip's real HTTP client, but not real image generation.

### WSL (items 24-13, 26-3 Linux part)

- `MSYS_NO_PATHCONV=1 wsl -l -v` shows: `Ubuntu` (Running, v2, default), `rancher-desktop` (Running), `docker-desktop-data`, `rancher-desktop-data`, `docker-desktop` (Stopped).
- The `Ubuntu` distro is the hardened, runner-only distro for the self-hosted GitHub Actions CI runners. It has no /mnt/c automount and Windows interop is off. It also runs production deploy jobs. It has no ffmpeg, CUDA toolkit, cuDNN or honeyclip checkout. A Linux build placed there would share the distro, dockerd and CPU with CI and deploy jobs. Not recommended.
- A separate new distro is a download. `wsl --list --online` offers: Ubuntu, Ubuntu-26.04, Ubuntu-24.04, Ubuntu-22.04, Debian, kali-linux, openSUSE-*, SUSE-*, AlmaLinux-*, RLCPlus-*. Proposed: `Ubuntu-24.04` via `wsl --install -d Ubuntu-24.04` (image size shown by wsl --install before download; typically about 0.4 to 0.6 GB).
- CUDA 12.8 and cuDNN 9 for WSL come from NVIDIA's apt repo `https://developer.download.nvidia.com/compute/cuda/repos/<ubuntu version>/x86_64/`: packages `cuda-toolkit-12-8` and `cudnn9-cuda-12`. Size shown by apt before install.
- `nimble makeff` downloads and builds FFmpeg and codec sources for 1-2 hours.
- The Windows CUDA stand-in for 26-3 runs regardless of DEC-5 and is labelled "Windows CUDA", never "Linux".

### Linux build downloads (only if DEC-5 is not `hand off`)

Source tarballs fetched by `nimble makeff` / `nimble makeml` (URLs from honeyclip.nimble). Where the server generates the archive on the fly there is no length header, so the size is "size shown by curl before download".

| File | Source URL | Size |
|------|------------|------|
| nv-codec-headers n13.0.19.0 | https://github.com/FFmpeg/nv-codec-headers/archive/refs/tags/n13.0.19.0.tar.gz | size shown by curl before download |
| lame 3.100 | http://deb.debian.org/debian/pool/main/l/lame/lame_3.100.orig.tar.gz | 1.5 MB |
| opus 1.6 | https://ftp.osuosl.org/pub/xiph/releases/opus/opus-1.6.tar.gz | 36.3 MB |
| libvpx 1.15.2 | https://github.com/webmproject/libvpx/archive/refs/tags/v1.15.2.tar.gz | size shown by curl before download |
| dav1d 1.5.2 | https://code.videolan.org/videolan/dav1d/-/archive/1.5.2/dav1d-1.5.2.tar.bz2 | size shown by curl before download |
| zlib 1.3.2 | https://github.com/madler/zlib/releases/download/v1.3.2/zlib-1.3.2.tar.xz | 1.3 MB |
| freetype 2.15.0 | https://download.savannah.gnu.org/releases/freetype/freetype-2.15.0.tar.xz | 2.7 MB |
| fribidi 1.0.18 | https://github.com/fribidi/fribidi/releases/download/v1.0.18/fribidi-1.0.18.tar.xz | 1.2 MB |
| harfbuzz 15.2.0 | https://github.com/harfbuzz/harfbuzz/releases/download/15.2.0/harfbuzz-15.2.0.tar.xz | 20.8 MB |
| libass 0.17.5 | https://github.com/libass/libass/releases/download/0.17.5/libass-0.17.5.tar.xz | 0.46 MB |
| SVT-AV1 3.1.0 | https://gitlab.com/AOMediaCodec/SVT-AV1/-/archive/v3.1.0/SVT-AV1-v3.1.0.tar.bz2 | size shown by curl before download |
| whisper.cpp 1.8.2 | https://github.com/ggml-org/whisper.cpp/archive/refs/tags/v1.8.2.tar.gz | size shown by curl before download |
| x264 (commit 32c3b801) | https://code.videolan.org/videolan/x264/-/archive/32c3b801191522961102d4bea292cdb61068d0dd/x264-32c3b801191522961102d4bea292cdb61068d0dd.tar.bz2 | size shown by curl before download |
| x265 4.1 | https://bitbucket.org/multicoreware/x265_git/downloads/x265_4.1.tar.gz | size shown by curl before download |
| ffmpeg 8.0.1 (ffmpeg-8.0.1.tar.xz) | https://ffmpeg.org/releases/ffmpeg-8.0.1.tar.xz | 11.4 MB |
| libfacedetection 3.0 | https://github.com/ShiqiYu/libfacedetection/archive/refs/tags/v3.0.tar.gz | size shown by curl before download |
| opencv 4.10.0 | https://github.com/opencv/opencv/archive/refs/tags/4.10.0.tar.gz | size shown by curl before download |
| ONNX Runtime 1.30.1 `onnxruntime-linux-x64-gpu_cuda12-1.30.1.tgz` (`nimble fetchort`) | https://github.com/microsoft/onnxruntime/releases/download/v1.30.1/onnxruntime-linux-x64-gpu_cuda12-1.30.1.tgz | 439.4 MB (sha256 pinned in honeyclip.nimble) |

Measured total: about 515 MB (75.7 MB of sized tarballs plus the 439.4 MB ORT asset); the unsized archives (github/gitlab/bitbucket/videolan generated) add an estimated 100 to 150 MB (opencv 4.10.0 alone is about 90 MB), so budget roughly 650 MB.

- choosenim: installer script https://nim-lang.org/choosenim/init.sh (4.8 KB), plus the Nim 2.2.x Linux toolchain it fetches (size shown by curl before download; about 15 MB). Only needed if the distro has no Nim 2.2.x (a new distro has none).
- apt build deps: from bootstrap.sh's apt branch: cmake, nasm, pkg-config, meson, ninja-build, curl, build-essential; plus `ffmpeg`, `cuda-toolkit-12-8`, `cudnn9-cuda-12`. Sources: Ubuntu's archive and NVIDIA's CUDA repo (URL above). Size: size shown by apt before install (read with `apt-get install -s` / `--print-uris` first and recorded in the build log before installing).
- Test media (`tests/ml/make_test_media.sh`):
  - https://raw.githubusercontent.com/scikit-image/scikit-image/v0.22.0/skimage/data/astronaut.png: 0.79 MB
  - https://upload.wikimedia.org/wikipedia/commons/0/0d/Neil_Armstrong_pose.jpg: 5.4 MB
  - Alternative with no download: copy the existing Windows `build/test-media/*.mp4` into the distro.
- New WSL distro image itself, if DEC-5 picks a new distro: `Ubuntu-24.04`, size shown by `wsl --install` before download.

### Task Scheduler (item 24-10)

- `schtasks /Query /FO LIST /TN "honeyclip post queue"`: does not exist (the system cannot find the file specified).
- Proposed 24-10 entry: current-user task `honeyclip-uat31-queue`, every 5 minutes, running `build\uat31\social\queue-run.cmd` against loopback mock servers only, deleted with `schtasks /Delete /TN honeyclip-uat31-queue /F` at the end of plan 06.

### Accounts and paid APIs (class-d items)

| Item | Needs |
|------|-------|
| 21-4 | Gemini key with Veo access (paid); a 4 s clip as the minimal input |
| 22-2 | ElevenLabs key (paid); one short clip as the minimal input |
| 23-3 | ElevenLabs key (paid); one-sentence TTS as the minimal input |
| 24-1..24-3 | YouTube: your own Google OAuth client id/secret and a test channel |
| 24-4..24-6 | TikTok: a TikTok developer app (unaudited apps can post to the owner's own account only, which is private) |
| 24-7, 24-8 | Instagram: a Business/Creator account linked to a Facebook Page. Instagram Reels cannot be posted privately through the API, so "not run" is a valid answer |
| 24-14 | Live multi-platform run using whichever of the above are approved |

- `GOOGLE_CLOUD_PROJECT` is set in this environment, but no OAuth client id was found.
- Proposed minimal inputs: one-sentence TTS for 23-3, one short clip for 22-2, a 4 s clip for 21-4, and a provider-side hard limit where the provider offers one.
- Claude never posts or spends. These items are handed to the user, and the hand-off sheet copies the DEC-1 and DEC-2 answers.

## Decisions

### DEC-1 Accounts per platform
Options: for each of YouTube, TikTok and Instagram give a label: "test channel / private", "unaudited app, self-only", "throwaway Business account", or "not run". Instagram cannot post privately through the API, so "not run" is valid for 24-8. Platforms answered "not run" stay handed-off or deferred with that reason.
Choice: (2026-12-17) all test/self-only. YouTube: "test channel / private". TikTok: "unaudited app, self-only". Instagram: "throwaway Business account". 24-14 uses all three.

### DEC-2 Spend cap (ElevenLabs, Veo)
Options: for ElevenLabs and Veo give a USD amount (for example "$5") and whether a provider-side hard limit is set, or "not run". "not run" leaves 21-4, 22-2, 23-3 deferred with that reason.
Choice: (2026-12-17) ElevenLabs: "not run". Veo: "not run". No spend. Items 21-4, 22-2 and 23-3 stay deferred with reason DEC-2. The free cost-gate part of 21-4 (fake key, piped n) still runs as planned, because it spends nothing.

### DEC-3 ComfyUI for 21-3
Options: install (ComfyUI portable plus a model the user names; large download, see Facts) / mock (local mock server, no download, not a real render) / defer (21-3 recorded `deferred: DEC-3`).
Choice: (2026-12-17) install. ComfyUI v0.49.0 Windows portable NVIDIA build `ComfyUI_windows_portable_nvidia.7z` (2,061.7 MB, GitHub release) is approved. Model: SDXL base 1.0, `sd_xl_base_1.0.safetensors` from huggingface.co/stabilityai/stable-diffusion-xl-base-1.0 (6,938,078,334 bytes, about 6.9 GB). The model download is NOT yet approved: plan 31-03's blocking checkpoint must confirm that exact file, source and size with the user before it is fetched. Item 21-3 also needs an SDXL txt2img workflow JSON that matches the model.

### DEC-4 Piper and DeepFilterNet installs
Options: approve or decline each named item: (a) piper-tts 1.9.2 plus listed dependency wheels (about 65 MB); (b) voice en_US-lessac-medium .onnx and .onnx.json (63.2 MB) from huggingface.co/rhasspy/piper-voices into build/uat31/voices; (c) deepfilternet 0.5.6 + torch 2.2.2 + soundfile in a Python 3.11 venv (about 228 MB; Python 3.11 already installed). Anything not approved is not downloaded and its checks are recorded as not run.
Choice: (2026-12-17)
- `piper-tts 1.9.2 + dependencies (onnxruntime, pathvalidate, numpy, protobuf, flatbuffers, packaging; about 65.3 MB)`: approved
- `voice en_US-lessac-medium (.onnx + .onnx.json, 63.2 MB) into build/uat31/voices`: approved
- `deepfilternet 0.5.6 + torch 2.2.2 + soundfile and the rest of the listed set (about 228 MB) in a Python 3.11 venv`: approved. The DeepFilterNet pretrained model downloads on first run; its size is unknown.

### DEC-5 Linux build in WSL (24-13, 26-3)
Options: hand off (no WSL changes; 24-13 and the Linux part of 26-3 stay handed-off with exact commands) / new distro `<name>` (separate WSL distro, approves every Linux build download in Facts; keeps the runner-only `Ubuntu` untouched) / runner distro (build in `Ubuntu`, the hardened CI and production-deploy distro; not recommended). For anything but hand off, also choose test media: `download images` or `copy Windows media`.
Choice: (2026-12-17) `new distro Ubuntu-24.04` (`wsl --install -d Ubuntu-24.04`). Linux build downloads as listed in Facts: approved. Test media: `copy Windows media` (no image downloads). Excluded: none. The runner distro `Ubuntu` must not be touched.

### DEC-6 Real Task Scheduler entry for 24-10
Options: yes (create `honeyclip-uat31-queue` for about 15 minutes, deleted at the end of plan 06) / no (24-10 runs the wrapper by hand and is recorded `deferred: no real Task Scheduler entry (DEC-6)`).
Choice: (2026-12-17) yes. Plan 06 may create the current-user task `honeyclip-uat31-queue` (every 5 minutes, loopback mocks only) and must delete it with `schtasks /Delete /TN honeyclip-uat31-queue /F` at the end of plan 06.

### DEC-7 Does a mitigated F-07 close the blocker?

Answer (user, 2026-12-18): Yes. If 31-15 passes with retries, or F-07 is never reproduced, F-07 counts as closed under the qualified wording `fixed in 31-14 (with bounded retry)` or `mitigated in 31-14 (not reproduced)`, and check_uat.py accepts exactly those two forms. Any failed run in the 31-15 stress still leaves F-07 `open: gap closure`.

### DEC-8 F-07 fix route for 31-14

Answer (user, 2026-12-18): Branch B route B2 (remove sendcmd: one piecewise crop expression given at launch). 31-13 classified F-07 as C (no replay crash), but the two 31-07 core dumps show FFmpeg 6.1.1 zeroing its own heap copy of a valid crop.cmd; the user accepts the dumps in place of the replay crash the B rule asks for. B1 (-filter_threads 1) is not required first because 0/30 replays crashed either way. No retry (B5). The validator and `-nostdin` are still added. If B2 fails its framemd5 equivalence check or stress, stop and return to the user.

## Installed

Legitimacy confirmed by user 2026-12-17: A, B, C, D, E, F (as listed)

Status: installed 2026-12-17 (plan 31-03 Task 2). Everything below the research heading was read-only research done before the checkpoint.

### Installed tools (2026-12-17)

- A. piper-tts 1.9.2 (+ onnxruntime 1.32.0, numpy 2.5.5, pathvalidate 3.3.1, protobuf 7.37.0, flatbuffers 26.12.11, packaging 26.4), Python 3.14 venv at `%USERPROFILE%\honeyclip-uat31\piper-venv`. Invoke: `HONEYCLIP_PIPER=%USERPROFILE%\honeyclip-uat31\piper-venv\Scripts\piper.exe`. Smoke: `piper.exe --help` exit 0. Disk 176 MB. Status: installed.
- B. Voice en_US-lessac-medium at `build/uat31/voices/en_US-lessac-medium.onnx` (63,201,294 bytes, md5 2fc642b535197b6305c7c8f92dc8b24f, matches) and `.onnx.json` (4,885 bytes, md5 c1f2b7bddefe113f3255ff9ef234cfd3, matches). Folder is git-ignored. Smoke: `echo hello | piper.exe -m <onnx> -f out.wav` exit 0, 51,756-byte wav. Disk 61 MB. Status: installed.
- C. deepfilternet 0.5.6 + deepfilterlib 0.5.6 + torch 2.2.2 + torchaudio 2.2.2 (PyPI wheels) + soundfile 0.12.1 + numpy 1.26.4 + packaging 23.2, Python 3.11 venv at `%USERPROFILE%\honeyclip-uat31\dfn-venv`. honeyclip finds it through `deepFilter` on PATH (put `%USERPROFILE%\honeyclip-uat31\dfn-venv\Scripts` first), else `python -m df.enhance`. Smoke: `deepFilter.exe --help` exit 0. The pretrained model is not yet downloaded (first run). Disk 1.4 GB. Status: installed.
- D. ComfyUI v0.49.0 portable NVIDIA at `%USERPROFILE%\honeyclip-uat31\ComfyUI\ComfyUI_windows_portable` (run from there with `python_embeded\python.exe -s ComfyUI\main.py --listen 127.0.0.1 --port 8188`). Archive size 2,061,674,932 bytes and sha256 e9b0c0ca2cb171082f814489e106e377aaa20034aa3a9acb3ffd32667e95405d verified. Extracted with Windows bsdtar (no 7-Zip present). Smoke: embedded python `import torch` gives 2.14.1+cu130, cuda available True, exit 0. Not started. Disk about 11 GB with the checkpoint (archive in `downloads\comfy`, 2.0 GB, can be deleted). Status: installed.
- E. `sd_xl_base_1.0.safetensors` (6,938,078,334 bytes, revision 462165984030d82259a11f4367a4eed129e94a7b), sha256 31e35c80fc4829d14f90153f4c74cd59c90b779f6afe05a74cd6120b893f7e5b computed locally and equal to the Hugging Face X-Linked-ETag. At `ComfyUI\ComfyUI_windows_portable\ComfyUI\models\checkpoints\`. Status: installed.
- F. SDXL txt2img API workflow `build/uat31/comfyui_sdxl_txt2img.json` (git-ignored; written locally, no download; placeholders {{PROMPT}} and {{SEED}} like the test fixture; SaveImage output, so it produces a still image, not a video clip; 21-3 must check honeyclip accepts that output). Status: written, not yet run against ComfyUI.

### Registry research (pre-checkpoint)

- piper-tts 1.9.2: PyPI author "The Home Assistant Authors" (hello@home-assistant.io), GPL-3.0-or-later, repo https://github.com/OHF-voice/piper1-gpl (organisation OHF-Voice, 6,660 stars, created 2025-03-28, not archived). Wheel `piper_tts-1.9.2-cp39-abi3-win_amd64.whl` 34,802,488 bytes, sha256 0c89e953a9a8dd43fbac1137774607a6d8dc41364575c8ac743e17f5b1ff526c. About 4.0 million downloads in the last month (pypistats). CAUTION: 1.9.2 was uploaded 2026-12-15, two days ago (1.9.1 on 12-11, 1.9.0 on 12-03). Option: pin 1.9.0 or 1.8.0 instead.
- deepfilternet 0.5.6: author Hendrik Schroeter, MIT, repo https://github.com/Rikorose/DeepFilterNet (5,238 stars, created 2021-10-10, last push 2026-11-06). Wheel 113,208 bytes, sha256 99f5688d954fcfa8f853bf8bb8c3b2a59e4f9dc5d95643c9e6a32053234ba7c6, uploaded 2023-08-31. About 169,000 downloads in the last month. `deepfilterlib` 0.5.6 (same author, cp311 win_amd64 wheel 518,210 bytes, sha256 e53fa759448dbee8ad7ad10d3313bbd8ca80e6989542f6971b95693de500cebf).
- torch 2.2.2: author PyTorch Team, BSD-3. Wheel `torch-2.2.2-cp311-cp311-win_amd64.whl` 198,584,125 bytes, sha256 f9ef0a648310435511e76905f9b89612e45ef2c8b023bee294f5e6f7e73a3e7c, uploaded 2024-03-27. torchaudio 2.2.2 cp311 win_amd64 2,370,442 bytes, sha256 45ff277ced4a3f8cdc0474df16ebfb177633337040e5ac82d1fd46e4e6b57f85. (Download counts for torch were not retrievable: pypistats rate limit.)
- onnxruntime 1.32.0: Microsoft Corporation, MIT, cp314 win_amd64 wheel 17,123,630 bytes, sha256 2b08ee990d00ab2ee129c5e039f7339963335a4d76f5bd22bfb4f896ae1cec0a, uploaded 2026-11-13.
- Corrections to the Facts above, found in the metadata: (1) deepfilternet does NOT declare torch or torchaudio as dependencies, so they must be installed explicitly (as planned), pinned to 2.2.2. (2) deepfilternet's optional `soundfile` extra requires `soundfile<0.13`; Facts listed 0.13.1 and latest is 0.14.0 (requires Python >=3.10), so the plan would pin `soundfile==0.12.1` in the 3.11 venv, or skip the extra. (3) deepfilternet needs `packaging<24` (23.2 as listed) and `numpy<2`.
- ComfyUI v0.49.0 (published 2026-12-15 by github-actions[bot], not draft, not prerelease). The repo comfyanonymous/ComfyUI now redirects to https://github.com/Comfy-Org/ComfyUI (organisation Comfy-Org, 151,782 stars, created 2023-01-17, GPL-3.0). Asset `ComfyUI_windows_portable_nvidia.7z` 2,061,674,932 bytes, sha256 e9b0c0ca2cb171082f814489e106e377aaa20034aa3a9acb3ffd32667e95405d (GitHub digest), 79,213 downloads. The release is two days old; `ComfyUI_windows_portable_nvidia_cu126.7z` (1,953,377,203 bytes, sha256 5ee30187506bd2414dc83d8cc5d48002aa91b93d04f2bba8a2a40df2339ffc9c, 15,557 downloads) is the alternative for older NVIDIA drivers.
- SDXL base 1.0: https://huggingface.co/stabilityai/stable-diffusion-xl-base-1.0 (publisher stabilityai, not gated, license openrail++, 4.77 million downloads, 8,474 likes, repo revision 462165984030d82259a11f4367a4eed129e94a7b, last modified 2023-10-30). File `sd_xl_base_1.0.safetensors` 6,938,078,334 bytes (HEAD, 2026-12-17). Safetensors format cannot run code, unlike pickle checkpoints. The sha256 is published on the Hugging Face file page and would be checked after download.
- SDXL txt2img workflow: no download is required. The official example is https://comfyanonymous.github.io/ComfyUI_examples/sdxl/ (images with embedded workflow). Proposed: Claude writes a small API-format workflow JSON (CheckpointLoaderSimple, two CLIPTextEncode, EmptyLatentImage 1024x1024, KSampler, VAEDecode, SaveImage) locally, no network, reviewed against honeyclip's `tests/fixtures/comfyui_workflow.json` shape.
- Piper voice files (DEC-4 b) come from https://huggingface.co/rhasspy/piper-voices (63,201,294 + 4,885 bytes, md5 in Facts), into `build/uat31/voices`. DeepFilterNet pretrained model downloads on first run (size shown by the tool).
