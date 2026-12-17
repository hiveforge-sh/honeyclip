
<img src="gh-social-header.jpg" alt="honeyclip - the best moments, extracted">


<p align="center">
  <a href="https://github.com/hiveforge-sh/honeyclip/actions"><img src="https://img.shields.io/github/actions/workflow/status/hiveforge-sh/honeyclip/build.yml?style=flat" alt="Build Status"></a>
  <a href="https://nim-lang.org"><img src="https://img.shields.io/badge/nim-%23FFE953.svg?style=flat&logo=nim&logoColor=black" alt="Nim"></a>
</p>

**honeyclip** is a command-line video editing tool that automatically removes silent sections and analyzes engagement. It features ML-powered engagement analysis, speaker tracking, and smart clip extraction.

## Features

- **Automatic silence removal** — Cut dead air with a single command
- **ML-powered engagement scoring** — Find the most engaging moments with the `engage` command
- **Smart clip extraction** — Automatically detect and export the best clips with `clips`
- **Speaker tracking & reframing** — Auto-center speakers for vertical video with `reframe`
- **Transcript extraction** — Word-level timestamps with speaker diarization via `transcript`
- **Caption rendering** — Burn styled captions into video with `caption`
- **Audio enhancement** � Denoise, de-hum, de-ess and loudness-normalize with `enhance`
- **Multi-format export** — Premiere, DaVinci Resolve, Final Cut Pro, and more

## Quick Start

```bash
# Remove silence from a video
honeyclip path/to/your/video.mp4

# Add padding around cuts for smoother edits
honeyclip example.mp4 --margin 0.2sec

# Export to Adobe Premiere
honeyclip example.mp4 --export premiere
```

## Installation

### Build from source

**Requirements:**
- Nim 2.2.2+
- cmake, nasm, pkg-config
- For Windows: Git Bash (provides required Unix tools)
- For Windows cross-compile: mingw-w64
- For ML features: cmake, python3

#### macOS / Linux

```bash
# Run bootstrap script to install system dependencies
./bootstrap.sh

# Build FFmpeg and codecs (first time only)
nimble makeff

# Build ML libraries: ONNX Runtime (pinned 1.30.1) and the libfacedetection fallback
nimble fetchort
nimble makeml

# Build honeyclip
nimble make

# Download Whisper model for speech analysis
mkdir -p ~/.cache/whisper
curl -L -o ~/.cache/whisper/ggml-base.en.bin \
  https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en.bin
```

#### Windows

**Important:** Windows has two bootstrap scripts:
- `bootstrap.ps1` - PowerShell script (run in PowerShell, NOT Git Bash)
- `bootstrap-windows-gitbash.sh` - Git Bash wrapper (launches PowerShell for you)

**Option 1: From PowerShell (recommended for full automation)**
```powershell
# Open PowerShell as Administrator
.\bootstrap.ps1

# Or launch as admin programmatically:
Start-Process powershell -Verb RunAs -ArgumentList "-File $PWD\bootstrap.ps1"
```

**Option 2: From Git Bash**
```bash
# Wrapper script that launches PowerShell
./bootstrap-windows-gitbash.sh

# Or manually invoke PowerShell
powershell.exe -ExecutionPolicy Bypass -File ./bootstrap.ps1
```

**After bootstrap completes:**
```bash
# Switch to Git Bash for FFmpeg build (requires Unix tools)
nimble makeff

# Download ONNX Runtime (face detection) and build the libfacedetection fallback
nimble fetchort
nimble makeml

# Build honeyclip (can use PowerShell or Git Bash)
nimble make
```

For better transcription accuracy, use a larger model: `ggml-small.en.bin` (~466MB) or `ggml-medium.en.bin` (~1.5GB).

