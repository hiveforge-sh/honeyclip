---
phase: 26
slug: gpu-and-memory-wiring
status: draft
nyquist_compliant: true
wave_0_complete: false
created: 2026-12-12
---

# Phase 26 — Validation Strategy

> Per-phase validation contract for feedback sampling during execution.

---

## Test Infrastructure

| Property | Value |
|----------|-------|
| **Framework** | Nim `unittest` (new `tests/ml/t_*.nim` files that don't link FFmpeg), plus the existing `tests/unit.nim` and the Python E2E tests |
| **Config file** | none; flags come from `nim.cfg` and the command line |
| **Quick run command** | `nim c -d:ssl -d:sslVersion=3-x64 --gcc.exe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --gcc.linkerexe:"$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe" --path:src -r tests/ml/<file>.nim 2>&1 \| tail -30` |
| **Full suite command** | all `tests/ml/t_*.nim`, then `nimble test`, then the Python suites (`tests/test.py`, `test_batch`, `test_social`) |
| **Estimated runtime** | about 20 s per ML test file; about 10 min for the full suite |

Never redirect nim build output to a file or to `/dev/null`. Pipe it through `tail` instead.

---

## Sampling Rate

- **After every task commit:** run the one relevant `tests/ml/t_*.nim` file.
- **After every plan wave:** run all `tests/ml/t_*.nim` files and `nimble test`.
- **Before `/gsd:verify-work`:** the full suite is green, the Docker Linux run is green, and the CUDA parity run has passed on this PC after the user installs CUDA (D-19). The 4K peak-memory report is captured and the macOS CoreML UAT item is listed.
- **Max feedback latency:** 60 seconds

---

## Per-Requirement Verification Map

The planner maps these rows to task IDs. They come from 26-RESEARCH.md § Validation Architecture.

| Requirement | Behavior | Test Type | Automated Command | File Exists | Status |
|-------------|----------|-----------|-------------------|-------------|--------|
| GPU-03 | The backend resolution matrix (auto, explicit, unavailable, ORT missing) with fake probes | unit | `-r tests/ml/t_backend.nim` | ❌ W0 | ⬜ pending |
| GPU-03 | `auto` and `cpu` give identical faces on the fixture frame | integration (ORT CPU) | `-r tests/ml/t_yunet_cpu.nim` | ❌ W0 | ⬜ pending |
| GPU-03 | An explicitly requested backend that is unavailable exits non-zero with a message | CLI smoke | `honeyclip reframe clip.mp4 --gpu cuda --no-open; echo $?` | ❌ W0 | ⬜ pending |
| GPU-01 | CUDA session and detection on the RTX 3090 Ti match CPU within tolerance, and timings are printed | opt-in integration (`HONEYCLIP_TEST_CUDA=1`) | `-r tests/ml/t_cuda_parity.nim` + `tests/ml/compare_backends.sh` | ❌ W0 | ⬜ pending |
| GPU-02 | The CoreML path compiles behind a guard; requesting it on a non-Mac gives a clear error | unit + manual UAT | `-r tests/ml/t_backend.nim` | ❌ W0 | ⬜ pending |
| MEM-01 | The pool allocates N buffers once and never per frame | unit (threads) | `-r tests/ml/t_framequeue.nim` | ❌ W0 | ⬜ pending |
| MEM-02 | Queue depth stays at or below `maxQueueFrames`; the producer blocks; the thread joins cleanly on EOF and on error | unit (threads) | `-r tests/ml/t_framequeue.nim` | ❌ W0 | ⬜ pending |
| MEM-02 | The logged estimate equals the memory actually allocated | unit | `-r tests/ml/t_framequeue.nim` | ❌ W0 | ⬜ pending |
| MEM-02 / D-18 | 4K clips of 20 s and 60 s: peak working set is reported and grows by at most about 15% | integration + report | `tests/ml/peakmem_4k.sh` | ❌ W0 | ⬜ pending |
| decode | YuNet output decoding and NMS on synthetic tensors | unit | `-r tests/ml/t_yunet_decode.nim` | ❌ W0 | ⬜ pending |
| D-05 / D-06 | `ensureModel` with mocked download: success, hash mismatch, failure and `.part` clean-up | unit | `-r tests/ml/t_modelcache.nim` | ❌ W0 | ⬜ pending |
| D-16 | Linux in a throwaway Docker container: build, faces harness, `--gpu auto` falls back to CPU, queue tests | docker | `docker build` + `docker run --rm` | ❌ W0 | ⬜ pending |
| SC-5 | The Windows behaviour is documented | doc check | `grep` in the docs | ❌ W0 | ⬜ pending |

*Status: ⬜ pending · ✅ green · ❌ red · ⚠️ flaky*

---

## Wave 0 Requirements

- [ ] New test files: `tests/ml/t_backend.nim`, `t_yunet_decode.nim`, `t_yunet_cpu.nim`, `t_modelcache.nim`, `t_framequeue.nim`, `t_cuda_parity.nim`.
- [ ] `tests/fixtures/yunet/face_detection_yunet_2026may.onnx`, committed with its MIT licence note, plus a small face-frame fixture.
- [ ] A script that generates the 4K clip into a gitignored folder.
- [ ] A Docker scratch Dockerfile for the Linux proof.
- [ ] A `.gitignore` exception for `tests/ml/` and `tests/fixtures/yunet/`. The repo ignores `tests/*`.

---

## Manual-Only Verifications

| Behavior | Requirement | Why Manual | Test Instructions |
|----------|-------------|------------|-------------------|
| CUDA install (CUDA 12.8+ and cuDNN 9) | GPU-01 | A system install that only the user can do (D-19) | The user installs it; then run `tests/ml/compare_backends.sh` |
| CoreML backend on a Mac | GPU-02 | There is no Mac available (D-17) | On an Apple Silicon Mac, run `honeyclip reframe <clip> --gpu coreml`. The log should show the coreml backend, and the faces should match a `--gpu cpu` run. |

---

## Validation Sign-Off

- [ ] All tasks have `<automated>` verify or Wave 0 dependencies
- [ ] Sampling continuity: no 3 consecutive tasks without automated verify
- [ ] Wave 0 covers all MISSING references
- [ ] No watch-mode flags
- [ ] Feedback latency < 60s
- [ ] `nyquist_compliant: true` set in frontmatter

**Approval:** pending

---

## Task Mapping (added by the planner, 2026-12-12)

| Validation row | Plan / task | Automated command |
|----------------|-------------|-------------------|
| GPU-03 resolution matrix | 26-02 T1-T2 | `-r tests/ml/t_backend.nim` |
| GPU-03 auto == cpu on fixture | 26-08 T2 (unit), 26-10 T2 (pipeline, `cmp` of harness frames) | `-r tests/ml/t_detector.nim`; `faces_harness --frames-only` x2 + `cmp` |
| GPU-03 explicit unavailable exits non-zero | 26-10 T2, 26-11 T2 | `bash tests/ml/cli_gpu_smoke.sh` |
| GPU-01 CUDA parity + timings | 26-08 T3 (opt-in test), 26-14 T2 (tooling), 26-16 T2 (run after checkpoint T1) | `HONEYCLIP_TEST_CUDA=1 ... -r tests/ml/t_cuda_parity.nim`; `A=cpu B=cuda bash tests/ml/compare_backends.sh` |
| GPU-02 CoreML guard + UAT | 26-02 (coreml on non-mac raises), 26-07 T2 (probeCoreml), 26-15 T2 (UAT) | `-r tests/ml/t_backend.nim`, `-r tests/ml/t_ort_load.nim` |
| MEM-01 N buffers, no per-frame alloc | 26-03 T1, 26-09 T1-T2 | `-r tests/ml/t_framequeue.nim` |
| MEM-02 depth <= bound, blocking, clean join | 26-03 T1, 26-09 T2, 26-13 T2 (`--max-queue 2`) | `-r tests/ml/t_framequeue.nim` |
| MEM-02 estimate == allocated | 26-03 T1, 26-09 T2 | `-r tests/ml/t_framequeue.nim`; engage log line |
| MEM-02 / D-18 4K peak report | 26-14 T1 | `bash tests/ml/peakmem_4k.sh` |
| decode / NMS | 26-05 T1 | `-r tests/ml/t_yunet_decode.nim` |
| D-05 / D-06 ensureModel | 26-04 T1-T2 | `-r tests/ml/t_modelcache.nim` |
| D-16 Linux Docker | 26-13 T1-T2 | `bash scripts/docker/run-linux-ml.sh` |
| SC-5 Windows documented | 26-15 T1 | grep checks in 26-15 acceptance criteria |
| Fixtures / Wave 0 | 26-01 T1-T2 | `-r tests/ml/t_fixtures.nim`; `bash tests/ml/make_test_media.sh` |

Every implementation task has an automated verify; the only manual step is the CUDA install checkpoint (26-16 T1), and the macOS CoreML UAT (26-HUMAN-UAT.md).
