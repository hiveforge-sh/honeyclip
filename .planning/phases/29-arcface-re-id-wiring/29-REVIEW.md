---
phase: 29-arcface-re-id-wiring
reviewed: 2026-12-15T00:00:00Z
depth: standard
files_reviewed: 14
files_reviewed_list:
  - src/analyze/faces.nim
  - src/cmds/reframe.nim
  - src/facecache.nim
  - src/ml/framequeue.nim
  - src/reframe/crop.nim
  - src/reframe/follow.nim
  - src/tracking/assignment.nim
  - src/tracking/embeddings.nim
  - src/tracking/reid_embed.nim
  - src/tracking/tracker.nim
  - src/tracking/types.nim
  - tests/ml/reid_budget.sh
  - tests/ml/reid_fault.sh
  - tests/test_reframe.py
findings:
  critical: 1
  warning: 4
  info: 5
  total: 10
status: issues_found
---

# Phase 29: Code Review Report

**Reviewed:** 2026-12-15
**Depth:** standard (read-only; nothing compiled or run)
**Status:** issues_found

## Summary

The coordinate mapping (`detectionToSource`, `cropOriginFor`), the one-to-one
appearance assignment, the gallery cap, the sample-based ageing, the embed gating,
the embedder fallback chain and the fault hook (fully behind
`when defined(embedFaultInject)`, no config sets it) all hold up. The main defect is
in the cache: a degraded ArcFace run is stored under the ArcFace key and then served
as if it were a real ArcFace result. There is also an inflated re-identification
counter on scene cuts.

## Critical Issues

### CR-01: A degraded (IoU-only) ArcFace run is cached under the ArcFace key and replayed silently

**File:** `src/analyze/faces.nim:961-970` (key built at `:626-637`, hit path at `:736-751`), `src/cmds/reframe.nim:~493`
**Issue:** `cacheArgs` for `tmArcface` includes `arcfaceId`, but the write at line 970
runs even when the embedder ended up `disabled` (open or warm-up failed on CPU, or a
run-time CPU failure disabled it part-way). The stored track ids are then IoU-only or
a mix. Nothing in the key, or in the cache file, records that.

Scenario: run `reframe --arcface auto` once while the ORT CPU session fails (OOM, a
locked model file, a transient DLL problem). The run prints the loud IoU-only notice
and caches the tracks. The user fixes the problem and reruns. The cache hits on the
unchanged `sha:<16>` id, no embedder is opened, no notice is printed, and the report
says `Tracks: N found, 0 re-identifications (ArcFace, from cache)`. Re-ID is silently
off for as long as the clip's mtime is unchanged. This breaks D-03's "never disable
re-ID silently". It also invalidates the `reid_fault.sh` cpu case: the harness avoids
this only because it copies the clip to a fresh temp dir on every run.

**Fix:** skip the cache write when tracking degraded.
```nim
  if tracking and params.track == tmArcface and
     (not embOpened or emb.disabled):
    warning "ArcFace re-ID was unavailable; results not cached"
    return
```
Also skip it when `embOpened` is false even though `track == tmArcface` was requested.
Alternatively fold "degraded" into the key, but then every transient failure still
leaves a stale file behind.

## Warnings

### WR-01: `reidCount` over-counts: every cut re-embeds and "re-identifies" a track that never moved

**File:** `src/tracking/tracker.nim:277` (also `:197-198`, `:190-191`)
**Issue:** on a cut, stage-1 matches are held and `trackTaken` is not set, so the held
track is itself a stage-2 candidate. When the same face is matched back to the same
track, `reidFlag[d] = cut or ...` is true, so `reidCount` and the cached `reid` bit
are set although the identity never changed.

Scenario: a one-speaker video with 20 hard cuts (the face stays near the same spot)
reports `20 re-identifications`. The count is the TRACK-06 headline number, and the
fixture assertions only look at switches, so the inflation would not be caught.

**Fix:** flag a re-ID only when the identity was not held by IoU:
```nim
reidFlag[d] = t.state.tracks[c.idx].timeSinceUpdate > 0 or
              (cut and heldTrack[d] != c.idx)
```

### WR-02: Cache key omits tracker behaviour that is not in `reidConfigTag`

