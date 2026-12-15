---
phase: 26-gpu-and-memory-wiring
verified: 2026-12-15T11:58:00Z
status: gaps_found
score: 9/10 must-haves verified
overrides_applied: 0
gaps:
  - truth: "Face tracking runs ONNX (ArcFace embedding) inference through the GPU provider loader in a shipped command (phase goal 'detection and tracking'; 26-12 truths: reframe loads ArcFace on the detector's backend, logs which backend ArcFace runs on, --arcface auto downloads the pinned model)"
    status: failed
    reason: "Review fix WR-11 (f4ba3c8b) deliberately removed ArcFace loading from reframe because FaceTracker.updateTracks has no production caller. initEmbedder still loads through loadModelWithProviders (src/tracking/embeddings.nim:44) and t_embedder covers it, but no command runs embedding inference, logs an ArcFace backend, or downloads the model. --arcface auto|PATH only prints 'ArcFace: --arcface is not used by reframe yet'."
    artifacts:
      - path: "src/cmds/reframe.nim"
        issue: "lines ~220-228: --arcface accepted but only prints a notice; no newTracker(arcPath, backend), no 'ArcFace: loaded on' log"
      - path: "src/tracking/tracker.nim"
        issue: "updateTracks (line 62) has no caller anywhere in src/, so the tracker never runs embedding inference"
    missing:
      - "Either wire FaceTracker.updateTracks (with the ArcFace embedder on lastBackendDecision().backend) into the reframe loop, then restore the ArcFace backend log and --arcface auto download"
      - "Or accept the deviation with an override in this file (suggested YAML in the report body) and track ArcFace re-identification as future work"
human_verification:
  - test: "CoreML on Apple Silicon (26-HUMAN-UAT.md section 1)"
    expected: "[gpu] backend: coreml; compare_backends.sh cpu vs coreml PASS"
    why_human: "Needs an Apple Silicon Mac (GPU-02)"
  - test: "Intel Mac notice (26-HUMAN-UAT.md section 2)"
    expected: "fetchort prints the no-official-build notice; runs fall back to libfacedetection; --gpu coreml exits non-zero"
    why_human: "Needs an Intel Mac (D-22)"
  - test: "Linux with an NVIDIA GPU (26-HUMAN-UAT.md section 3)"
    expected: "[gpu] backend: cuda on Linux; compare_backends PASS; peakmem_4k PASS"
    why_human: "Needs Linux + NVIDIA hardware (GPU-01 Linux; Docker proof was CPU only)"
---

# Phase 26: GPU and Memory Wiring Verification Report

**Phase Goal:** The Phase 15 GPU and memory work is actually used: face detection and tracking run ONNX inference through the GPU provider loader with CPU fallback, and the 4K frame path uses the buffer pool and a bounded queue.
**Verified:** 2026-12-15T11:58:00Z
**Status:** gaps_found (one gap, which looks intentional; see the override suggestion)
**Re-verification:** No, initial verification

## Goal Achievement

### Observable Truths

