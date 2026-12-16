---
phase: 29-arcface-re-id-wiring
fixed_at: 2026-12-15T22:40:00Z
review_path: .planning/phases/29-arcface-re-id-wiring/29-REVIEW.md
iteration: 1
findings_in_scope: 8
fixed: 8
skipped: 0
status: all_fixed
---

# Phase 29: Code Review Fix Report

**Fixed at:** 2026-12-15
**Source review:** .planning/phases/29-arcface-re-id-wiring/29-REVIEW.md
**Iteration:** 1

**Summary:**
- Findings in scope: 8 (CR-01, WR-01..WR-04, IN-02, IN-03, IN-05)
- Fixed: 8
- Skipped: 0 (IN-01 and IN-04 were out of scope by request and are not trivial; see the end)

Every finding was checked against the code before fixing; all were accurate.
Work was done in the main checkout on master (build/ holds the prebuilt
libraries), one commit per finding.

## Fixed Issues

### CR-01: A degraded (IoU-only) ArcFace run is cached under the ArcFace key and replayed silently

**Files modified:** `src/analyze/faces.nim`, `tests/ml/t_facecache.nim`, `tests/test_reframe.py`
**Commit:** 1bfbaa0a
**Applied fix:** new pure `trackingCacheable(track, embOpened, embDisabled)`.
faces() skips the cache write when `track == tmArcface` and the embedder was
never opened, failed to open, or was disabled part-way (info line: "results not
cached (the next run retries ArcFace)"). GPU->CPU recovery is still cached (it is
real ArcFace). Chose skip over writing under the IoU key, because a
disabled-part-way run is a mix of both and belongs to neither key.
Tests: a unit test of the decision table; an integration test that runs
faces() on the SAME clip copy with the SAME model id three times: broken model
(not cached, disabled), broken again (not from cache, embedder retried),
then the real model (not from cache, backend cpu), then once more (from cache).
Python E2E `test_degraded_arcface_not_cached`: two junk-model reframe runs both
print the CPU-failure notice once and neither says "from cache".

### WR-01: `reidCount` over-counts: every cut re-embeds and "re-identifies" a track that never moved

**Files modified:** `src/tracking/tracker.nim`, `tests/ml/t_reid_tracker.nim`
**Commit:** 65848f03
**Applied fix:** a stage-2 live-track match counts as a re-ID only when the
track was missed (`timeSinceUpdate > 0`) or the held IoU match (cut, or a
contested ambiguous match) differs from the appearance match (no held match =
IoU would have started a new track). Lost-gallery revivals still always count.
New tests: one speaker with five cuts -> 0 re-IDs (was 5); swapped positions on
a cut -> 2 re-IDs. Assertion changed to the corrected semantics: "cut samples
embed every face" now expects `reid = false` and `reidCount == 0` (same faces,
same places). The real fixture count did NOT change: face2speakers_28s still
gives 6 re-IDs, 0 switches, 0 false merges on CPU and CUDA (every one of its 6
is a real identity change: swaps, moves and a revival), so no recorded number
needed updating.
Status: fixed (logic change; covered by the new tests and the unchanged
fixture result).

### WR-02: Cache key omits tracker behaviour that is not in `reidConfigTag`

**Files modified:** `src/tracking/tracker.nim`, `src/analyze/faces.nim`, `tests/ml/t_reid_tracker.nim`, `tests/ml/t_facecache.nim`
**Commit:** b8c79786
**Applied fix:** `reidConfigTag` now includes every ReidConfig field (threshold,
margin, maxAge, gallery cap, minHits, ambigFloor, iouThreshold, updateIou,
exemplars, minEmbedHeight / maxEmbedsPerSample / minEmbedConfidence) plus
`EmbedMargin` and `ArcFaceRawInput`, prefixed with a `ReidAlgoVersion`
constant. The tracking key adds `CutScoreAlgo` ("c1-64x36", built from
ThumbW/ThumbH) next to the cut threshold. Tag now
`r3:0.40:0.05:10:16:h3:a0.10:i0.50:u0.70:x5:e40/4/0.50:m0.15:raw`
(r2 in this commit, bumped to r3 by WR-04, which changes matching). Test:
each of the 12 fields, mutated alone, changes the tag; the key carries the tag
and the cut algorithm.

