---
phase: 29-arcface-re-id-wiring
plan: 04
subsystem: tracking
tags: [arcface, onnx, cuda-fallback, re-id]
requires: [29-03]
provides:
  - ReidEmbedder with CPU fallback (open, warm-up, run) and loud IoU-only disable
  - EmbedSessionFactory / EmbedRunFn seams, EmbedMargin
  - margin-expanded bilinear square crop (D-09)
key-files:
  created: [src/tracking/reid_embed.nim]
  modified: [src/tracking/embeddings.nim, tests/ml/t_embedder.nim, tests/unit.nim]
requirements-completed: [TRACK-03]
duration: n/a
completed: 2026-12-15
---

# Phase 29 Plan 04: ArcFace embedder fail-safe Summary

Embedding failures now raise EmbeddingError, the crop is a 1.3x square bilinear sample, and ReidEmbedder falls back GPU -> CPU -> loud IoU-only with exact-text notices.

## Commits
- 94448600 feat(29-04): embedder seams, OrtError surfacing, margin-square bilinear crop
- b4e537d8 feat(29-04): ReidEmbedder with CPU fallback on open and run

## Results
- t_embedder: rc=0 ok=22 failed=0 (with and without HONEYCLIP_ARCFACE_MODEL; also with -d:embedFaultInject and CUDA env). 9 new fallback tests, 4 new preprocess tests.
- Real model, CUDA: cpu-vs-cuda similarity 1.0 (printed "1.0"); CPU same-crop similarity > 0.99 passes. Old-crop numbers were not recorded (the check only asserts thresholds).
- t_reid_tracker 20 OK; tests/unit 447 OK, 0 failed.
- Embedder now uses detector.sharedOrtEnv (own env removed); compiled cleanly, tests green.

## Deviations
1. [Rule 1 - conflict] Two existing tests asserted corner pixels of a full-image box (t_embedder "preprocess emits raw RGB without normalization", tests/unit.nim "preprocessFace normalization range"). With the mandated margin and zero padding (D-09) those corners are padding by design. The tests keep their intent (raw 0..255, channel order, no normalization) but now sample the centre / interior block. Not a threshold weakening, but flagged for review.
2. Bilinear output is clamped to 0..255 (float rounding gave 255.00002 in the range golden test).

## Notes
- The fault hook (HONEYCLIP_EMBED_FAULT open|run|warmup|cpu) exists only under `when defined(embedFaultInject)`; it was compile-checked, not exercised against a real GPU (29-08).
- No stubs; no new network surface.

## Self-Check: PASSED
