---
phase: 28-batch-gpu-control
plan: 05
subsystem: batch
tags: [gpu, cuda, docs, validation]
requires: [28-04]
provides: [README batch GPU docs, real-GPU proof of the slot cap, signed-off VALIDATION.md]
affects: [README.md, src/batch/gpugate.nim, src/ml/detector.nim]
key-files:
  modified: [README.md, src/batch/gpugate.nim, src/ml/detector.nim, tests/batch/t_gpugate.nim, .planning/phases/28-batch-gpu-control/28-VALIDATION.md]
decisions:
  - nvidia-smi output is read with execProcess (to EOF), not outputStream.readAll
metrics:
  completed: 2026-12-15
---

# Phase 28 Plan 05: Batch GPU docs, real RTX 3090 Ti proof, validation sign-off

README documents every batch GPU control. The real GPU run exposed and fixed a Windows bug in the VRAM probe. All suites are green and 28-VALIDATION.md is signed off.

## Commits

- e5c2ece0 docs(28-05): document batch GPU control in README
- b612a122 fix(28-05): read nvidia-smi output to EOF so the VRAM probe works on Windows
- (final) docs(28-05): summary and validation sign-off

## Deviation

**[Rule 1 - Bug] VRAM probe returned nothing on Windows.** The first real run logged `CUDA slots 1 of 3 worker(s) (nvidia-smi unavailable, conservative default of 1)` even though nvidia-smi works. `Process.outputStream.readAll` returned only `15872` of `15872, 23028` (it stops after the first partial pipe read), so `parseVramLine` rejected it. Fix: `probeVram` (src/batch/gpugate.nim) and `deviceNameProbe` (src/ml/detector.nim) now use `osproc.execProcess` (reads to EOF, no shell). Regression test added to tests/batch/t_gpugate.nim (real probe returns both columns, skipped without nvidia-smi). honeyclip.exe rebuilt (nimble make), then the real runs below were done on the rebuilt binary and the full suites run after the fix.

## Real GPU run (RTX 3090 Ti, native Windows)

Env: CUDA_PATH=CUDA v12.9, HONEYCLIP_CUDA_DIR=cudnn9 bin, HONEYCLIP_ORT_DIR=build/lib/ort, HONEYCLIP_FACE_MODEL=tests/fixtures/yunet/face_detection_yunet_2026may.onnx. Input: three copies of build/test-media/face720_10s.mp4 (a, b, c). Template: `engage = "40"`, `noTranscript = true`, `edit = "none"`, `outputSuffix = "_e"`.

Run 1: `honeyclip batch <dir> -t t.toml -j 3 --gpu cuda --gpu-workers 1` (exit 0)

```
[batch] GPU: cuda (from flag); CUDA slots 1 of 3 worker(s) (set by --gpu-workers)
[batch] b.mp4: no free CUDA slot (cap 1); face detection on CPU
[batch] c.mp4: no free CUDA slot (cap 1); face detection on CPU
[batch] OK   c.mp4 (9.7s) [face detection on CPU, no free CUDA slot]
[batch] OK   b.mp4 (9.8s) [face detection on CPU, no free CUDA slot]
[batch] Done: 3 succeeded, 0 failed of 3
[batch] GPU: 2 ran on CPU (no free CUDA slot)
```

Run 2: same, without `--gpu-workers` (exit 0)

```
[batch] GPU: cuda (from flag); CUDA slots 3 of 3 worker(s) (free VRAM 15795 MiB, reserve 1024 MiB, 768 MiB per session)
[batch] Done: 3 succeeded, 0 failed of 3
```

nvidia-smi memory.used during run 2: base 6989 MiB, samples (about 0.4 s apart) 7013, 7676, 7678, 6980 ... 6844; peak 7678, so about 690 MiB over base for up to three concurrent sessions (coarse sampling, noisy desktop GPU). Cap at 15795 MiB free is 3 (clamped to -j 3).

## Full suites (after the fix, rebuilt honeyclip.exe)

All 54 unit binaries run one at a time through `tests/run_nim_test.sh`: every one `rc=0 failed=0`. Per suite:

- tests/unit.nim ok=435; unit_broll ok=83; unit_audio ok=108; unit_voice ok=169
- tests/social (18 files): all rc=0, failed=0 (t_auth 27, t_batchpost 12, t_config_social 13, t_filelock 10, t_http_request 7, t_instagram 12, t_limits 7, t_metadata 22, t_oauth_core 16, t_post_cli 16, t_queuerun 20, t_runner 25, t_schedule 7, t_store 13, t_template_post 5, t_tiktok 18, t_tokens 10, t_transfer 8, t_types 4, t_youtube 10)
- tests/batch (all t_*.nim): rc=0, failed=0 (t_batch_cli 8, t_brand_graphs 8, t_brandsteps 11, t_checkpoint 10, t_editparse 5, t_exec 12, t_exportkinds 6, t_extract 7, t_gpugate 46, t_presets 8, t_progress 7, t_runner 16, t_templates 12, t_toargs 7, t_validate 25, plus the rest of the folder)
- tests/ml (all t_*.nim): rc=0, failed=0 (t_backend 16, t_cuda_parity 0 asserts but runs, t_cudamem 6, t_detector 25, t_embedder 10, t_fixtures 2, t_framequeue 6, t_libfd 1, t_modelcache 13, t_ort_load 10, t_parity 8, t_peakmem 3, t_yunet_cpu 4, t_yunet_decode 14)
- `python tests/test_batch.py`: Ran 75 tests, OK
- `HONEYCLIP_TEST_CUDA=1 bash tests/run_nim_test.sh tests/ml/t_cuda_parity.nim`: `parity: 5/5 inputs matched`, rc=0, no SKIP
- `EXPECT_CUDA=1 bash tests/ml/cli_gpu_smoke.sh`: `failures: 0`

## README changes

Batch templates: `gpu = "auto"` in the example, `[--gpu BACKEND] [--gpu-workers N]` in the synopsis, and a "GPU in batch" bullet group (precedence, batch-only HONEYCLIP_GPU, slot cap formula and overrides, CPU overflow line, single CPU retry, summary line, no-ORT auto fallback counted as recovered, ~1 GB host RAM per engage child). Face detection and GPU: explicit `--gpu cuda` never-falls-back note now says standalone only and links to batch; adds the `[gpu-failure]` / `[gpu-fallback]` marker note and the GPU-07 result (about 280-360 MiB per session, no measurable change from ORT arena/workspace options, none shipped). File kept as cp1252.

## Validation

28-VALIDATION.md signed off: task map filled, E2E rows name tests/batch_e2e/test_gpu.py, Wave 0 done, manual rows filled, `status: complete`, `nyquist_compliant: true`, `wave_0_complete: true`.

## Self-Check: PASSED

Commits e5c2ece0 and b612a122 exist; README decodes as cp1252; no nim.exe or honeyclip.exe left running; STATE.md and ROADMAP.md not staged.
