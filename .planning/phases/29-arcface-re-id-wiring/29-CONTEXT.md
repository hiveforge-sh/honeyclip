# Phase 29: ArcFace Re-ID Wiring - Context

**Gathered:** 2026-12-16
**Status:** Ready for planning
**Source:** 29-RESEARCH.md open questions, answered by the user

<domain>
## Phase Boundary

`reframe --arcface` keeps a speaker on the same track ID across cuts and occlusions, cheaply, with safe fallbacks, and reframe crops land on the speaker on any source resolution. Requirements TRACK-01..TRACK-06.

Out of scope: landmark-aligned ArcFace crops, track-following for plain `reframe` without `--arcface`, engage/batch changes beyond what the shared `faces()` cache change forces.
</domain>

<decisions>
## Implementation Decisions

- **D-01 (TRACK-05 first):** The 480p detection-space bug is confirmed by research (reframe.nim uses 480-high boxes against source dimensions). The first plan fixes it with a pure `detectionToSource` helper and a shared `DetectHeight` constant, leaves the `faces()` output space unchanged, and adds unit tests plus a 1080p/4K E2E.
- **D-02 (track-follow scope):** The IoU tracker, ArcFace re-ID and follow-the-track crop selection run only when `--arcface` is given. Plain `reframe` keeps today's largest-face behaviour.
- **D-03 (embedder GPU failure):** If the ArcFace embedder fails on the GPU (open or run), it falls back to CPU embedding with the `[gpu-fallback]` notice, even under explicit `--gpu cuda`. Explicit `--gpu cuda` stays fatal for the face detector only, as today. If CPU embedding also fails, say so loudly and continue IoU-only; never disable re-ID silently.
- **D-04 (model fallback):** The ArcFace model is resolved only when `--arcface` is given. Missing model, failed download, checksum mismatch or load failure: one notice, IoU-only tracking, exit 0. The 261 MB model is downloaded only with explicit opt-in (the existing `auto` path), with a size notice first.
- **D-05 (cost budget):** The <=30% budget is measured on steady-state `faces()` wall-clock time (ArcFace vs IoU-only, median of 3 after warm-up, cache bypassed). Model load/hash time is reported separately and excluded. Only new, unmatched, ambiguous and scene-cut detections are embedded; small faces are skipped and embeds per sample are capped.
- **D-06 (tracks found):** "Tracks found" counts tracks confirmed over `minHits` samples; the raw count may be printed at info level. Report line: `Tracks: N found, M re-identifications (ArcFace on <backend>)`; derivable from cached track data on a cache hit.
- **D-07 (gallery):** Lost tracks that have embeddings stay re-identifiable for the whole run, capped at 16. Re-ID matching is a separate appearance stage (cosine with a margin, one-to-one, no IoU gate) after the unchanged IoU stage. `maxAge` is expressed in samples, not 30 fps frames.
- **D-08 (cache):** Bump the face-cache version; store `trackId` and `reid` per detection; include tracking mode and model identity in the cache key only when tracking is on.
- **D-09 (alignment):** Landmark alignment is deferred. Use a margin-expanded square crop with bilinear sampling from the detection slot.
- **D-10 (fixture):** Synthesize a two-speaker fixture in the test-media build script from the existing astronaut image plus a second SHA-pinned public-domain portrait, with a cut, swapped positions, an occlusion and a close-up; ground truth by construction. Record the portrait's source URL and licence in the plan/summary for the user to check. ArcFace must give fewer ID switches than IoU-only, and IoU-only must switch at least twice so the test is not vacuous. A mock-embedding tracker unit test covers the logic without ONNX.

### Claude's Discretion
Cosine threshold and margin (start 0.5 / 0.05, tune on the fixture and record), small-face size cutoff, per-sample embed cap, exact notice wording, internal module layout.
</decisions>

<canonical_refs>
## Canonical References

- `.planning/phases/29-arcface-re-id-wiring/29-RESEARCH.md` - code map, TRACK-05 evidence, tracker design, validation architecture
- `.planning/phases/28-batch-gpu-control/28-CONTEXT.md` - GPU backend conventions, `[gpu-failure]`/`[gpu-fallback]` markers, `recovered` semantics
- `.planning/REQUIREMENTS.md` TRACK-01..06, `.planning/ROADMAP.md` Phase 29
</canonical_refs>

<deferred>
## Deferred Ideas

- Landmark-aligned ArcFace crops (needs YuNet landmark decoding).
- Track-following for plain `reframe` without `--arcface`.
</deferred>
</content>
</invoke>
<invoke name="mcp__ccd_turn__update_plan">
<parameter name="advance">true