| # | Truth | Status | Evidence |
|---|-------|--------|----------|
| 1 | SC1: Face detection loads its model via `loadModelWithProviders` and logs the backend in use | VERIFIED | `src/ml/yunet.nim:18` `loadModelWithProviders(env, modelPath, backend)`. `faces()` opens `openFaceDetector(params.gpu)` (`src/analyze/faces.nim:616`) and logs `logLines(det)`. Live run (verifier): `reframe --gpu cuda` logged `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)`, exit 0; `--gpu cpu` logged `[gpu] backend: cpu (requested)`, exit 0 |
| 2 | SC1: The embedding (ArcFace) loader uses `loadModelWithProviders` with a backend parameter | VERIFIED (code level) | `src/tracking/embeddings.nim:44`; `newTracker(modelPath, backend)` threads the backend (`tracker.nim:54`); t_embedder 10 OK (fixer report). No command calls it; see truth 3 |
| 3 | Goal "tracking runs ONNX inference": a shipped command runs ArcFace embedding inference on the resolved backend and logs it (26-12 truths) | FAILED | WR-11 fix f4ba3c8b removed ArcFace loading from reframe. `updateTracks` has no caller in `src/`. `--arcface` now only prints a notice. The deviation is deliberate and documented (README:177, TROUBLESHOOTING:341) |
| 4 | SC2: With no GPU, the same commands fall back to CPU automatically with identical results | VERIFIED | `resolveBackend` auto never raises (t_backend 16/16 OK, run by verifier). t_detector "auto and cpu give identical results (SC-2)" OK; CUDA->CPU retry and ->libfacedetection chains covered (25/25 OK, run by verifier). Orchestrator: with CUDA env unset, auto logs `cpu (CUDA unavailable: ...)` and exits 0. compare_backends cpu vs cuda: 0 mismatches at 720p and 4K. Linux Docker: auto falls back to CPU, frames-only cpu/auto byte-identical |
| 5 | Explicit unavailable `--gpu cuda/coreml` exits non-zero; an unknown value is rejected | VERIFIED | `faces.nim:617` catches `BackendUnavailable` and calls `error`. Verifier: `reframe --gpu bogus` -> "Unknown --gpu value: bogus. Use auto, cuda, coreml or cpu", exit 1. Orchestrator: `--gpu cuda` without CUDA -> exit 1 |
| 6 | SC3: The face pipeline acquires and releases frames through the buffer pool, and the queue is bounded by `maxQueueFrames` | VERIFIED | `faces.nim:660-661` `newFrameQueue(clamp(maxQueueFrames,1,256), ...)`. Decode thread `acquireBlocking -> copyMem -> push` (415-425); main thread `popBlocking -> detect -> release` (698-734). Slots allocated once in `newFrameQueue` (`framequeue.nim:48`). t_framequeue 6/6 OK (verifier), including "no new allocations" and "producer blocks". Live log: `max 1 in flight` / `max 10 in flight` with bound 30. reframe passes `maxQueueFrames: 30` |
| 7 | SC4: A 4K clip runs through engage/reframe without unbounded memory growth; peak memory is measured and reported | VERIFIED | `faces.nim:778` logs `Face detection: peak memory ...` (seen live). Orchestrator 26-16 measurements, 20 s vs 60 s: CUDA engage 1262->1270 MiB, reframe 1354->1361 MiB; CPU about 578->585 MiB (under 1.2% growth, limit 15%). Recorded in PERFORMANCE.md:349-358 |
| 8 | SC5: Windows behaviour is decided and documented | VERIFIED | README:112-161 (YuNet on ORT 1.30.1 on Windows; CUDA 12.8+/cuDNN 9 setup; DLLs copied beside honeyclip.exe; libfacedetection fallback); CLAUDE.md Windows Native Build steps 5-7; TROUBLESHOOTING:286 `CUDA unavailable` entry matches `backend.nim:109` |
| 9 | `--gpu` is on every face-pipeline command (engage, reframe, analyze, chapters, clips, broll) and reaches `faces()` | VERIFIED | Each `src/cmds/*.nim` parses `--gpu` with `parseGpuChoice` and passes `gpu = gpu` to `analyzeEngagement` (`engagement.nim:306` `fp.gpu = gpu`); reframe sets `gpu: gpu` in FaceAnalysisParams (`reframe.nim:214`). Help text lists it |
| 10 | CUDA works on this PC and matches the CPU provider (26-16) | VERIFIED | Verifier live `--gpu cuda` run (above). Orchestrator: t_cuda_parity 5/5, compare_backends PASS (0 mismatches), cli_gpu_smoke 0 failures with and without EXPECT_CUDA=1 |

**Score:** 9/10 truths verified

### Required Artifacts

