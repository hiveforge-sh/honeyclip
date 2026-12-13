---
phase: 26-gpu-and-memory-wiring
plan: 12
subsystem: ml
tags: [arcface, embeddings, providers, model-download]
requires: [26-04, 26-07, 26-08, 26-11]
provides: [initEmbedder(modelPath, backend), resolveArcfaceModel, ArcFaceRawInput, newTracker(backend), FaceTracker.embedderError]
key-files:
  modified: [src/tracking/embeddings.nim, src/tracking/tracker.nim, src/cmds/reframe.nim]
  created: [tests/ml/t_embedder.nim]
requirements: [GPU-01, GPU-02, GPU-03]
---

# Phase 26 Plan 12: ArcFace via the provider loader Summary

ArcFace loads through `loadModelWithProviders` on the backend the face detector resolved, with a download that only starts on an explicit `reframe --arcface auto`.

## IMPORTANT FOR THE VERIFIER: ArcFace embeddings are still not consumed

ArcFace sessions now load through the GPU provider loader and reframe logs the backend. **The embeddings are still not used by reframe's crop logic.** `FaceTracker.updateTracks` has no production caller, so no `extractEmbedding` call runs during `reframe`. This plan covers model loading only (D-02), which is the scope the plan set. Do not read "ArcFace: loaded on cuda" as meaning ArcFace inference accelerates reframe.

## What changed
- `embeddings.nim`: `initEmbedder(modelPath, backend = CPU)` uses `loadModelWithProviders`. `OrtError` (including `OrtProviderError`) becomes `EmbeddingError("Failed to load ArcFace model on <backend>: ...")`. The garavv pointer is gone. The missing-model text now points at `--arcface auto`, the pinned onnx/models URL and `HONEYCLIP_ARCFACE_MODEL`.
- `ArcFaceRawInput* = true`: preprocessing feeds raw 0..255 RGB, since the pinned graph normalizes internally (Pitfall 7). The normalized branch is kept for `false`. Not verified against the real model (see below).
- `resolveArcfaceModel(arg, download)`: `""` gives nothing and no network; `"auto"` calls `ensureModel(ArcFaceSpec, allowDownload = true, download)`; any other value is a user path, or the error "ArcFace model not found: <arg>".
- `tracker.nim`: `newTracker(..., backend)`, and a new `embedderError` field. Load failures still fall back to IoU-only.
- `reframe.nim`: `--arcface auto|PATH`. It prints a download notice only when `auto` is requested and the model is not cached. The backend comes from `lastBackendDecision()` (CPU when the detector isn't on ONNX). It logs `ArcFace: loaded on <backend>` or `ArcFace disabled: <reason>`. `--no-faces` never resolves or downloads.

## Commits
- 65eef3dd test(26-12): failing tests (RED)
- be933345 feat(26-12): ArcFace via provider loader with explicit download (GREEN)
- reframe.nim commit: see git log (`feat(26-12): reframe --arcface auto|PATH ...`)

## Verification
- `tests/ml/t_embedder.nim` (`-d:enable_ort -d:enable_ml`): all 10 `[OK]`, 0 failures. The CUDA test ran its real branch, so `EmbeddingError` is raised without CUDA. The real-model similarity test printed `SKIP: real ArcFace model (set HONEYCLIP_ARCFACE_MODEL)`.
- `nimble make` succeeded (honeyclip.exe 115 MB). With the YuNet fixture as the ArcFace stand-in, `reframe --gpu cpu --arcface auto` printed `[gpu] backend: cpu (requested)` and `ArcFace: loaded on cpu`. `--arcface C:/nope.onnx` printed `ArcFace disabled: ArcFace model not found: C:/nope.onnx` and exited 0.
- tests/unit.nim was not rerun. `newTracker`'s signature change is backward compatible (new defaulted parameter at the end).

## Deviations
- The models dir held 1 file after the CLI run. That was the YuNet detector model (the detector's own first-use download, D-05) because HONEYCLIP_FACE_MODEL was not set. ArcFace itself was never downloaded; the 261 MB model was not fetched.
- The three source files had CRLF in the working tree. I normalized them to LF to apply edits. The repo stores LF, so the diff is clean.
- Real-model checks (cosine > 0.99, the `ArcFaceRawInput` value, and the output name `fc1`) are deferred to the 26-16 checkpoint with the user present.

## Self-Check: PASSED