### WR-03: The model-size notice is `info`, so `-q` downloads 261 MB with no notice

**Files modified:** `src/cmds/reframe.nim`, `tests/test_reframe.py`
**Commit:** c40890b7
**Applied fix:** for `--arcface auto` (no env override) reframe first asks
`ensureModel(ArcFaceSpec, allowDownload = false)`, which is the model cache's
own verdict (size + SHA-256; a corrupt copy is removed). A verified copy is used
directly; otherwise the notice goes straight to stderr (`stderr.writeLine`,
not `info`) and then the download runs. Cost: the cached path still hashes the
261 MB file exactly once per run, the same single hash `resolveArcfaceModel`
already did inside `ensureModel`, so there is no extra hashing on plain runs.
New E2E: a same-size (261036388 bytes) corrupt cached file now gets the notice
on stderr, is removed, and the run falls back to IoU-only (dead loopback URL).
Note: the reframe CLI has no `-q` option today, so quiet cannot currently be
set for reframe; the notice is unconditional anyway.

### WR-04: Tracks whose first detection was not embedded never get an appearance

**Files modified:** `src/tracking/types.nim`, `src/tracking/tracker.nim`, `tests/ml/t_reid_tracker.nim`, `tests/ml/faces_harness.nim`
**Commit:** d12ee205
**Applied fix:** new `erNoAppearance` reason: an unambiguous IoU match on a track
with no appearance, whose detection passes the size and confidence gates, gets
one late embed (at most once per track, `Track.lateEmbedTried`). These embeds
sort after all other reasons, use only spare per-sample cap, are never counted
in skippedSmall/capSkipped, are counted in `noAppearanceEmbeds` (also in the
harness JSON), and their embedding seeds the appearance. D-05 gating is
otherwise unchanged. Tests: low-confidence birth -> one late embed -> enters the
lost gallery when retired -> re-identified at a new position; a small face is
never late-embedded. The "empty embedder" test now expects 6 empty embeds
(2 at birth + one late attempt per track + 2 on the cut) instead of 4.
Fixture: embedCalls unchanged at 8 (all its faces are embedded at birth).
Budget rerun right after this fix: worst case 28.7% (CPU, two speakers), PASS.

### IN-02: Magic 480 duplicated

**Files modified:** `src/ml/facedetect.nim`, `src/reframe/crop.nim`, `src/analyze/faces.nim`, `tests/ml/t_reframe_follow.nim`
**Commit:** 710604ed
**Applied fix:** `DetectHeight` is defined once in `ml/facedetect` (already imported
by both faces.nim and crop.nim); crop re-exports it; `defaultFaceParams` uses
`DetectHeight.int32`. Test pins `defaultFaceParams().targetHeight == DetectHeight`.

### IN-03: Footgun: `cutScoreThreshold == 0.0` makes every sample a cut

**Files modified:** `src/analyze/faces.nim`, `src/reframe/follow.nim`, `tests/ml/t_facecache.nim`
**Commit:** f183f155
**Applied fix:** `effectiveCutThreshold(params)` maps a threshold <= 0 to
`DefaultCutScore`; faces() uses it for the cut test and the cache key (so 0.0
and 10.5 share a key, matching identical behaviour). applyTracking's doc comment
corrected. Test covers 0, negative, explicit and key equality.

### IN-05: One fallback event produces two notices

**Files modified:** `src/cmds/reframe.nim`, `tests/test_reframe.py`
**Commit:** c1defb2b
**Applied fix:** the accelerator->CPU notice is printed once, as the
`[gpu-fallback]` marker line on stderr carrying the embedder's own text (still
matched by batch's marker check, visible under quiet); no `Warning!` copy. The
CPU failure keeps its own single stderr line. Real run with a junk model and
`--gpu auto`:
```
[gpu-fallback] ArcFace: CUDA session failed (... Protobuf parsing failed.); embedding on CPU
ArcFace: embedding failed on CPU (... Protobuf parsing failed.); continuing with IoU-only tracking
```
`test_bad_model_file_gpu_auto` now asserts at most one "embedding on CPU" line and
that it is the marker line.

