## Mock-embedding tests for the two-stage re-ID tracker (Phase 29, plan 03).
## No ONNX and no pixels: the embed function is a closure over a script.
import std/[unittest, tables, math]
import tracking/[types, tracker, assignment]
import ml/facedetect
import ../fixtures/mock_embeddings
import ./reid_score

var px: uint8 = 0
proc view(): BgrView =
  BgrView(data: addr px, stride: 853 * 3, width: 853, height: 480)

proc box(x, y: int, w = 120, h = 120, conf = 0.9): FaceRect =
  FaceRect(x: x, y: y, width: w, height: h, confidence: conf, angle: 0)

proc dot(a, b: seq[float32]): float =
  for i in 0 ..< a.len: result += float(a[i]) * float(b[i])

proc unit(a: seq[float32]): seq[float32] =
  let n = sqrt(dot(a, a))
  result = newSeq[float32](a.len)
  for i in 0 ..< a.len: result[i] = float32(float(a[i]) / n)

proc orthTo(v: seq[float32], bases: seq[seq[float32]]): seq[float32] =
  ## unit vector from v made orthogonal to all (orthonormal) bases
  var r = v
  for b in bases:
    let p = dot(r, b)
    for i in 0 ..< r.len: r[i] = float32(float(r[i]) - p * float(b[i]))
  unit(r)

proc blend(d, o: seq[float32], s: float): seq[float32] =
  ## unit vector with exact cosine s to d (o must be orthonormal to d)
  let beta = sqrt(1.0 - s * s)
  result = newSeq[float32](d.len)
  for i in 0 ..< d.len: result[i] = float32(s * float(d[i]) + beta * float(o[i]))

type Step = tuple[dets: seq[(string, FaceRect)], cut: bool]

proc rep(n: int, dets: seq[(string, FaceRect)], cut = false): seq[Step] =
  for i in 0 ..< n:
    result.add (dets: dets, cut: cut and i == 0)

proc scenario(): seq[Step] =
  let sz = 120
  result.add rep(10, @[("A", box(40, 180, sz, sz)), ("B", box(600, 180, sz, sz))])
  result.add rep(10, @[("A", box(600, 180, sz, sz)), ("B", box(40, 180, sz, sz))], cut = true)
  result.add rep(12, @[("B", box(40, 180, sz, sz))])
  result.add rep(8, @[("A", box(320, 180, sz, sz)), ("B", box(40, 180, sz, sz))])
  result.add rep(6, @[("B", box(250, 40, 300, 300))], cut = true)
  result.add rep(6, @[("A", box(40, 180, sz, sz)), ("B", box(600, 180, sz, sz))], cut = true)

# Shared mock state: identity lookup by box position for the current sample.
var curDets: seq[(string, FaceRect)]
var curSample = 0
let embA = mockEmbeddingSequence(1, 8, 0.005)
let embB = mockEmbeddingSequence(2, 8, 0.005)
let scriptEmbed: EmbedFn = proc (v: BgrView, b: FaceRect): seq[float32] =
  for (id, r) in curDets:
    if r.x == b.x and r.y == b.y and r.width == b.width:
      return (if id == "A": embA[curSample mod 8] else: embB[curSample mod 8])
  @[]

proc runScenario(embedOn: bool, t: var FaceTracker
                ): tuple[score: ReidScore, results: seq[seq[TrackResult]]] =
  let steps = scenario()
  var obs: seq[Obs]
  for i, st in steps:
    curDets = st.dets
    curSample = i
    var bs: seq[FaceRect]
    for d in st.dets: bs.add d[1]
    let r = t.update(bs, view(), st.cut)
    result.results.add r
    for j, d in st.dets:
      obs.add (t: float(i), gt: d[0], track: r[j].trackId)
  result.score = scoreObservations(obs)

# Table-keyed embedder for the small tests.
var embByX = initTable[int, seq[float32]]()
let tableEmbed: EmbedFn = proc (v: BgrView, b: FaceRect): seq[float32] =
  embByX.getOrDefault(b.x, @[])

proc step(t: var FaceTracker, dets: seq[FaceRect], cut = false): seq[TrackResult] =
  t.update(dets, view(), cut)

proc empties(t: var FaceTracker, n: int) =
  for i in 0 ..< n: discard t.step(@[])