**File:** `src/tracking/tracker.nim:56-60`, `src/tracking/embeddings.nim:32-35`, `src/analyze/faces.nim:626-637`
**Issue:** the tag covers threshold, margin, maxAge and gallery cap only. `minHits`,
`ambigFloor`, `exemplars`, `minEmbedHeight`, `maxEmbedsPerSample`, `minEmbedConfidence`,
`EmbedMargin`, `ArcFaceRawInput` and the native cut-score algorithm (thumb size, MAFD
formula) change the track ids but not the key. Retuning any of them serves stale ids
for an unchanged clip and model.
**Fix:** hash every `ReidConfig` field plus `EmbedMargin`/`ArcFaceRawInput` into the
tag, or bump a `reidAlgoVersion` constant (`"r2:"`) whenever any of these change.

### WR-03: The model-size notice is `info`, so `-q` downloads 261 MB with no notice

**File:** `src/cmds/reframe.nim:236-243`
**Issue:** D-04 requires a size notice before the download. `info` is suppressed when
`quiet` is set (`src/log.nim:153`). The download is explicitly opted into, but the
notice is still skipped under `-q`. The `have` check compares file size only. A
same-size but corrupt cached file therefore also downloads with no notice.
**Fix:** write the notice to stderr unconditionally (as the CPU-failure notice
already is), and use `ensureModel`'s own cache verdict for `have` instead of
re-deriving it from the size.

### WR-04: Tracks whose first detection was not embedded never get an appearance

**File:** `src/tracking/tracker.nim:208-214, 347, 359`
**Issue:** a new track created from a face below `minEmbedHeight` (40 px in the
480-high frame), below confidence 0.5, or past `maxEmbedsPerSample` has no
`appearance`. Later samples match it by IoU (`erNone`), so it is never embedded
unless a cut or an ambiguity happens to occur. When it is retired it is dropped
instead of going to `lost` (line 359), so that speaker can never be re-identified,
even after growing into a large, clear face.
**Fix:** also embed matched tracks that have `appearance.len == 0` when the
detection passes the size and confidence gates (a new `erNoAppearance` reason, still
counted in the stats).

## Info

### IN-01: Horizontal scale factor assumes exactly `srcH/detH`

**File:** `src/reframe/crop.nim:233-239`
**Issue:** `scale=-1:480` rounds the width, so the true x factor is
`srcW / scaledW`, not `srcH / 480`. The error is up to about 0.1 percent of x
(about 2 px at 1080p) and is harmless for crop centring. It would matter if
`detectionToSource` is later used for box edges.
**Fix:** take `detW` as an optional parameter and use `srcW / detW` for x.

### IN-02: Magic 480 duplicated

**File:** `src/analyze/faces.nim:696` (`defaultFaceParams`) versus `src/reframe/crop.nim:213` (`DetectHeight`)
**Issue:** the default and the constant are separate literals. The next engage or
batch caller can diverge from the value reframe converts with.
**Fix:** define `DetectHeight` once in a shared module and use it in both places.

### IN-03: Footgun: `cutScoreThreshold == 0.0` makes every sample a cut

**File:** `src/analyze/faces.nim:896-899`, `src/reframe/follow.nim:48-54`
**Issue:** `slotCutScore >= params.cutScoreThreshold` is always true at 0.0, which is
the zero value of a hand-built `FaceAnalysisParams(...)` literal such as reframe's.
`applyTracking` guards against it, but only if callers use it.
**Fix:** treat `<= 0.0` as "no cut detection" in faces(), or assert in faces() that
`track != tmOff` implies a positive threshold.

### IN-04: Dead and clamped fields

**File:** `src/tracking/tracker.nim:21, 37-39`; `src/analyze/faces.nim:648`
**Issue:** `ReidConfig.iouThreshold` is never read (the 0.5 gate is hard-coded in
`computeCostMatrix`). The legacy `embeddingThreshold` field is unused. `trackId` is
clamped to `int16.high`, which would silently merge distinct tracks past 32767 ids.
**Fix:** remove the unused fields, or wire `iouThreshold` into the cost matrix.
Store the track id as `int32` in cache v2 or fail loudly on overflow.

### IN-05: One fallback event produces two notices

**File:** `src/cmds/reframe.nim:~250-268`
**Issue:** an accelerator failure prints both the `warning` "session failed ...
embedding on CPU" and the `[gpu-fallback]` stderr line. This is probably intended.
If "one notice" in D-03/D-04 is meant literally, it is two lines, and the
`warning` copy disappears under `-q`.
**Fix:** decide which one is canonical, or document that two lines are expected.

---

_Reviewed: 2026-12-15_
_Reviewer: Claude (gsd-code-reviewer)_
_Depth: standard_