## Not fixed (out of scope by request)

- IN-01 (x scale from srcH/480 instead of srcW/scaledW): harmless for centring
  (about 2 px at 1080p); needs a new parameter through the crop path. Left.
- IN-04 (unused `iouThreshold`/`embeddingThreshold`, int16 trackId clamp): the
  id overflow fix needs a cache format change; removing the fields touches
  tests and the legacy entry. Not trivial. Left.

## Verification

Environment: CUDA v12.9, HONEYCLIP_CUDA_DIR (cuDNN 9), HONEYCLIP_ORT_DIR=build/lib/ort,
real model from the cache dir (never downloaded). honeyclip.exe rebuilt with
`nimble make` (22:09) after the last src change; build/faces_harness.exe rebuilt
(22:21) before the budget and fault runs.

```
tests/ml/t_reid_tracker.nim: RUN_NIM_TEST: rc=0 ok=25 failed=0
tests/ml/t_embedder.nim: RUN_NIM_TEST: rc=0 ok=22 failed=0
tests/ml/t_facecache.nim: RUN_NIM_TEST: rc=0 ok=19 failed=0
tests/ml/t_framequeue.nim: RUN_NIM_TEST: rc=0 ok=7 failed=0
tests/ml/t_reframe_follow.nim: RUN_NIM_TEST: rc=0 ok=10 failed=0
tests/ml/t_reid_score.nim: RUN_NIM_TEST: rc=0 ok=9 failed=0
tests/ml/t_reid_fixture.nim: RUN_NIM_TEST: rc=0 ok=2 failed=0
RESULT gpu=cpu iou_switches=6 arcface_switches=0 arcface_reids=6 arcface_falseMerges=0
tests/unit.nim: RUN_NIM_TEST: rc=0 ok=447 failed=0
t_reid_fixture (cuda): RUN_NIM_TEST: rc=0 ok=2 failed=0
RESULT gpu=cuda iou_switches=6 arcface_switches=0 arcface_reids=6 arcface_falseMerges=0
python tests/test_reframe.py: Ran 13 tests ... OK
```

Budget (`bash tests/ml/reid_budget.sh`, final code):

| clip | gpu | iou ms | arcface ms | overhead % | model_open ms (iou/arc) | embedCalls | samples | cutSamples | capSkipped | skippedSmall | backend | verdict |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| face720_10s.mp4 | cpu | 1077 | 1146 | 6.4 | 0 / 608 | 1 | 10 | 0 | 0 | 0 | cpu | PASS |
| face720_10s.mp4 | cuda | 1348 | 1289 | -4.4 | 0 / 805 | 1 | 10 | 0 | 0 | 0 | cuda | PASS |
| face2speakers_28s.mp4 | cpu | 2028 | 2543 | 25.4 | 0 / 598 | 8 | 28 | 3 | 0 | 0 | cpu | PASS |
| face2speakers_28s.mp4 | cuda | 2063 | 2104 | 2.0 | 0 / 827 | 8 | 28 | 3 | 0 | 0 | cuda | PASS |

`REID_BUDGET: PASS (bar 30%)`

Fault (`bash tests/ml/reid_fault.sh`; build/faces_harness_fault.exe removed by its EXIT trap):

```
reference: IoU-only switches=6, CPU ArcFace switches=0
case unforced: rc=0 ok switches=0 reids=6 backend=cuda recovered=False disabled=False
case open: rc=0 ok switches=0 reids=6 backend=cpu recovered=True disabled=False
case warmup: rc=0 ok switches=0 reids=6 backend=cpu recovered=True disabled=False
case run: rc=0 ok switches=0 reids=6 backend=cpu recovered=True disabled=False
case cpu: rc=0 ok switches=6 reids=0 backend= recovered=True disabled=True
REID_FAULT: PASS
```

---

_Fixed: 2026-12-15_
_Fixer: Claude (gsd-code-fixer)_
_Iteration: 1_