suite "re-ID tracker: scripted scenario":
  test "embeddings beat IoU-only; IoU-only switches at least twice":
    var off = newReidTracker(defaultReidConfig(), nil)
    var on = newReidTracker(defaultReidConfig(), scriptEmbed)
    let rOff = runScenario(false, off)
    let rOn = runScenario(true, on)
    let sOn = trackStats(on)
    echo "SCENARIO switches off=", rOff.score.switches, " on=", rOn.score.switches,
         " reid=", sOn.reidCount, " embedCalls=", sOn.embedCalls,
         " created=", sOn.tracksCreated, " confirmed=", sOn.tracksConfirmed,
         " offCreated=", trackStats(off).tracksCreated
    check rOff.score.switches >= 2
    check rOn.score.switches == 0
    check rOn.score.switches < rOff.score.switches
    check sOn.reidCount >= 3
    check sOn.tracksConfirmed == 2
    check trackStats(off).embedCalls == 0

  test "appearance stays unit length and gallery grows":
    var on = newReidTracker(defaultReidConfig(), scriptEmbed)
    discard runScenario(true, on)
    check on.state.tracks.len >= 2
    var multi = 0
    for tr in on.state.tracks:
      check tr.appearance.len == 512
      check abs(sqrt(dot(tr.appearance, tr.appearance)) - 1.0) < 1e-4
      check tr.gallery.len <= defaultReidConfig().exemplars
      if tr.gallery.len > 1: inc multi
    check multi >= 1

  test "embed nil: no embed calls and same ids as the legacy path":
    var off = newReidTracker(defaultReidConfig(), nil)
    var legacy = newTracker("", 10, 3)
    let steps = scenario()
    for st in steps:
      var bs: seq[FaceRect]
      for d in st.dets: bs.add d[1]
      let r = off.update(bs, view(), st.cut)
      let live = legacy.updateTracks(bs, nil)
      for j, b in bs:
        var id = -1
        for tr in live:
          if tr.bbox.x == b.x and tr.bbox.y == b.y and
             tr.bbox.width == b.width and tr.timeSinceUpdate == 0:
            id = tr.id
        check r[j].trackId == id
    check trackStats(off).embedCalls == 0