| Artifact | Expected | Status | Details |
|----------|----------|--------|---------|
| `src/ml/backend.nim` | resolveBackend, GpuChoice, GpuHelpLine | VERIFIED | 132 lines, used by detector and all commands |
| `src/ml/framequeue.nim` | pool plus bounded ready queue | VERIFIED | 176 lines, allocShared0 once, used by faces.nim |
| `src/util/peakmem.nim` | peakMemoryBytes, formatMiB | VERIFIED | used at faces.nim:778 |
| `src/ml/modelcache.nim` | pinned plus SHA-256 model download | VERIFIED | called from `openFaceDetector` (ensureModel(YuNetSpec)) |
| `src/ml/yunet_decode.nim`, `src/ml/parity.nim` | decode/NMS, facesMatch | VERIFIED | used by yunet.nim and compare_faces.nim |
| `src/ml/onnx.nim` | dynamic ORT, CUDA_V2/CoreML providers | VERIFIED | 464 lines; live CUDA session works |
| `src/ml/yunet.nim`, `src/ml/detector.nim` | ORT detector plus fallback facade | VERIFIED | wired into faces() |
| `src/analyze/faces.nim` | decode thread, queue, detector, peak memory | VERIFIED | see truths 1, 6, 7 |
| `src/tracking/embeddings.nim` | ArcFace via loadModelWithProviders | ORPHANED | loader is correct, but no production caller after WR-11 |
| `honeyclip.nimble` (fetchort, copyOrtDlls, tests/ml loop) | build plumbing | VERIFIED | tests/ml loop at lines 206-224; DLLs ship beside exe (binary runs CUDA) |
| `tests/ml/*`, `tests/fixtures/yunet/*` | tracked tests and fixtures | VERIFIED | `git ls-files` lists all 19 files |
| `scripts/docker/*` | Linux CPU proof | VERIFIED (exists) | Not re-run (no Docker allowed); 26-13 SUMMARY reports 20/20 |
| README.md / PERFORMANCE.md / TROUBLESHOOTING.md / 26-HUMAN-UAT.md | docs | VERIFIED | see truth 8 |

### Key Link Verification

| From | To | Via | Status |
|------|----|-----|--------|
| faces() | openFaceDetector(params.gpu) | before cache lookup; logLines logged | WIRED |
| faces() | framequeue | acquireBlocking/push (decode thread), popBlocking/release (main) | WIRED |
| faces() | peakmem | final info line | WIRED |
| detector | resolveBackend plus ensureModel(YuNetSpec) | openFaceDetectorWith | WIRED |
| yunet | onnx.loadModelWithProviders | newYuNetDetector | WIRED |
| engage/analyze/chapters/clips/broll | analyzeEngagement(gpu = gpu) -> fp.gpu | parameter | WIRED |
| reframe | FaceAnalysisParams gpu, maxQueueFrames 30 | literal | WIRED |
| reframe | ArcFace embedder / lastBackendDecision | 26-12 key link | NOT_WIRED (removed by WR-11) |
| tracker.updateTracks | any command | - | NOT_WIRED (no caller, pre-existing) |
| cache key | detectorId | toCacheArgs(params, detectorId(det)) | WIRED |

### Data-Flow Trace (Level 4)

| Artifact | Data | Source | Real data | Status |
|----------|------|--------|-----------|--------|
| faces() result | rawFaces per frame | YuNet ORT session over pooled decoded frames | yes (10 frames / 10 s clip, faces found on CPU and CUDA) | FLOWING |
| peak memory line | peakMemoryBytes() | OS process counters | yes (186.6 MiB CPU, 871.6 MiB CUDA at 720p) | FLOWING |

### Behavioral Spot-Checks (run by the verifier)

| Behavior | Command | Result | Status |
|----------|---------|--------|--------|
| Frame queue bounded, no per-frame alloc | `nim c ... -r tests/ml/t_framequeue.nim` | 6/6 OK | PASS |
| Backend resolution matrix | `tests/ml/t_backend.nim` | 16/16 OK | PASS |
| Detector fallback chain, SC-2 identity | `tests/ml/t_detector.nim` | 25/25 OK | PASS |
| CUDA reframe on 720p (scratch copy) | `honeyclip reframe a.mp4 --gpu cuda --strategy largest-face` | `[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)`, 10 frames, bound 30, exit 0 | PASS |
| CPU reframe on 720p (scratch copy) | `... --gpu cpu` | `[gpu] backend: cpu (requested)`, 10 frames, exit 0 | PASS |
| Unknown --gpu rejected | `reframe a.mp4 --gpu bogus` | error with allowed list, exit 1 | PASS |
| `--help` lists --gpu | `reframe --help` | present | PASS |

Orchestrator evidence accepted without re-running (long runs): full regression (52 Nim files, 1110 tests, Python e2e suites OK), t_cuda_parity 5/5, compare_backends PASS, cli_gpu_smoke 0 failures, 4K peak-memory runs.

