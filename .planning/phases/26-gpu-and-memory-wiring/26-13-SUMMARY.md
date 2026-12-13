---
phase: 26-gpu-and-memory-wiring
plan: 13
subsystem: verification
tags: [linux, docker, verification]
requires: [26-10, 26-11]
provides:
  - "scripts/docker/{Dockerfile.linux-ml,linux-ml-checks.sh,run-linux-ml.sh}: reproducible Linux CPU proof (D-16)"
key-files:
  created: [scripts/docker/Dockerfile.linux-ml, scripts/docker/linux-ml-checks.sh, scripts/docker/run-linux-ml.sh]
  modified: [src/analyze/faces.nim]
decisions:
  - "scdet in the faces graph no longer uses s=1 (it forwarded only scene-change frames)"
requirements: [GPU-01, GPU-03, MEM-01, MEM-02]
metrics:
  completed: 2026-12-12
---

# Phase 26 Plan 13: Linux Docker proof Summary

A throwaway Ubuntu 26.04 container (apt FFmpeg 8.0.1, Nim 2.2.2, PCRE 8.45, ORT 1.30.1 CPU, all downloads SHA-256 pinned) builds honeyclip and the ML tests and passes every Linux check: `LINUX-ML: 20/20 checks passed`.

## Commits
- a91212d2 feat(26-13): Docker image, in-container checks, host driver
- 51475160 fix(26-13): Windows path for docker build (cygpath -m), recursive ORT header copy
- d011359d fix(26-13): accept t_modelcache_live SKIP line; KEEP_IMAGE=1 debug switch
- f4df8358 fix(26-13): scdet must not use s=1 in the faces sampling graph (real defect, see below)

## Linux results (final run)
- Build: honeyclip (release) and faces_harness compile on GCC 14 with no changes to the 26-07 OrtApi declarations (nim.cfg already has -Wno-incompatible-pointer-types). No `fix` needed there.
- tests/ml: all 14 files pass; t_libfd, t_cuda_parity, t_modelcache_live print SKIP as expected, the rest `[OK]`.
- fps filter present (ffmpeg 8.0.1-3ubuntu2 CLI, `avfilter fps present: 1`).
- (b) `--gpu auto`: `[gpu] backend: cpu (CUDA unavailable: ...)`; `harness: frames=10 faces=10 backend=cpu detector=yunet-2026may-s0.6-n0.3 elapsed_ms=354 peak=205.3 MiB`. Fallback reason text: "CUDA execution provider is not enabled in this build."
- (c) `--max-queue 2`: `frames=10 faces=10`, `max 1 in flight` (bound respected; default bound 30 frames, 35.1 MiB pool).
- (d) `--frames-only` cpu and auto are byte-identical.
- (e) `--gpu cuda`: exit 1, "--gpu cuda requested but CUDA is unavailable".
- (f) `honeyclip reframe ... --strategy largest-face --gpu auto` exits 0, writes a 9:16 mp4, logs the backend line.
- (g) HONEYCLIP_ORT_DIR=/nonexistent: `detector=none`, "face detection is disabled", exit 0 (no libfacedetection in the image).
- (h) engage (informational): `honeyclip engage` on the clip exits 1 with "No whisper model found" (the image builds without whisper), i.e. it gets past the audio stage that Pitfall 13 predicted would fail; no transcript-free run was attempted beyond that.
- Image honeyclip-linux-ml:26 removed afterwards (`docker image ls -q` empty). No prune, no wsl.

## Deviations
1. [Rule 1 - Bug] `src/analyze/faces.nim`: the scdet filter was built as `scdet=t=..:s=1`. `s` is sc_pass, which forwards ONLY scene-change frames, so wherever FFmpeg has scdet (apt FFmpeg 8.0.1) a 10 s clip yielded 1 sampled frame (at 8.4 s). The Windows FFmpeg build has no scdet filter, which hid it. Removed `s=1`; Linux now yields 10 frames. Windows t_parity and t_peakmem rerun green (graph unchanged there). clips.nim keeps `s=1` deliberately (it wants only the cuts).
2. [Rule 3] run-linux-ml.sh passes `cygpath -m` paths to docker build (a /tmp MSYS path is not found by docker.exe); the Dockerfile copies ORT headers with `cp -r` (include/ has a subdirectory); the SKIP check also accepts t_modelcache_live.
3. Process slip: one intermediate commit used `-a` and briefly swept in .planning/STATE.md; it was soft-reset and recommitted without STATE.md. STATE.md remains unstaged/modified as found.

## Notes for later plans
- On any FFmpeg with scdet, scene scores now flow to the sampler for the first time (Windows still has no scdet), so adaptive-sampling behaviour (maxFps spikes) is newly exercised on Linux.
- `KEEP_IMAGE=1 bash scripts/docker/run-linux-ml.sh` keeps the image for debugging; remove it with `MSYS_NO_PATHCONV=1 docker image rm honeyclip-linux-ml:26`.
- Not exercised: Linux CUDA, libfacedetection on Linux, engage with a whisper model.

## Self-Check: PASSED