suite "re-ID tracker: gating and counters":
  setup:
    embByX = initTable[int, seq[float32]]()
    for x in [10, 40, 100, 140, 150, 320, 450, 500, 600, 750, 880]:
      embByX[x] = mockEmbedding(x)

  test "steady state embeds only at birth":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    for i in 0 ..< 20: discard t.step(@[box(100, 100)])
    let s = trackStats(t)
    check s.embedCalls == 1
    check s.unmatchedEmbeds == 1
    check s.ambiguousEmbeds == 0
    check s.samples == 20

  test "cut samples embed every face":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    for i in 0 ..< 5: discard t.step(@[box(100, 100), box(600, 100)])
    check trackStats(t).embedCalls == 2
    let r = t.step(@[box(100, 100), box(600, 100)], cut = true)
    let s = trackStats(t)
    check s.embedCalls == 4
    check s.cutEmbeds == 2
    check s.cutSamples == 1
    check r[0].trackId == 0 and r[1].trackId == 1
    # WR-01: both faces matched back to their own held IoU tracks: no re-ID
    check not r[0].reid and not r[1].reid
    check s.reidCount == 0

  test "one speaker, several cuts: zero re-identifications (WR-01)":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    for k in 0 ..< 5:
      discard t.step(@[box(100, 100)], cut = true)
      for i in 0 ..< 4: discard t.step(@[box(100, 100)])
    let s = trackStats(t)
    check s.cutSamples == 5
    check s.reidCount == 0
    check s.tracksCreated == 1

  test "swapped positions on a cut: two re-identifications (WR-01)":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    for i in 0 ..< 5: discard t.step(@[box(100, 100), box(600, 100)])
    let a = embByX[100]
    let b = embByX[600]
    embByX[100] = b
    embByX[600] = a
    let r = t.step(@[box(100, 100), box(600, 100)], cut = true)
    embByX[100] = a
    embByX[600] = b
    check r[0].trackId == 1 and r[1].trackId == 0
    check r[0].reid and r[1].reid
    check trackStats(t).reidCount == 2

  test "cut with an empty embedder falls back to IoU matches":
    let emptyEmbed: EmbedFn = proc (v: BgrView, b: FaceRect): seq[float32] = @[]
    var t = newReidTracker(defaultReidConfig(), emptyEmbed)
    for i in 0 ..< 3: discard t.step(@[box(100, 100), box(600, 100)])
    let r = t.step(@[box(100, 100), box(600, 100)], cut = true)
    check r[0].trackId == 0 and r[1].trackId == 1
    check not r[0].reid
    # 2 at birth + 1 late (WR-04) attempt per track + 2 on the cut
    check trackStats(t).emptyEmbeds == 6
    check trackStats(t).reidCount == 0

  test "per-sample embed cap counts the skipped faces":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    var dets: seq[FaceRect]
    for x in [10, 150, 320, 450, 600, 750]: dets.add box(x, 100, 100, 100)
    discard t.step(dets)
    let s = trackStats(t)
    check s.embedCalls == 4
    check s.capSkipped == 2
    check s.tracksCreated == 6

  test "small and low-confidence faces are skipped and counted":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    let r = t.step(@[box(100, 100, 30, 30)])
    check trackStats(t).skippedSmall == 1
    check trackStats(t).embedCalls == 0
    check r[0].trackId == 0
    var t2 = newReidTracker(defaultReidConfig(), tableEmbed)
    discard t2.step(@[box(100, 100, 100, 100, 0.3)])
    check trackStats(t2).skippedSmall == 1
    check trackStats(t2).embedCalls == 0

  test "a track born without an embedding gets one late embed (WR-04)":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    discard t.step(@[box(100, 100, 120, 120, 0.3)])   # born: low confidence
    check trackStats(t).embedCalls == 0
    check trackStats(t).skippedSmall == 1
    for i in 0 ..< 6: discard t.step(@[box(100, 100, 120, 120, 0.9)])
    let s = trackStats(t)
    check s.embedCalls == 1                 # exactly one late embed
    check s.noAppearanceEmbeds == 1
    check s.skippedSmall == 1               # the late path is never "skipped"
    check t.state.tracks[0].appearance.len == 512
    t.empties(12)
    check t.lost.len == 1                   # so it can enter the lost gallery
    embByX[600] = embByX[100]
    let r = t.step(@[box(600, 100)])
    check r[0].trackId == 0
    check r[0].reid

  test "late embeds stay one per track and below the cap (WR-04)":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    discard t.step(@[box(100, 100, 30, 30)])          # small: never eligible
    for i in 0 ..< 5: discard t.step(@[box(100, 100, 30, 30)])
    check trackStats(t).embedCalls == 0
    check trackStats(t).noAppearanceEmbeds == 0

  test "ambiguous detections are embedded":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    discard t.step(@[box(100, 100, 100, 100), box(150, 100, 100, 100)])
    let r = t.step(@[box(100, 100, 100, 100), box(150, 100, 100, 100)])
    let s = trackStats(t)
    check s.ambiguousEmbeds == 2
    check s.embedCalls == 4
    check r[0].trackId == 0 and r[1].trackId == 1

  test "created versus confirmed":
    var t = newReidTracker(defaultReidConfig(), nil)
    discard t.step(@[box(100, 100), box(600, 100)])
    for i in 0 ..< 5: discard t.step(@[box(600, 100)])
    let s = trackStats(t)
    check s.tracksCreated == 2
    check s.tracksConfirmed == 1

suite "re-ID tracker: lost gallery and margin":
  setup:
    embByX = initTable[int, seq[float32]]()

  proc lostSetup(simA, simB: float, t: var FaceTracker): seq[float32] =
    let d = mockEmbedding(1)
    let o1 = orthTo(mockEmbedding(5), @[d])
    let o2 = orthTo(mockEmbedding(6), @[d, o1])
    embByX[40] = blend(d, o1, simA)
    embByX[600] = blend(d, o2, simB)
    discard t.step(@[box(40, 180), box(600, 180)])
    t.empties(12)
    check t.lost.len == 2
    d

  test "margin: 0.62 vs 0.60 is rejected":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    embByX[320] = lostSetup(0.62, 0.60, t)
    let r = t.step(@[box(320, 180)])
    check r[0].trackId == 2
    check not r[0].reid
    check trackStats(t).reidCount == 0

  test "margin: 0.70 vs 0.40 re-identifies the best":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    embByX[320] = lostSetup(0.70, 0.40, t)
    let r = t.step(@[box(320, 180)])
    check r[0].trackId == 0
    check r[0].reid
    check trackStats(t).reidCount == 1
    check t.lost.len == 1

  test "one-to-one: two detections cannot share a lost track":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    let d = mockEmbedding(1)
    let o1 = orthTo(mockEmbedding(5), @[d])
    embByX[40] = blend(d, o1, 0.9)
    discard t.step(@[box(40, 180)])
    t.empties(12)
    embByX[320] = d
    embByX[600] = d
    let r = t.step(@[box(320, 180), box(600, 180)])
    var withOld = 0
    for x in r:
      if x.trackId == 0: inc withOld
    check withOld == 1
    check r[0].trackId != r[1].trackId

  test "gallery is capped at 16 and evicts the oldest":
    var t = newReidTracker(defaultReidConfig(), tableEmbed)
    for k in 0 ..< 20:
      embByX[100] = mockEmbedding(100 + k)
      for i in 0 ..< 3: discard t.step(@[box(100, 100)])
      t.empties(12)
    check t.lost.len == 16
    for tr in t.lost: check tr.id >= 4
    check trackStats(t).reidCount == 0