**Note:** Face detection and GPU options are described in [Face detection and GPU](#face-detection-and-gpu).

## Which commands need an external ffmpeg

honeyclip reads and writes media through its own in-tree FFmpeg libraries, but
some steps run an `ffmpeg` command-line program.

| Command | Needs an external ffmpeg? |
|---------|---------------------------|
| `batch` brand steps (burned captions, watermark, intro/outro) | No. They run the bundled `ffmpeg-hc` beside honeyclip |
| `caption burn` | No. It runs the bundled `ffmpeg-hc` |
| `enhance` | Yes |
| `voiceover` | Yes |
| `broll` | Yes, `ffmpeg` and `ffprobe` (fitting, render) |
| `reframe` | Yes (render step) |
| `clips` | Yes for export; without it, scene detection silently finds no scenes |
| `analyze`, `chapters` | Yes for scene detection (silently finds no scenes without it); `chapters` also needs it to embed chapters |
| `export` | Yes (multi-aspect clips, previews, score visualisation) |
| `meta` | Yes |
| `preview` | Yes (720p proxy render) |

**External `ffmpeg` lookup order** (every command in the "Yes" rows):
`HONEYCLIP_FFMPEG`, then an `ffmpeg` in the folder that holds the honeyclip
binary, then its `build/` and `build/bin/` subfolders, then the absolute entries
of your `PATH`. `ffprobe` is taken from beside that `ffmpeg` when one is there,
then the same order. Install a full `ffmpeg` (your package manager, or
gyan.dev builds on Windows) for these commands.

**Brand steps and `caption burn`** use `ffmpeg-hc` only:
`HONEYCLIP_BRAND_FFMPEG` when set, then `ffmpeg-hc` (`ffmpeg-hc.exe`) beside the
honeyclip binary, then under its `build/bin/`. They never fall back to `PATH`
or `HONEYCLIP_FFMPEG`. `HONEYCLIP_BRAND_FFMPEG` overrides the brand binary; it
must have every filter, encoder and decoder the brand steps use. `batch` runs
whichever brand binary it found once before editing any file, so a binary
that cannot start, or lacks a component, is reported up front. `ffmpeg-hc` is a curated FFmpeg 8.0.1 build with only the codecs and
filters honeyclip needs; it is not a general-purpose `ffmpeg`.

**Release files to place beside the honeyclip binary:**
- `ffmpeg-hc-<os>-<arch>` (for example `ffmpeg-hc-linux-x86_64`), saved as
  `ffmpeg-hc`; run `chmod +x ffmpeg-hc` on Linux and macOS. On Windows,
  `ffmpeg-hc-windows-amd64.exe` saved as `ffmpeg-hc.exe`, plus the MinGW
  runtime DLLs from the release (`libgcc_s_seh-1.dll`, `libstdc++-6.dll`,
  `libwinpthread-1.dll` and, when present, `libgomp-1.dll` and `libdl.dll`)
  under their own names.
  Known limit: `ffmpeg-hc` is built from the same FFmpeg configure as
  honeyclip, so it includes the whisper filter. The Linux release builds use
  CUDA, so the Linux `ffmpeg-hc` needs the CUDA 12 runtime libraries
  (`libcudart`, `libcublas`, `libcublasLt`) and `libgomp` to start, although
  brand steps never use whisper or the GPU. On a Linux machine without them it
  exits with "error while loading shared libraries". `batch` runs `ffmpeg-hc`
  before it edits any file and reports this as one problem; `caption burn`
  fails with the same loader message. Install the CUDA 12 runtime, or build
  from source without `ENABLE_CUDA`, or point `HONEYCLIP_BRAND_FFMPEG` at an
  FFmpeg 8 build with the brand filters.
- `LiberationSans-Bold.ttf` and its license `LICENSE-LiberationFonts-OFL.txt`:
  the default caption font (Liberation Sans Bold, same character widths as
  Arial). Brand captions and `caption burn` use it whenever no font is given
  (`--font` or `fontPath`). A missing or altered font file is an error, never a
  silent blank burn. The font covers Latin, Greek, Cyrillic and Hebrew only.
  For captions in other scripts (Chinese, Japanese, Korean, Arabic, Thai,
  Hindi, emoji and so on) pass a font that covers them with `--font` or
  `fontPath`. Without one, on Linux `caption burn` and brand captions stop with
  an error naming the characters, because `ffmpeg-hc` has no system font
  fallback there; on Windows and macOS they print a warning and the system
  font draws those characters.
- `THIRD_PARTY_NOTICES.md`: licenses of the bundled components. The in-tree
  FFmpeg links the GPL x264/x265 encoders and is configured with
  `--enable-gpl`; the notices file says where the corresponding source is.

A source build does this for you: `nimble make` copies `ffmpeg-hc` (on Windows
with its runtime DLLs) and the font beside the binary.

## Face detection and GPU

`engage`, `reframe`, `analyze`, `chapters`, `clips` and `broll` detect faces with the YuNet model running on ONNX Runtime (pinned to 1.30.1). This works on Windows, Linux and macOS. The same model runs on every backend, so a CPU run and a GPU run find the same faces.

### Backends

Choose one with `--gpu auto|cuda|coreml|cpu` (default `auto`):

| Value | What it does |
|-------|--------------|
| `auto` | Uses the best accelerator for the platform (CUDA on Windows/Linux, CoreML on Apple Silicon). Falls back to CPU if it cannot be used, and says why. |
| `cuda` | NVIDIA GPU (Windows, Linux). If CUDA is not usable this is an error and honeyclip exits non-zero. |
| `coreml` | Apple Silicon only. Same error behavior as `cuda`. |
| `cpu` | Always runs on the CPU. |

Every run logs the decision, for example `[gpu] backend: cpu (CUDA unavailable: ...)` or `[gpu] backend: cuda (<device name>)`.

### Fallbacks

With `--gpu auto` honeyclip tries, in order:

1. the accelerator (CUDA or CoreML);
2. the same YuNet model on the CPU (identical results);
3. libfacedetection, if ONNX Runtime or the model cannot be loaded. The log then says `ONNX face detector unavailable (<reason>); using libfacedetection (CPU)`;
4. no face detection, only if libfacedetection was not built into this binary (`... and libfacedetection is not in this build; face detection is disabled`).

An explicit `--gpu cuda` or `--gpu coreml` never falls back. It stops with `--gpu cuda requested but CUDA is unavailable: <reason>`. This holds for standalone commands; `batch` retries such a file once on CPU (see [Batch templates](#batch-templates)). The `[gpu-failure]` and `[gpu-fallback]` markers on stderr are what batch reads. Measured on an RTX 3090 Ti, one CUDA session takes about 280-360 MiB of VRAM; trying ONNX Runtime arena and workspace options gave no measurable change, so none are shipped.

### Building with ML support

```bash
nimble fetchort   # download the pinned ONNX Runtime 1.30.1 into build/
nimble makeml     # build libfacedetection (the fallback detector; MinGW on Windows)
nimble make       # build honeyclip; copies the ONNX Runtime DLLs/libs beside the binary
```

On Windows `nimble fetchort` downloads the GPU build of ONNX Runtime (about 380 MB). Set `HONEYCLIP_ORT_CPU=1` first to get the smaller CPU-only build. `nimble make` copies `onnxruntime.dll`, `onnxruntime_providers_shared.dll` and `onnxruntime_providers_cuda.dll` next to `honeyclip.exe`.

### CUDA setup (Windows and Linux)

CUDA is not bundled. For `--gpu cuda` (or `auto` to pick it) you need:

- an NVIDIA driver;
- the CUDA 12.8 or newer runtime (`cudart64_12`, `cublas64_12`, `cublasLt64_12`, `cufft64_11`);
- cuDNN 9 built for CUDA 12 (cuDNN 8 does not work);
- on Windows, the Visual C++ 2015-2022 redistributable.

Put the CUDA and cuDNN `bin` folders on `PATH`, set `CUDA_PATH`, or point `HONEYCLIP_CUDA_DIR` at a folder that holds the DLLs. They must come before any older CUDA runtime on `PATH`: an older CUDA 12.0 `cudart` earlier on `PATH` fails with `Error 127: procedure could not be found`. Install CUDA and cuDNN from NVIDIA's official installers or redistributables only.

#### Windows: step-by-step

1. **CUDA Toolkit 12.8 or a newer 12.x.** Download it from NVIDIA's archive: <https://developer.nvidia.com/cuda-toolkit-archive> (12.8 directly: <https://developer.nvidia.com/cuda-12-8-0-download-archive>). Choose Windows, x86_64, 11, exe (local). Use a **12.x** release, not 13.x, because ONNX Runtime 1.30.1 is built for CUDA 12. The Express install sets `CUDA_PATH` and adds its `bin` folder to `PATH`.
2. **cuDNN 9 for CUDA 12.** Download it from <https://developer.nvidia.com/cudnn-downloads> and choose Windows, x86_64, CUDA 12 (a free NVIDIA developer sign-in may be needed). If you take the zip, copy the DLLs from its `bin` folder (`cudnn64_9.dll` and the `cudnn_*64_9.dll` files) into `C:\Program Files\NVIDIA GPU Computing Toolkit\CUDA\v12.x\bin`.
3. **Visual C++ 2015-2022 x64 redistributable**, if it is not already installed: <https://aka.ms/vs/17/release/vc_redist.x64.exe>.
4. **Make sure the new CUDA wins.** Other apps can ship their own older CUDA runtime and put it on `PATH`; for example, Pieces OS puts CUDA 12.4 DLLs in `C:\Program Files\Pieces OS`. At startup honeyclip puts `HONEYCLIP_CUDA_DIR` and `%CUDA_PATH%\bin` ahead of `PATH` for its own process, so after the official installer this is usually handled. If you still get `Error 127`, set `HONEYCLIP_CUDA_DIR` to the CUDA `v12.x\bin` folder, or move that folder above the other one in System Properties > Environment Variables > `PATH`.
5. **Open a new terminal and confirm.** `where.exe cudnn64_9.dll` should print a path, and `where.exe cudart64_12.dll` should list the CUDA 12.8+ folder first. Then run `honeyclip reframe clip.mp4 --gpu cuda` and look for `[gpu] backend: cuda (...)`.

To confirm it works: `honeyclip reframe clip.mp4 --gpu cuda`. You should see `[gpu] backend: cuda (...)`; if not, see [TROUBLESHOOTING.md](TROUBLESHOOTING.md).

### macOS

- **Apple Silicon:** `auto` and `coreml` use CoreML. This is best effort (the model has dynamic shapes, so CoreML may run parts on the CPU). It is on the manual test list (`.planning/phases/26-gpu-and-memory-wiring/26-HUMAN-UAT.md`).
- **Intel Macs:** ONNX Runtime has no official build, so it is unsupported. `nimble fetchort` says so, and honeyclip uses libfacedetection with a notice.

### Models

- **YuNet** (`face_detection_yunet_2026may.onnx`, 230 KB, MIT, from opencv_zoo) downloads automatically on first use and is checked against a pinned SHA-256.
- **ArcFace** (`arcfaceresnet100-8`, 261 MB, Apache-2.0, from onnx/models) powers `reframe --arcface auto|PATH`. It keeps each speaker on the same track across cuts and occlusions by re-identifying faces by appearance, and the crop follows that speaker by track id whatever `--strategy` is set to. The model is downloaded only with `--arcface auto` (opt-in: a size notice comes first, and the file is SHA-256 verified) and never without the flag; `PATH` uses a local file. Embedding runs only for new, unmatched, ambiguous and scene-cut faces. If the GPU fails, embedding continues on the CPU and a `[gpu-fallback]` line is written to stderr. If the model is missing, fails its checksum or cannot load, reframe prints one notice, tracks with IoU only and still exits 0. Every `--arcface` run ends with `Tracks: N found, M re-identifications (ArcFace on cpu)` (or `IoU only`; a cached run says `from cache`). Without `--arcface`, reframe follows the largest face as before and does not touch the model. Measured on 2026-12-15 (RTX 3090 Ti, this CPU), median of 3 runs after a warm-up, the face stage with `--arcface` took 13.1% longer than IoU-only on a 10 s single-face clip and 28.2% longer on a 28 s two-speaker clip on the CPU, and -6.9% and 1.2% on CUDA (within run-to-run noise). On CUDA the ArcFace session added about 534 MiB of GPU memory (817 MiB against 283 MiB for face detection alone, whole-GPU noise band 27 MiB). Opening the model, verifying it and one warm-up inference take a one-time 0.6 s on the CPU and 0.9 s on CUDA, and are not part of those percentages.
- Models are cached in `%LOCALAPPDATA%\honeyclip\models` on Windows and `$XDG_DATA_HOME/honeyclip/models` (default `~/.local/share/honeyclip/models`) elsewhere.
- Offline: download the file once and set `HONEYCLIP_FACE_MODEL` to it.

### Environment variables

These are trusted configuration: they decide which native libraries and model files honeyclip loads, so only point them at files you got from an official source.

| Variable | Purpose |
|----------|---------|
| `HONEYCLIP_MODELS_DIR` | Model cache folder |
| `HONEYCLIP_MODELS_URL` | Alternative download base (https, or http to localhost only) |
| `HONEYCLIP_FACE_MODEL` | Use this YuNet file instead of the cache (no download) |
| `HONEYCLIP_ARCFACE_MODEL` | Use this ArcFace file instead of the cache (for `reframe --arcface auto`) |
| `HONEYCLIP_ORT_DIR` | Folder to load `onnxruntime` from (loaded by absolute path) |
| `HONEYCLIP_CUDA_DIR` | Folder with the CUDA and cuDNN DLLs/libraries |
| `HONEYCLIP_ORT_CPU=1` | Build time: `nimble fetchort` gets the CPU-only ONNX Runtime |

### Memory

Frames are decoded on a separate thread into a queue that holds at most `maxQueueFrames` frames (default 30, clamped to 1-256), so memory does not grow with video length. Each face-detection run logs the bound and a peak figure:

```
Face detection: queue bound 30 frames of 3840x2160 BGR (~... MiB held at most)
Face detection: peak memory ... MiB (queue bound 30 frames, ... MiB pool, max 1 in flight)
```

Measured at 4K, peak memory is about 580 MiB for both a 20 s and a 60 s clip. See [PERFORMANCE.md](PERFORMANCE.md#memory-bound-4k).

### Known limits

- Linux CUDA, Linux libfacedetection, and `engage` with a whisper model inside Docker are untested; the Linux Docker proof ran on the CPU.
- On Linux with a distribution FFmpeg (for example Ubuntu's apt FFmpeg 8.0.1), the `engage` audio stage can fail with `Could not allocate read buffer`. honeyclip's own FFmpeg build is not affected.

## Editing Methods

```bash
# Audio-based cuts (default)
honeyclip example.mp4

# Motion-based cuts
honeyclip example.mp4 --edit motion:threshold=0.02

# Combine methods
honeyclip example.mp4 --edit "(or audio:0.03 motion:0.06)"

# Use dB threshold
honeyclip example.mp4 --edit audio:-19dB
```

## Export Formats

```bash
honeyclip example.mp4 --export premiere      # Adobe Premiere Pro
honeyclip example.mp4 --export resolve       # DaVinci Resolve
honeyclip example.mp4 --export final-cut-pro # Final Cut Pro
honeyclip example.mp4 --export shotcut       # ShotCut
honeyclip example.mp4 --export kdenlive      # Kdenlive
honeyclip example.mp4 --export clip-sequence # Individual clips
```

## Manual Editing

```bash
# Cut out the first 30 seconds
honeyclip example.mp4 --cut-out 0,30sec

# Keep only a specific section
honeyclip example.mp4 --edit none --add-in 30sec,60sec
```

## B-Roll

`honeyclip broll` auto-detects narrative-meaningful pause points in your video,
generates short B-roll clips for each (locally via ComfyUI or remotely via Gemini Veo),
and either emits a marker JSON for review or muxes a final video.

### Quick start (local — ComfyUI)

```bash
# Start a ComfyUI server (defaults to http://127.0.0.1:8188).
# Export your workflow as API-format JSON. Mark the prompt, seed, and frame-count
# inputs with placeholders {{PROMPT}}, {{SEED}}, {{LENGTH}}.

honeyclip broll input.mp4 --workflow my-workflow.json
# Writes input_broll.json with detected insertion points and generated clips.

honeyclip broll input.mp4 --workflow my-workflow.json --render -o final.mp4
# Muxes final.mp4 with B-roll inserts; original audio plays underneath.
```

### Quick start (remote — Gemini Veo)

```bash
export GEMINI_API_KEY="your-key-here"
honeyclip broll input.mp4 --backend veo --max-broll 3 --yes
```

You can also store the key in a config file:

- Linux/macOS: `$XDG_CONFIG_HOME/honeyclip/config.toml` (default `~/.config/honeyclip/config.toml`)
- Windows: `%APPDATA%\honeyclip\config.toml`

```toml
[api]
geminiKey = "your-key-here"
comfyuiUrl = "http://127.0.0.1:8188"
```

After creating the file:

```bash
chmod 600 ~/.config/honeyclip/config.toml
```

Add `**/honeyclip/config.toml` to your global `.gitignore`. honeyclip will warn
if the resolved config path falls inside a git repo.

### Backend selection

| Flag value           | Behavior |
|----------------------|----------|
| `--backend auto`     | Tries ComfyUI first; falls back to Veo if a key is set |
| `--backend comfyui`  | Forces ComfyUI; requires `--workflow PATH` |
| `--backend veo`      | Forces Veo; requires `GEMINI_API_KEY` |

### Cost note (Veo)

Veo bills per second of generated video. Each clip is fixed at 8 seconds.

| Tier | Per second | Per 8s clip |
|------|------------|-------------|
| `veo-3.0-fast-generate-001` (default) | $0.15 | $1.20 |
| `veo-3.0-generate-001`                | $0.40 | $3.20 |

Worked example: a 30-minute video with default density (~1 clip per 60s) would request
30 clips x 8s x $0.15/s = **$36**. Use `--max-broll N` to cap.

honeyclip prompts for cost confirmation when running Veo on a TTY. Use `--yes` for
non-interactive runs (CI, scripts).

### ComfyUI URL rule

The ComfyUI URL (from `--comfy-url`, `HONEYCLIP_COMFYUI_URL` or config.toml
`[api] comfyuiUrl`) must be `https`, or plain `http` only to `localhost`,
`127.0.0.1` or `[::1]`, and must not contain a `?query` or `#fragment` (a trailing
`/` is fine). With `--backend auto` or `comfyui`, anything else exits with code 2
before honeyclip contacts it. honeyclip never follows a redirect from the ComfyUI
server, so it only ever talks to the host you configured.

For a ComfyUI on a LAN machine, in WSL or in Docker (for example
`http://host.docker.internal:8188`), pass `--allow-insecure-comfy` or set
`HONEYCLIP_ALLOW_INSECURE_COMFY=1`. This sends prompts and clips unencrypted (a
warning is always printed to stderr, even with `-q`). Credentials in the URL and
non-http schemes are still refused, and `honeyclip post` / OAuth URL checks are not
affected. Safer alternatives: use https, or an SSH tunnel to localhost.

### Face detection and quiet

`broll` runs face detection (honoring `--gpu`) unless you pass `--no-faces`, which is
faster. `-q` / `--quiet` only suppresses progress output; it no longer turns face
detection off.

### Output formats

- Default: `input_broll.json` — list of detected insertion points and generated clip paths.
  Reviewable before rendering.
- With `--render`: `input_broll.mp4` — fully muxed output with B-roll inserts spliced
  in, original audio playing underneath. A `_broll.json` sidecar is also written.

### Limits

- Veo clips are always 8s; honeyclip caps requested pauses at 6s and truncates as needed.
- ComfyUI duration depends on your workflow. honeyclip falls back to freeze-pad or
  speed-ramp fitting if the model returns a shorter clip than requested.
- ComfyUI workflow placeholder system is opt-in: only `{{PROMPT}}`, `{{SEED}}`,
  `{{LENGTH}}` are substituted. Any other tokens pass through unchanged.

### Caveat: first network feature

honeyclip is otherwise offline-first. The `broll` subcommand is the only one that
talks to external services (ComfyUI, localhost by default, or Gemini APIs). API keys are
read from env first, config file second, and never written to logs.

## Audio Enhancement

`honeyclip enhance` cleans up speech audio: noise reduction, hum removal,
de-essing and loudness normalization to -16 LUFS. It writes the input video
with the cleaned audio swapped in (video stream copied, not re-encoded), or just
the cleaned WAV with `--audio-only`.

```bash
honeyclip enhance input.mp4
# Writes input.enhanced.mp4

honeyclip enhance input.mp4 --audio-only -o cleaned.wav
```

Audio files (`.wav`, `.mp3`, `.m4a`, `.flac`, ...) are accepted too and produce a WAV.

By default each stage is `auto`: honeyclip scans the audio for 50/60 Hz hum,
sibilance and a high noise floor, and only runs the stages the audio needs.
Loudness normalization always runs: honeyclip measures the integrated loudness,
applies one constant gain to reach -16 LUFS, and limits peaks to -2 dB (checked at
4x the sample rate). Because the gain is the same everywhere, quiet passages and
the noise left in them are never lifted relative to speech.

**Requirement:** the enhancement chain runs through an `ffmpeg` command-line
program. The `ffmpeg-hc` that ships with honeyclip is for brand steps only, so
install a full `ffmpeg` on your `PATH` (or point `HONEYCLIP_FFMPEG` at one).
Lookup order: `HONEYCLIP_FFMPEG`, then `ffmpeg` beside the honeyclip binary or
in its `build/` or `build/bin/`, then `PATH`. See
[Which commands need an external ffmpeg](#which-commands-need-an-external-ffmpeg).

### Backends

| `--backend`  | What it uses | Needs |
|--------------|--------------|-------|
| `auto` (default) | DeepFilterNet if installed, else ElevenLabs if a key is set | One of the two below; otherwise exits 1 with instructions |
| `local`      | [DeepFilterNet](https://github.com/Rikorose/DeepFilterNet), runs on your machine | `pip install deepfilternet soundfile` (Python 3 on `PATH` as `python3` or `python`; see below) |
| `elevenlabs` | ElevenLabs Voice Isolator API | `ELEVENLABS_API_KEY` |
| `ffmpeg`     | FFmpeg-only chain (`afftdn` denoise, hum notch, de-ess, loudness); no neural model, no network | Just `ffmpeg` |

DeepFilterNet 0.5.6 (the current release) predates recent PyTorch: it uses
`torchaudio.backend`, which newer torchaudio removed. A setup verified to work on
Windows is Python 3.11 with CPU PyTorch 2.2.2 and `soundfile` (on Windows
torchaudio has no audio backend without it, and DeepFilterNet fails with
"Couldn't find appropriate backend"):

```bash
python3.11 -m venv dfenv
dfenv/Scripts/python -m pip install torch==2.2.2 torchaudio==2.2.2 --index-url https://download.pytorch.org/whl/cpu
dfenv/Scripts/python -m pip install deepfilternet soundfile
```

Put `dfenv/Scripts` (Linux/macOS: `dfenv/bin`) first on `PATH` so honeyclip finds
`deepFilter` there.

ElevenLabs key: set it in the environment, or put it in the config file.

```bash
export ELEVENLABS_API_KEY="your-key-here"
```

- Linux/macOS: `$XDG_CONFIG_HOME/honeyclip/config.toml` (default `~/.config/honeyclip/config.toml`)
- Windows: `%APPDATA%\honeyclip\config.toml`

```toml
[elevenlabs]
apiKey = "your-key-here"
```

Restrict the file with `chmod 600 ~/.config/honeyclip/config.toml` and keep it
out of version control. The key is sent only to ElevenLabs as a request header
and is never logged.

### Stage control

`--denoise`, `--voice-isolation`, `--de-reverb`, `--de-ess` and `--hum-removal`
each take `on`, `off` or `auto` (default `auto`).

```bash
honeyclip enhance talk.mp4 --hum-removal=on --de-ess=off
honeyclip enhance talk.mp4 --denoise=off --voice-isolation=off   # only hum/de-ess/loudness
```

The neural backends are the denoise/voice-isolation step: with `--denoise=off` the
local backend does not run DeepFilterNet, and the ElevenLabs backend makes no API
call (and asks no cost question) when both `--denoise` and `--voice-isolation`
resolve to off. De-reverb and voice isolation are never chosen by `auto`; request
them explicitly.

### Cost (ElevenLabs)

The API is billed at roughly **$0.10 per minute** of audio. Runs estimated at
$1.00 or less (10 minutes) go ahead. Above that, honeyclip asks for confirmation
on a terminal and **refuses to run** non-interactively (scripts, CI) unless you
pass `--yes`. The check happens before anything is uploaded.

```bash
honeyclip enhance talk.mp4 --backend=elevenlabs --yes
```

### Options

```
--backend=BACKEND       auto | local | elevenlabs | ffmpeg (default: auto)
--denoise=MODE          on | off | auto (default: auto)
--voice-isolation=MODE  on | off | auto (default: auto)
--de-reverb=MODE        on | off | auto (default: auto)
--de-ess=MODE           on | off | auto (default: auto)
--hum-removal=MODE      on | off | auto (default: auto)
--audio-track N         Audio track to enhance, counting from 1 (default: 1)
--audio-only            Write the cleaned WAV instead of a video
-o, --output PATH       Output path (default: {input}.enhanced.{ext})
--yes                   Skip the ElevenLabs cost confirmation
-q, --quiet             Suppress progress output
--debug                 Show debug information
```

Exit codes: `0` success, `1` backend unavailable, enhancement failed or cost not
confirmed, `2` bad arguments.

### Multiple audio tracks

Recordings with several audio tracks (OBS game/mic/chat tracks, for example)
keep all of them. honeyclip enhances one track, track 1 unless you pass
`--audio-track N`, and copies the others into the output unchanged, in their
original order. It prints a warning naming the track it enhanced. With
`--audio-only`, only the enhanced track is written.

```bash
honeyclip enhance stream.mp4 --audio-track 2   # enhance the mic track only
```

### Notes

- The source channel layout is kept end to end: stereo stays stereo and 5.1 stays
  5.1, with no mono downmix. Audio is processed at 48 kHz and restored to the source
  sample rate afterwards. If DeepFilterNet hands back fewer channels than it was
  given, each channel is cleaned separately and rejoined in the original layout.
  ElevenLabs is sent the file once (per-channel uploads would multiply the cost);
  if it returns fewer channels, honeyclip warns that the stereo image was lost.
- In an `.mp4`/`.mov` output the audio is re-encoded as AAC: 192k up to stereo, plus
  64k per extra channel (448k for 5.1). The video stream is copied.
- Inputs longer than one hour (or over 500 MB) are split at silences, enhanced in
  pieces and rejoined with crossfades. The same applies to API uploads.
- Neither neural backend is bundled. DeepFilterNet is a separate Python install, and
  ElevenLabs is a network service: like `broll`, using it sends your audio off
  machine. `--backend=local` and `--backend=ffmpeg` stay fully offline.

## Voice-over

Generate narration from a script and optionally mix it into a video. honeyclip never
transcribes here: `voiceover` only speaks text.

```bash
honeyclip voiceover script.txt
honeyclip voiceover talk.srt --video talk.mp4

# Re-voice a video from its own transcript
honeyclip transcript video.mp4
# ... edit video.srt ...
honeyclip voiceover video.srt --video video.mp4 --mix replace
```

### Inputs and timing

- `.txt` is read continuously, with a pause at paragraph breaks.
- `.srt`, `.vtt` and `honeyclip transcript` JSON place each line at its timestamp.
- A line that runs past its slot is sped up to at most 1.25x. If it still overruns,
  later lines are pushed back and a warning names each line that moved.
- A line shorter than its slot is followed by silence. Speech is never slowed down.
- A media file as input is an error that points you to `honeyclip transcript`.
- English is the tested language. Other languages work when the voice supports them.

### Local engine (Piper)

honeyclip runs [Piper](https://github.com/rhasspy/piper) as an external program. It is
not bundled, and it is GPL-3.0, so it is invoked, never linked. Install it either way:

- `pip install piper-tts`
- the archived standalone release
  (https://github.com/rhasspy/piper/releases/tag/2023.11.14-2), put on `PATH` or
  pointed to with `HONEYCLIP_PIPER=/path/to/piper`

Voices are separate downloads, and nothing downloads automatically:

```bash
honeyclip voiceover --list-voices            # installed and downloadable (--lang CODE, or --lang all)
honeyclip voiceover --download-voice en_US-lessac-medium
```

`--download-voice` shows the size first (about 60 MiB for the default voice) and
verifies the md5 after downloading. The default voice is `en_US-lessac-medium`.
Voices are stored in `%LOCALAPPDATA%\honeyclip\voices` (Windows) or
`$XDG_DATA_HOME/honeyclip/voices` (default `~/.local/share`); override with
`HONEYCLIP_VOICES_DIR` or `[voiceover] dataDir`. `HONEYCLIP_VOICES_URL` points the
catalog at a mirror (https only). Each voice has its own licence; see its MODEL_CARD.

### Backends

| `--backend` | Behaviour |
|-------------|-----------|
| `auto` (default) | Piper if it and the voice are installed, otherwise ElevenLabs if a key is set. Warns that the text is uploaded. |
| `local` | Piper only. Fully offline. Never falls back. |
| `elevenlabs` | ElevenLabs only. Paid. Never falls back. |

### ElevenLabs

Uses the same key as `enhance`: `ELEVENLABS_API_KEY` or `[elevenlabs] apiKey` in
`config.toml`. Your script text is sent to ElevenLabs.

- List price: $0.08 per 1K characters for `eleven_multilingual_v2` and `eleven_v3`,
  $0.04 for flash models.
- Up to $1 runs without asking. Above $1 it prompts on a terminal, and refuses in
  scripts unless you pass `--yes`.
- `--voice` takes a name or ID. The default comes from `[voiceover] elevenlabsVoice`,
  else the first voice in the account. `--list-voices --backend=elevenlabs` lists them.

### Output and mixing

The output is WAV by default (`{script}.voiceover.wav`), or the format of `-o`. With
`--video` the default is `{video}.voiceover.{ext}` and `--mix` picks the mode:

- `duck` (default): the original audio is lowered about 12 dB under the narration.
- `replace`: only the narration is used.
- `track`: the narration is added as an extra audio stream titled "Voice-over".

Narration is normalized like `enhance`, to about -16 LUFS. Narration that runs past
the end of the video is cut, with a warning.

### Voice and style

| Option | Backend | Range |
|--------|---------|-------|
| `--speed` | both | 0.5-2.0 Piper, 0.7-1.2 ElevenLabs |
| `--length-scale`, `--noise-scale`, `--noise-w` | Piper only | |
| `--stability`, `--style`, `--model` | ElevenLabs only | 0-1 for stability and style |

A knob that belongs to the other backend is rejected, not ignored.

### Configuration

```toml
[voiceover]
voice = "en_US-lessac-medium"
elevenlabsVoice = "your-voice-name-or-id"
dataDir = "/path/to/voices"
piper = "/path/to/piper"

[elevenlabs]
apiKey = "your-key-here"
```

If `config.toml` holds a key, restrict it: `chmod 600 config.toml`.

## Social posting

`honeyclip post` uploads a finished clip to YouTube, TikTok and Instagram
Reels. Posts are private by default, and nothing is uploaded until you confirm
the plan (or pass `--yes`). honeyclip ships no developer credentials: you
register your own app on each platform and give honeyclip its client ID and
secret. Secrets are read from the environment or `config.toml`, never from
command-line flags.

### Requirements

Builds use `-d:ssl`, and Windows builds also use `-d:sslVersion=3-x64`, so
honeyclip loads OpenSSL 3 (`libssl-3-x64.dll` and `libcrypto-3-x64.dll` on
Windows) at startup. This also makes HTTPS work for ElevenLabs, Gemini/Veo and
Piper voice downloads.

- Windows: `nimble make` copies `libssl-3-x64.dll` and `libcrypto-3-x64.dll`
  next to `honeyclip.exe`. It looks in `HONEYCLIP_OPENSSL_DIR`, then Git for
  Windows' `mingw64/bin`, then `PATH`. Keep both DLLs beside the exe. The
  OpenSSL 1.1 DLLs that some other programs install are not used.
- Windows: `nimble make` also copies a CA certificate bundle next to
  `honeyclip.exe` as `cacert.pem`; honeyclip needs it to verify HTTPS servers.
  It uses `HONEYCLIP_CA_BUNDLE` (a PEM file) if set, then
  `HONEYCLIP_OPENSSL_DIR`, then Git for Windows'
  `mingw64/etc/ssl/certs/ca-bundle.crt`. Keep `cacert.pem` beside the exe
  (a `cacert.pem` in a `PATH` folder also works).
- Linux/macOS: install OpenSSL 3 and the system CA certificates with your
  package manager.

Commands that never touch the network (`post --dry-run`, `post list`,
`post accounts`, `post queue cancel`) work even when TLS is not set up.

### Register your own apps

Use placeholders like `your-client-id` below; never paste real secrets into
documents, shell history or version control.

**YouTube (Google Cloud)**

1. Create a project at the Google Cloud console and enable **YouTube Data API v3**.
2. Configure the OAuth consent screen and set its publishing status to
   **In production**. In "Testing" mode, refresh tokens expire after 7 days.
3. Create an OAuth client of type **Desktop app**. The scope used is
   `youtube.upload`.
4. Put the client ID and secret in the config (below). Uploads are limited to
   about 100 per day per project.

**TikTok (TikTok for Developers)**

1. Create an app and add **Login Kit** and the **Content Posting API** with
   **Direct Post**. Request the `video.publish` scope.
2. Register the redirect URI `http://127.0.0.1:8976/callback/` (the default).
3. Copy the client key and secret.
4. An unaudited app can only post as private (`SELF_ONLY`), to a private
   account, for at most 5 users per 24 hours. honeyclip tells you when it
   posts as private for this reason.

**Instagram (Meta, Facebook Login)**

1. Create a Meta app with **Facebook Login for Business**.
2. The Instagram account must be a Business or Creator account linked to a
   Facebook Page.
3. Request the permissions `instagram_basic`, `instagram_content_publish`,
   `pages_show_list` and `pages_read_engagement`.
4. Register the redirect URI `http://127.0.0.1:8976/callback/` (the default).
5. In development mode the app works for accounts that have a role on it.
6. Reels posted through the API are always public.

### Configuration

Add what you need to `config.toml` (same location as the other settings:
`~/.config/honeyclip/config.toml` on Linux/macOS, `%APPDATA%\honeyclip\config.toml`
on Windows):

```toml
[youtube]
clientId = "your-client-id"
clientSecret = "your-client-secret"
categoryId = "22"            # optional, default 22
redirectPort = 0             # optional, default: a random loopback port

[tiktok]
clientKey = "your-client-key"
clientSecret = "your-client-secret"
redirectPort = 8976          # optional
redirectUri = "http://127.0.0.1:8976/callback/"   # optional

[instagram]
appId = "your-app-id"
appSecret = "your-app-secret"
apiVersion = "v23.0"         # optional
redirectPort = 8976          # optional
redirectUri = "http://127.0.0.1:8976/callback/"   # optional

[post]
dataDir = "/path/to/post-data"   # optional
```

Environment variables override or replace the file:

| Variable | Purpose |
|----------|---------|
| `HONEYCLIP_YOUTUBE_CLIENT_ID`, `HONEYCLIP_YOUTUBE_CLIENT_SECRET` | YouTube app credentials |
| `HONEYCLIP_TIKTOK_CLIENT_KEY`, `HONEYCLIP_TIKTOK_CLIENT_SECRET` | TikTok app credentials |
| `HONEYCLIP_INSTAGRAM_APP_ID`, `HONEYCLIP_INSTAGRAM_APP_SECRET` | Instagram app credentials |
| `HONEYCLIP_YOUTUBE_TOKEN`, `HONEYCLIP_TIKTOK_TOKEN`, `HONEYCLIP_INSTAGRAM_TOKEN` | Use a ready-made access token instead of a stored login |
| `HONEYCLIP_POST_DIR` | Folder for `post-log.json` and `post-queue.json` |
| `HONEYCLIP_NO_BROWSER` | Set to `1` to behave as if `--no-browser` was given |

Restrict a config file that holds secrets: `chmod 600 config.toml`.

### Login and accounts

```bash
honeyclip post login youtube
honeyclip post login tiktok --account brand
honeyclip post login instagram --no-browser   # print the URL instead of opening a browser
honeyclip post login youtube --paste          # paste the redirect URL back (headless machines)
honeyclip post accounts                       # signed-in accounts and token expiry, no tokens shown
honeyclip post logout youtube --account brand # forget the account and revoke its token
```

Login opens your browser and listens on a loopback address for the redirect.
On a machine without a browser, use `--no-browser`, open the printed URL
elsewhere, and use `--paste` to paste the final redirect URL (the page that
fails to load is fine; copy its address). Accounts are named with `--account`.

Tokens are stored in `social-tokens.json` beside `config.toml`, with
owner-only permissions (`icacls` on Windows, `0600` elsewhere). If a token
expires or is revoked, `post accounts` says so; run `honeyclip post login
<platform>` again.

### Posting a clip

```bash
honeyclip post clip.mp4 --to youtube,tiktok --title "My clip" --tags a,b
honeyclip post clip.mp4 --to youtube --title "My clip" --dry-run   # plan only
honeyclip post clip.mp4 --to youtube --yes                         # no prompt (scripts)
honeyclip post clip.mp4 --to youtube --force                       # post again
honeyclip post clip.mp4 --to tiktok --account brand
```

honeyclip checks the clip against each platform's limits, prints the plan and
asks for confirmation. A non-interactive run without `--yes` refuses to post.
A clip already posted to the same account is skipped unless you pass
`--force`. Each platform reports its own result, and the exit code is non-zero
if any platform fails.

### Privacy

- The default is `private`. Choose `--privacy private|unlisted|public`.
- Scheduling never makes a post public on its own. A YouTube `--at` post needs
  `--privacy public` (or `[post.youtube] privacy = "public"`, or a shared
  public setting); otherwise it is skipped with a reason. A scheduled public
  YouTube post is uploaded as private and YouTube makes it public at the time.
- A queued TikTok post keeps the privacy it was given.
- Unaudited TikTok apps always post as private (`SELF_ONLY`); you get a notice.
- Instagram has no private Reels, so it is skipped unless you pass
  `--privacy public` or set `[post.instagram] privacy = "public"`.

### Metadata templates

`--template t.toml` reads the `[post]` section of a batch template:

```toml
[post]
enabled = true
to = ["youtube", "tiktok"]
title = "${VIDEO_TITLE} - part ${CLIP_INDEX}"
description = "${HOOK}"
tags = ["shorts", "clips"]
privacy = "private"
tagsMode = "hashtags"        # hashtags | none; omit for native YouTube tags

[post.youtube]
privacy = "public"

[post.tiktok]
title = "${HOOK}"

[post.instagram]
privacy = "public"
```

Precedence is command line, then the platform block, then the shared `[post]`
values. On YouTube, tags are sent as native tags by default; `hashtags` appends
them to the description and `none` drops them. TikTok and Instagram append
hashtags to the caption unless `tagsMode = "none"`.

| Placeholder | Filled from |
|-------------|-------------|
| `${VIDEO_TITLE}` | `--video-title`, or the source video title |
| `${FILENAME}` | The clip's file name |
| `${CLIP_INDEX}` | `--clip-index` (1-based) |
| `${DATE}` | Today's date |
| `${HOOK}` | `--clips-json` (output of `honeyclip clips`) with `--clip-index` |
| `${CHAPTER}` | `--chapters-json` (output of `honeyclip chapters`) or the sidecar `<clip>_chapters.json` |
| `${TRANSCRIPT}` | `--clips-json`, or the sidecar `<clip>.srt` |

A placeholder with no data is left empty and honeyclip warns. Titles and
captions are trimmed to each platform's limits (YouTube title 100, description
5000, tags 500 characters; TikTok and Instagram captions 2200, Instagram at
most 30 hashtags), with a warning.

### Scheduling

```bash
honeyclip post clip.mp4 --to youtube --privacy public --at "2026-12-25 18:30"
honeyclip post clip.mp4 --to tiktok,instagram --privacy public --at "2026-12-25T18:30:00-05:00"
honeyclip post list                # queued and recent posts
honeyclip post queue cancel ID     # cancel a queued post
honeyclip post queue run           # publish everything that is due
```

`--at` takes a local `"YYYY-MM-DD HH:MM"` or an RFC 3339 time with an
offset. YouTube uses its native scheduled publishing, which requires an
explicit public setting (see Privacy). TikTok and Instagram posts are queued
locally and published by `honeyclip post queue run`, so something has to run
that command regularly, as the same user who logged in. If a post is
published after its due time, honeyclip says how late it was.

Windows Task Scheduler (every 15 minutes):

```
schtasks /Create /SC MINUTE /MO 15 /TN "honeyclip post queue" /TR "\"C:\path\honeyclip.exe\" post queue run"
```

cron:

```
*/15 * * * * /path/honeyclip post queue run
```

### Batch templates

```bash
honeyclip batch <folder> --template t.toml [-o DIR] [-j N] [--gpu BACKEND] [--gpu-workers N] [--resume] [--check] [--dry-run]
```

A template is a TOML file applied to every video found in the folder.

```toml
edit = "audio"
margin = "0.2s"
whenSilent = "cut"
whenNormal = "nil"
engage = 50
noFaces = false
noTranscript = false
gpu = "auto"           # engage face detection backend: auto, cuda, coreml, cpu
outputFormat = "mp4"      # a video container or an NLE kind (see below)
outputSuffix = "_edited"
outputDir = "out"

[brand.watermark]
enabled = true
imagePath = "logo.png"
position = "bottom-right" # top-left, top-right, bottom-left, bottom-right, center
scale = 0.1               # fraction of video width (default 0.1)
opacity = 1.0             # default 1.0
offsetX = 10              # pixels from the edge (default 10)
offsetY = 10

[brand.introOutro]
introPath = "intro.mp4"
outroPath = "outro.mp4"

[brand.captionStyle]
enabled = true            # required: captions are burned only when true
preset = "tiktok"         # traditional | modern | tiktok
fontPath = ""
fontSize = 0              # 0 = preset default
color = ""
position = "bottom"       # bottom | center | top
# outline, shadow, backgroundBox: leave out to keep the preset's choice;
# true or false forces it on or off (false also turns a preset's default off)
# outline = true
# shadow = false
# backgroundBox = false
```

- Brand paths (`imagePath`, `introPath`, `outroPath`, `fontPath`) are relative to the template file.
- Each file runs edit, then captions, then watermark, then intro/outro. Intro and outro clips are re-encoded to match the video.
- Captions need a whisper model in `~/.cache/whisper`. A clip with no audio or no speech is not a failure: captions are skipped for that file (its OK line says so) and the other brand steps still run.
- Brand steps run the bundled `ffmpeg-hc` beside honeyclip and need no external `ffmpeg` (see [Which commands need an external ffmpeg](#which-commands-need-an-external-ffmpeg)). Captions use the bundled Liberation Sans Bold unless `fontPath` is set.
- Brand steps re-encode with H.264 (CRF 18) + AAC for mp4, mov, m4v, mkv, ts and avi, and VP9 + Opus for webm. Any other container (for example `.wmv` kept from the input) is refused before processing when brand steps are on; set `outputFormat`. .flv is not supported for brand steps (the bundled FFmpeg has no FLV muxer); set outputFormat to one of the containers above.
- `engage` runs `honeyclip engage` first and writes `<file name>.engage.json` beside each input (for example `talk.mp4.engage.json`), so `talk.mp4` and `talk.mov` in one folder never share engagement data. The editor also reads an older `<stem>.engage.json`, but only when no other video in the folder has the same stem.
- The old `cut()` / `nil()` forms of `whenSilent` / `whenNormal` are still accepted, with a notice.
- `outputFormat` can be a video container or an NLE export: `premiere`, `resolve`, `final-cut-pro`, `shotcut`, `kdenlive`, `v1`, `v2`, `v3`. `clip-sequence` is not allowed. NLE exports get no brand steps.
- The template is checked before anything runs. Every problem is listed by field and the command exits 2.
- `--check` prints the files, output paths and steps (and post targets) and exits without processing.
- `--resume` skips finished files and retries failed ones. Files match however the input path is spelled (`vids`, `.\vids\` or an absolute path). A checkpoint made with a different template or input is ignored with a warning, and a single-file run keeps its own `.honeyclip-batch.<file name>.json`.
- `-j N` runs exactly N files at once (up to 8).
- There is no time limit on a step by default, so long encodes are never cut off. Set `HONEYCLIP_BATCH_STEP_TIMEOUT` to a number of minutes (for example `90`) to stop any single step (engage, edit, captions, watermark, intro/outro) that runs longer; that file then fails with `timed out after ...` and the batch moves on.
- GPU in batch (only the `engage` pre-step uses the GPU):
  - Backend precedence: `--gpu` > `HONEYCLIP_GPU` > template `gpu` > `auto`. An invalid value is a template problem (exit 2, and `--check` names the source). `HONEYCLIP_GPU` only affects `batch`; standalone `engage`, `reframe` and `broll` ignore it.
  - CUDA slot cap = (free VRAM - 1024 MiB) / 768 MiB per session, read from `nvidia-smi`. It is never more than the worker count (`-j`), and it is 1 when `nvidia-smi` gives nothing, fails or takes longer than 10 s. With several NVIDIA GPUs the card with the least free VRAM is used, unless `CUDA_DEVICE_ORDER=PCI_BUS_ID` is set and `CUDA_VISIBLE_DEVICES` starts with an index, which then names the card; `--gpu-workers` overrides the estimate. The log shows it: `[batch] GPU: cuda (from --gpu); CUDA slots 3 of 3 worker(s) (free VRAM ... MiB, reserve 1024 MiB, 768 MiB per session)`.
  - Override the cap with `--gpu-workers N` or `HONEYCLIP_GPU_WORKERS` (0 = every file on CPU). Tune the estimate with `HONEYCLIP_GPU_RESERVE_MIB` (default 1024) and `HONEYCLIP_GPU_SESSION_MIB` (default 768).
  - Files over the cap run face detection on CPU and the log says so: `[batch] <file>: no free CUDA slot (cap N); face detection on CPU`.
  - A file whose face detection fails on the GPU (also with an explicit `--gpu cuda`) is retried once on CPU with a notice. Other failures are not retried. After a "CUDA is unavailable" failure the rest of the run goes straight to CPU.
  - The summary line (each part is printed only when non-zero, and nothing when all are zero): `[batch] GPU: X file(s) fell back to CPU (A retried on CPU after a GPU failure, B recovered in-process); D failed on GPU and again on CPU; C ran on CPU (no free CUDA slot); E ran on CPU (CUDA unavailable earlier in this run)`. The "fell back" count is successful CPU retries plus in-process recoveries. A file whose CPU retry also failed is counted only as "failed on GPU and again on CPU" (it is also in the failed list). Files over the cap and files sent to CPU after CUDA was found unavailable are listed separately. GPU notices are shown on both OK and FAIL lines.
  - "Recovered in-process" counts only files where `--gpu auto` actually started face detection on CUDA, CUDA failed (session or mid-run), and the same engage run finished on CPU; only those print `[gpu-fallback] ...`. On a machine with no NVIDIA GPU, no ONNX Runtime or no working CUDA, auto mode just uses the CPU: there is no marker and nothing is counted.
  - Each engage child uses about 1 GB of host RAM regardless of the cap.
- Exit codes: 0 all files succeeded, 1 some files failed (each listed with its error) or a post failed, 2 template or usage problem found before processing. The summary and failure list are printed before any posting starts.

### Batch posting

```bash
honeyclip batch input.mp4 --template t.toml --post
honeyclip batch input.mp4 --template t.toml --post-to youtube,tiktok --yes
honeyclip batch input.mp4 --template t.toml --post-dry-run
```

Or set `enabled = true` and `to = [...]` in the template's `[post]` section.
You confirm once for the whole batch (`--yes` skips it, and is required when
not interactive). Each output gets its own clip index, video title and sidecar
data.

### Platform limits

honeyclip checks these before uploading and never re-encodes. A clip that
breaks a limit is skipped for that platform with a hint (for example
`honeyclip reframe` for vertical video or `honeyclip clips` for shorter clips).

| | YouTube | TikTok | Instagram Reels |
|--|---------|--------|-----------------|
| Duration | Shorts: 3 min or less (warning only) | Up to 10 min (the account's own limit is only known when posting) | 3 s to 15 min |
| Size | 256 GiB | 4 GB | 300 MB |
| Container | any video | MP4, MOV, WebM | MP4, MOV |
| Video codec | any | H.264, H.265, VP8, VP9 | H.264, HEVC |
| Frame rate | any | 23-60 | 23-60 |
| Resolution / aspect | Shorts: square or vertical | 360-4096 px per side | width up to 1920, aspect 0.01:1 to 10:1 |
| Audio | any | any | AAC, up to 48 kHz |
| Daily cap | about 100 uploads | about 15 API posts per creator; 5 users unaudited | 100 API posts per 24 h |

Instagram's duration limit is checked before the "public only" skip.
Checks that cannot be verified from the file produce a warning instead.

### Troubleshooting

- **401 or `invalid_grant`**: the token expired or was revoked. Run
  `honeyclip post login <platform>` again. With a Google app in "Testing"
  mode, tokens expire after 7 days; set it to "In production".
- **YouTube quota errors**: the project allows about 100 uploads a day; try
  again after the quota resets.
- **TikTok daily cap or "unaudited" errors**: unaudited apps post privately to
  a private account, for at most 5 users a day. Passing TikTok's audit lifts this.
- **Instagram account not found**: the Instagram account must be a Business
  or Creator account linked to a Facebook Page, and you must have granted the
  Page permissions at login. Reels are limited to 100 API posts per 24 hours.
- **`could not load: libcrypto...` or "OpenSSL runtime not found"**:
  honeyclip cannot start without OpenSSL 3. Keep `libssl-3-x64.dll` and
  `libcrypto-3-x64.dll` beside `honeyclip.exe`, or set `HONEYCLIP_OPENSSL_DIR`
  to a folder containing them and rebuild with `nimble make`.
- **"No SSL/TLS CA certificates found" or "CA certificate bundle not found"**:
  put a PEM CA bundle next to `honeyclip.exe` as `cacert.pem` (for example a
  copy of Git for Windows' `mingw64\etc\ssl\certs\ca-bundle.crt`), or set
  `HONEYCLIP_CA_BUNDLE` and rebuild with `nimble make`. Never turn certificate
  checks off.
- **Unconfirmed details**: the TikTok video link format and some Instagram
  response field names have not been verified against live accounts, so a
  missing or odd link in the output does not necessarily mean the post
  failed. Check the platform itself.

## License

[Public Domain (Unlicense)](LICENSE)