### Probe Execution

Step 7c: no `scripts/*/tests/probe-*.sh` probes are declared; skipped.

### Requirements Coverage

| Requirement | Description | Status | Evidence |
|-------------|-------------|--------|----------|
| GPU-01 | Face detection uses CUDA on Linux when available | SATISFIED (code) / NEEDS HUMAN (Linux GPU run) | Same ORT CUDA_V2 path proven on Windows CUDA; Linux proven for CPU fallback only (Docker). UAT section 3 |
| GPU-02 | Face detection uses Metal on macOS when available | NEEDS HUMAN | CoreML append path in onnx.nim, Apple Silicon gating in backend.nim; untested on hardware. UAT section 1 |
| GPU-03 | Automatic CPU fallback when GPU unavailable | SATISFIED | Truths 4 and 5 |
| MEM-01 | Frame buffer pooling for 4K+ | SATISFIED | Truth 6 |
| MEM-02 | Bounded decode queue prevents OOM | SATISFIED | Truths 6 and 7 |

No orphaned requirement IDs: all five are claimed by plans.

### Anti-Patterns Found

| File | Line | Pattern | Severity | Impact |
|------|------|---------|----------|--------|
| (phase-modified src/tests/scripts) | - | TBD/FIXME/XXX/TODO/HACK | - | none found (only `mktemp ...XXXXXX` template in run-linux-ml.sh, not a marker) |
| PERFORMANCE.md | 341 | Stale text: "CUDA is for result parity and ArcFace" | Info | ArcFace no longer runs in any command after WR-11 |
| src/cmds/reframe.nim | ~220 | `--arcface` accepted but has no effect | Warning | User-facing option is a no-op (documented) |

### Human Verification Required (outstanding UAT, not blocking)

These are in 26-HUMAN-UAT.md and need hardware this PC does not have. They do not block the goal, which is proven on Windows CUDA, Windows CPU and Linux CPU.

1. **CoreML on Apple Silicon** (GPU-02). Expected: `[gpu] backend: coreml`, compare_backends PASS.
2. **Intel Mac notice** (D-22). Expected: fetchort notice, libfacedetection fallback, `--gpu coreml` exits non-zero.
3. **Linux with NVIDIA** (GPU-01). Expected: `[gpu] backend: cuda` on Linux, parity PASS, peakmem PASS.

### Gaps Summary

Everything about detection and memory is achieved and was checked in the code and in live runs: YuNet runs through `loadModelWithProviders` on CUDA or CPU, logs the backend, and falls back automatically with identical results. Frames move through a pool allocated once, the queue is bounded by `maxQueueFrames`, and 4K peak memory is measured and flat.

The one gap is the "tracking" half of the goal. ArcFace embedding inference still loads through `loadModelWithProviders` (`embeddings.nim:44`), but after review fix WR-11 no command loads or runs it. The reason is that `FaceTracker.updateTracks` has never had a caller, so the 26-12 wiring loaded 261 MB that did nothing. That made three 26-12 truths false: reframe no longer loads ArcFace on the detector's backend, no longer logs it, and no longer downloads it with `--arcface auto`. Removing dead loading was a sound engineering decision, but the goal as written ("detection and tracking run ONNX inference") is not met, and no later milestone phase covers it (Phase 26 is the last one in v2.0).

**This looks intentional.** To accept the deviation, add this to the frontmatter and re-run verification:

```yaml
overrides:
  - must_have: "Face tracking runs ONNX (ArcFace embedding) inference through the GPU provider loader in a shipped command"
    reason: "Tracking re-identification (FaceTracker.updateTracks) was never wired into any command; loading ArcFace in reframe only cost a 261 MB download and GPU memory with no effect (review WR-11). The embedder loader itself uses loadModelWithProviders with the detector's backend and is unit-tested; wiring re-identification is future work."
    accepted_by: "<name>"
    accepted_at: "<ISO timestamp>"
```

The alternative is a gap-closure plan that calls `updateTracks` in the reframe loop with the embedder on `lastBackendDecision().backend`, then restores the ArcFace backend log and the `--arcface auto` download.

---

_Verified: 2026-12-15T11:58:00Z_
_Verifier: Claude (gsd-verifier)_