suite "re-ID tracker: pure helpers":
  test "classifyDetections":
    let cfg = defaultReidConfig()
    check classifyDetections(@[@[0.9, 0.0], @[0.0, 0.8]], @[0, 1], false, cfg) ==
      @[erNone, erNone]
    check classifyDetections(@[@[0.9, 0.0], @[0.0, 0.0]], @[0, -1], false, cfg) ==
      @[erNone, erUnmatched]
    check classifyDetections(@[@[0.9, 0.0], @[0.0, 0.8]], @[0, 1], true, cfg) ==
      @[erCut, erCut]
    check classifyDetections(@[@[0.9, 0.3], @[0.3, 0.8]], @[0, 1], false, cfg) ==
      @[erAmbiguous, erAmbiguous]

  test "appearanceAssign threshold":
    check appearanceAssign(@[@[0.49]], 0.5, 0.05).len == 0
    check appearanceAssign(@[@[0.5]], 0.5, 0.05).len == 1

  test "appearanceAssign margin":
    check appearanceAssign(@[@[0.62], @[0.60]], 0.5, 0.05).len == 0
    let r = appearanceAssign(@[@[0.70], @[0.40]], 0.5, 0.05)
    check r.len == 1
    check r[0].candIdx == 0 and r[0].detIdx == 0

  test "appearanceAssign one-to-one":
    let r = appearanceAssign(@[@[0.9, 0.8]], 0.5, 0.05)
    check r.len == 1
    check r[0].detIdx == 0

  test "countTracks":
    let per = @[
      @[(trackId: 0, reid: false), (trackId: 1, reid: false)],
      @[(trackId: 0, reid: false), (trackId: 1, reid: true)],
      @[(trackId: 0, reid: true)],
      @[(trackId: 2, reid: false)]]
    let c = countTracks(per, 3)
    check c.found == 1
    check c.reids == 2

  test "config defaults and tag":
    let c = defaultReidConfig()
    check c.iouThreshold == 0.5
    check c.reidThreshold == 0.40
    check c.reidMargin == 0.05
    check c.maxAgeSamples == 10
    check c.galleryCap == 16
    check c.maxEmbedsPerSample == 4
    check reidConfigTag(c) ==
      "r3:0.40:0.05:10:16:h3:a0.10:i0.50:u0.70:x5:e40/4/0.50:m0.15:raw"

  test "every id-affecting config field changes the tag (WR-02)":
    let base = defaultReidConfig()
    let t0 = reidConfigTag(base)
    var muts: seq[ReidConfig]
    var c = base
    c.minHits += 1; muts.add c
    c = base; c.ambigFloor += 0.05; muts.add c
    c = base; c.exemplars += 1; muts.add c
    c = base; c.minEmbedHeight += 8; muts.add c
    c = base; c.maxEmbedsPerSample += 1; muts.add c
    c = base; c.minEmbedConfidence += 0.1; muts.add c
    c = base; c.updateIou += 0.1; muts.add c
    c = base; c.iouThreshold += 0.1; muts.add c
    c = base; c.reidThreshold += 0.1; muts.add c
    c = base; c.reidMargin += 0.1; muts.add c
    c = base; c.maxAgeSamples += 1; muts.add c
    c = base; c.galleryCap += 1; muts.add c
    for m in muts: check reidConfigTag(m) != t0
