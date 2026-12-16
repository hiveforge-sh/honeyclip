## DeepSORT-style multi-face tracker
##
## Persistent face tracking across samples. Stage 1 is the unchanged IoU
## baseline (cost matrix + greedy assignment). Stage 2 is a separate appearance
## (re-ID) stage: cosine similarity with a margin, one-to-one, no IoU gate,
## against live-unmatched and lost tracks. Embeddings are computed only for
## unmatched, ambiguous and cut-frame detections (D-05).

import std/[options, sequtils, algorithm, monotimes, times, strutils, math, tables]
import ./types
import ./kalman
import ./embeddings
import ./assignment
import ../ml/facedetect
import ../ml/gpu_runtime
import ../ffmpeg
import ../transcript/types

type
  ReidConfig* = object
    iouThreshold*, ambigFloor*, reidThreshold*, reidMargin*, updateIou*: float
    maxAgeSamples*, minHits*, galleryCap*, exemplars*: int
    minEmbedHeight*, maxEmbedsPerSample*: int
    minEmbedConfidence*: float

  EmbedReason* = enum
    erNone = "none", erUnmatched = "unmatched", erAmbiguous = "ambiguous",
    erCut = "cut", erNoAppearance = "no-appearance"

  TrackResult* = tuple[trackId: int, reid: bool]

  FaceTracker* = object
    ## Multi-face tracker with persistent identity
    state*: TrackingState
    embedder*: Option[FaceEmbedder]    # Optional face embedder (legacy path)
    kalmanFilters*: seq[KalmanFilter]  # Kalman filters for each live track
    iouThreshold*: float               # IoU match threshold (default 0.5)
    embeddingThreshold*: float         # Legacy field (default 0.7). update()
                                       # uses ReidConfig.reidThreshold instead.
    embedderError*: string             # Why the ArcFace model failed to load ("" if ok)
    cfg*: ReidConfig
    embed*: EmbedFn                    # nil = IoU-only baseline
    lost*: seq[Track]                  # re-identifiable lost tracks (<= galleryCap)
    sample*: int
    stats*: TrackStats

  TrackerError* = object of CatchableError
    ## Exception raised when tracker operations fail

proc defaultReidConfig*(): ReidConfig =
  ReidConfig(iouThreshold: 0.5, ambigFloor: 0.1, reidThreshold: 0.40,
             reidMargin: 0.05, updateIou: 0.7, maxAgeSamples: 10, minHits: 3,
             galleryCap: 16, exemplars: 5, minEmbedHeight: 40,
             maxEmbedsPerSample: 4, minEmbedConfidence: 0.5)

const ReidAlgoVersion* = "r3"
  ## Bump whenever update()'s matching, gating or re-ID counting changes in a
  ## way that the ReidConfig fields below do not capture (cache invalidation).

proc reidConfigTag*(c: ReidConfig): string =
  ## Goes into the face-cache key; changes whenever tracking behaviour changes.
  ## Every ReidConfig field that can change a track id is included, plus the
  ## embed crop constants (EmbedMargin, ArcFaceRawInput).
  proc f(x: float): string = formatFloat(x, ffDecimal, 2)
  ReidAlgoVersion & ":" & f(c.reidThreshold) & ":" & f(c.reidMargin) & ":" &
    $c.maxAgeSamples & ":" & $c.galleryCap & ":h" & $c.minHits &
    ":a" & f(c.ambigFloor) & ":i" & f(c.iouThreshold) & ":u" & f(c.updateIou) &
    ":x" & $c.exemplars & ":e" & $c.minEmbedHeight & "/" &
    $c.maxEmbedsPerSample & "/" & f(c.minEmbedConfidence) &
    ":m" & f(EmbedMargin) & ":" & (if ArcFaceRawInput: "raw" else: "norm")

proc classifyDetections*(ious: seq[seq[float]], trackOfDet: seq[int],
                         isCut: bool, cfg: ReidConfig): seq[EmbedReason] =
  ## ious[t][d]; trackOfDet[d] = stage-1 matched track index or -1. Pure.
  result = newSeq[EmbedReason](trackOfDet.len)
  for d in 0 ..< trackOfDet.len:
    if isCut:
      result[d] = erCut
    elif trackOfDet[d] < 0:
      result[d] = erUnmatched
    else:
      let tm = trackOfDet[d]
      var amb = false
      for t in 0 ..< ious.len:
        if t != tm and ious[t][d] >= cfg.ambigFloor: amb = true
      if tm < ious.len:
        for d2 in 0 ..< trackOfDet.len:
          if d2 != d and ious[tm][d2] >= cfg.ambigFloor: amb = true
      result[d] = if amb: erAmbiguous else: erNone

proc newReidTracker*(cfg = defaultReidConfig(), embed: EmbedFn = nil): FaceTracker =
  ## embed nil = IoU-only baseline (isCut is ignored entirely).
  result.state = newTrackingState(cfg.maxAgeSamples, cfg.minHits)
  result.kalmanFilters = @[]
  result.iouThreshold = cfg.iouThreshold
  result.embeddingThreshold = 0.7
  result.cfg = cfg
  result.embed = embed
  result.embedder = none(FaceEmbedder)

proc newTracker*(modelPath: string = "", maxAge: int = 90, minHits: int = 3,
                  backend: GpuBackend = CPU): FaceTracker =
  ## Initialize face tracker with optional embedding model (legacy entry).
  ##
  ## maxAge is expressed in samples. If modelPath is empty or the model fails
  ## to load, the tracker operates in IoU-only mode.
  var cfg = defaultReidConfig()
  cfg.maxAgeSamples = maxAge
  cfg.minHits = minHits
  result = newReidTracker(cfg, nil)
  if modelPath != "":
    try:
      result.embedder = some(initEmbedder(modelPath, backend))
    except EmbeddingError as e:
      result.embedderError = e.msg
      result.embedder = none(FaceEmbedder)

proc trackStats*(t: FaceTracker): TrackStats = t.stats

proc countTracks*(perSample: seq[seq[TrackResult]], minHits: int
                 ): tuple[found, reids: int] =
  ## found = distinct trackIds seen in >= minHits samples; reids = results with
  ## reid = true. Used on a face-cache hit (D-06).
  var seen = initCountTable[int]()
  for s in perSample:
    var inSample: seq[int]
    for r in s:
      if r.reid: inc result.reids
      if r.trackId >= 0 and r.trackId notin inSample:
        inSample.add r.trackId
    for id in inSample: seen.inc id
  for id, n in seen:
    if n >= minHits: inc result.found

proc areaOf(r: FaceRect): int = r.width * r.height

proc normalize(v: var seq[float32]) =
  var n = 0.0
  for x in v: n += float(x) * float(x)
  n = sqrt(n)
  if n > 1e-9:
    for i in 0 ..< v.len: v[i] = float32(float(v[i]) / n)

proc addExemplar(tr: var Track, emb: seq[float32], cap: int) =
  tr.gallery.add emb
  while tr.gallery.len > cap: tr.gallery.delete(0)
  var m = newSeq[float32](emb.len)
  for g in tr.gallery:
    if g.len == m.len:
      for i in 0 ..< m.len: m[i] += g[i]
  normalize(m)
  tr.appearance = m

type Cand = tuple[isLost: bool, idx: int]

proc update*(t: var FaceTracker, dets: seq[FaceRect], view: BgrView,
             isCut: bool): seq[TrackResult] =
  ## One result per detection, same order. See the module header for stages.
  let cfg = t.cfg
  let embedOn = t.embed != nil
  let cut = isCut and embedOn
  let nD = dets.len
  inc t.sample
  inc t.stats.samples
  # cutSamples counts every flagged cut sample, also IoU-only (where the cut
  # does not change matching), so the cut signal itself stays measurable.
  if isCut: inc t.stats.cutSamples

  while t.kalmanFilters.len < t.state.tracks.len:
    t.kalmanFilters.add(newKalmanFilter(t.state.tracks[t.kalmanFilters.len].bbox))
  # prediction stays unused for matching (kept in lockstep only)
  for i in 0 ..< t.state.tracks.len:
    discard t.kalmanFilters[i].predict()

  let nT = t.state.tracks.len

  # Stage 1: unchanged IoU baseline
  let cost = computeCostMatrix(t.state.tracks, dets, @[])
  let matches = hungarianAssignment(cost, threshold = 1e5)
  var stage1 = newSeq[int](nD)
  for d in 0 ..< nD: stage1[d] = -1
  for (ti, di) in matches: stage1[di] = ti
  var ious = newSeq[seq[float]](nT)
  for ti in 0 ..< nT:
    ious[ti] = newSeq[float](nD)
    for d in 0 ..< nD: ious[ti][d] = iou(t.state.tracks[ti].bbox, dets[d])

  var assigned = newSeq[int](nD)       # live track index, -1 none
  var trackTaken = newSeq[bool](nT)
  var heldTrack = newSeq[int](nD)      # IoU match held back (cut / contested)
  var fallbackOk = newSeq[bool](nD)
  var lostOf = newSeq[int](nD)         # lost gallery index revived, -1 none
  var reidFlag = newSeq[bool](nD)
  var confident = newSeq[bool](nD)
  var emb = newSeq[seq[float32]](nD)
  for d in 0 ..< nD:
    assigned[d] = -1; heldTrack[d] = -1; lostOf[d] = -1
  for d in 0 ..< nD:
    if stage1[d] >= 0:
      if cut:
        heldTrack[d] = stage1[d]
      else:
        assigned[d] = stage1[d]
        trackTaken[stage1[d]] = true

  var reasons = newSeq[EmbedReason](nD)
  if embedOn:
    reasons = classifyDetections(ious, stage1, cut, cfg)
    # WR-04: a track born from a face that was not embedded (small, low
    # confidence, over the cap) gets ONE late embed the first time an
    # unambiguous IoU match on it passes the size and confidence gates, so it
    # can enter the lost gallery when retired. Never counted as skipped.
    for d in 0 ..< nD:
      if reasons[d] == erNone and stage1[d] >= 0:
        let tr = t.state.tracks[stage1[d]]
        if tr.appearance.len == 0 and not tr.lateEmbedTried and
           dets[d].height >= cfg.minEmbedHeight and
           dets[d].confidence >= cfg.minEmbedConfidence:
          reasons[d] = erNoAppearance

  # Embed gating
  if embedOn and view.data != nil:
    var order: seq[int]
    for d in 0 ..< nD:
      if reasons[d] != erNone: order.add d
    # Late (no-appearance) embeds go last: they only use spare cap.
    order.sort(proc (a, b: int): int =
      let la = reasons[a] == erNoAppearance
      let lb = reasons[b] == erNoAppearance
      if la != lb: cmp(la, lb)
      else: cmp(areaOf(dets[b]), areaOf(dets[a])))
    var calls = 0
    for d in order:
      if dets[d].height < cfg.minEmbedHeight or
         dets[d].confidence < cfg.minEmbedConfidence:
        inc t.stats.skippedSmall
        continue
      if calls >= cfg.maxEmbedsPerSample:
        if reasons[d] != erNoAppearance: inc t.stats.capSkipped
        continue
      inc calls
      inc t.stats.embedCalls
      case reasons[d]
      of erUnmatched: inc t.stats.unmatchedEmbeds
      of erAmbiguous: inc t.stats.ambiguousEmbeds
      of erCut: inc t.stats.cutEmbeds
      of erNoAppearance:
        inc t.stats.noAppearanceEmbeds
        t.state.tracks[stage1[d]].lateEmbedTried = true
      of erNone: discard
      let t0 = getMonoTime()
      emb[d] = t.embed(view, dets[d])
      t.stats.embedSeconds += float((getMonoTime() - t0).inNanoseconds) / 1e9
      if emb[d].len == 0: inc t.stats.emptyEmbeds

  proc gatherCands(t: FaceTracker, taken: seq[bool]): seq[Cand] =
    for ti in 0 ..< t.state.tracks.len:
      if ti < taken.len and not taken[ti] and t.state.tracks[ti].appearance.len > 0:
        result.add (isLost: false, idx: ti)
    for li in 0 ..< t.lost.len:
      if t.lost[li].appearance.len > 0:
        result.add (isLost: true, idx: li)

  proc appOf(t: FaceTracker, c: Cand): seq[float32] =
    if c.isLost: t.lost[c.idx].appearance else: t.state.tracks[c.idx].appearance

  # Contested ambiguous matches: release when the matched track looks wrong
  # and another candidate looks right.
  if embedOn and not cut:
    for d in 0 ..< nD:
      if assigned[d] >= 0 and reasons[d] == erAmbiguous and emb[d].len > 0 and
         t.state.tracks[assigned[d]].appearance.len > 0:
        let own = cosineSimilarity(t.state.tracks[assigned[d]].appearance, emb[d])
        if own < cfg.reidThreshold:
          var bestOther = -2.0
          for c in gatherCands(t, trackTaken):
            bestOther = max(bestOther, cosineSimilarity(appOf(t, c), emb[d]))
          if bestOther >= cfg.reidThreshold and bestOther - own >= cfg.reidMargin:
            trackTaken[assigned[d]] = false
            heldTrack[d] = assigned[d]
            fallbackOk[d] = true
            assigned[d] = -1

  # Stage 2: appearance re-ID
  if embedOn:
    var dl: seq[int]
    for d in 0 ..< nD:
      if assigned[d] < 0 and emb[d].len > 0: dl.add d
    let cands = gatherCands(t, trackTaken)
    if dl.len > 0 and cands.len > 0:
      var sims = newSeq[seq[float]](cands.len)
      for ci, c in cands:
        sims[ci] = newSeq[float](dl.len)
        let a = appOf(t, c)
        for k, d in dl: sims[ci][k] = cosineSimilarity(a, emb[d])
      for (ci, k) in appearanceAssign(sims, cfg.reidThreshold, cfg.reidMargin):
        let d = dl[k]
        let c = cands[ci]
        confident[d] = sims[ci][k] >= cfg.reidThreshold + cfg.reidMargin
        if c.isLost:
          lostOf[d] = c.idx
          reidFlag[d] = true
        else:
          assigned[d] = c.idx
          trackTaken[c.idx] = true
          # A re-identification changes identity versus IoU: the track was
          # missed (timeSinceUpdate > 0), or the held IoU match (cut or
          # contested; none = IoU would start a new track) was a different
          # track. A face matched back to its own held track is not one.
          let held = heldTrack[d]
          reidFlag[d] = t.state.tracks[c.idx].timeSinceUpdate > 0 or
                        ((cut or held >= 0) and held != c.idx)
        if reidFlag[d]: inc t.stats.reidCount

  # Cut fallback: un-embedded detections keep their held IoU match
  for d in 0 ..< nD:
    if assigned[d] < 0 and lostOf[d] < 0 and heldTrack[d] >= 0 and
       (emb[d].len == 0 or fallbackOk[d]) and not trackTaken[heldTrack[d]]:
      assigned[d] = heldTrack[d]
      trackTaken[heldTrack[d]] = true

  proc confirm(t: var FaceTracker, tr: var Track) =
    if not tr.confirmed and tr.hits >= t.state.minHits:
      tr.confirmed = true
      inc t.stats.tracksConfirmed

  result = newSeq[TrackResult](nD)

  # Apply updates to existing live tracks
  for d in 0 ..< nD:
    let ti = assigned[d]
    if ti < 0: continue
    t.kalmanFilters[ti].update(dets[d])
    t.state.tracks[ti].bbox = dets[d]
    t.state.tracks[ti].timeSinceUpdate = 0
    t.state.tracks[ti].hitStreak += 1
    t.state.tracks[ti].age += 1
    t.state.tracks[ti].hits += 1
    t.state.tracks[ti].lastSample = t.sample
    let stage1Confident = stage1[d] == ti and reasons[d] != erAmbiguous and
                          ious[ti][d] >= cfg.updateIou
    let lateFirst = stage1[d] == ti and reasons[d] == erNoAppearance
    if emb[d].len > 0 and (confident[d] or stage1Confident or lateFirst):
      t.state.tracks[ti].addExemplar(emb[d], cfg.exemplars)
    confirm(t, t.state.tracks[ti])
    result[d] = (trackId: t.state.tracks[ti].id, reid: reidFlag[d])

  # Unmatched live tracks age (only those that existed before this sample)
  for ti in 0 ..< nT:
    if not trackTaken[ti]:
      t.state.tracks[ti].timeSinceUpdate += 1
      if t.state.tracks[ti].hitStreak > 0:
        t.state.tracks[ti].hitStreak -= 1

  # Revive lost tracks
  var revived: seq[int]
  for d in 0 ..< nD:
    let li = lostOf[d]
    if li < 0: continue
    var tr = t.lost[li]
    revived.add li
    tr.bbox = dets[d]
    tr.timeSinceUpdate = 0
    tr.hitStreak += 1
    tr.age += 1
    tr.hits += 1
    tr.lastSample = t.sample
    if emb[d].len > 0 and confident[d]:
      tr.addExemplar(emb[d], cfg.exemplars)
    confirm(t, tr)
    t.state.tracks.add tr
    t.kalmanFilters.add newKalmanFilter(dets[d])
    result[d] = (trackId: tr.id, reid: true)
  revived.sort(order = SortOrder.Descending)
  for li in revived: t.lost.delete(li)

  # New tracks for leftovers
  for d in 0 ..< nD:
    if assigned[d] >= 0 or lostOf[d] >= 0: continue
    var tr = Track(id: t.state.nextId, bbox: dets[d], timeSinceUpdate: 0,
                   hitStreak: 1, age: 1, speakerId: -1, hits: 1,
                   lastSample: t.sample)
    if emb[d].len > 0: tr.addExemplar(emb[d], cfg.exemplars)
    inc t.stats.tracksCreated
    confirm(t, tr)
    t.state.tracks.add tr
    t.kalmanFilters.add newKalmanFilter(dets[d])
    t.state.nextId += 1
    result[d] = (trackId: tr.id, reid: false)

  # Retire stale tracks: with appearance -> lost gallery, otherwise drop
  var i = 0
  while i < t.state.tracks.len:
    if t.state.tracks[i].timeSinceUpdate > t.state.maxAge:
      if t.state.tracks[i].appearance.len > 0:
        t.lost.add t.state.tracks[i]
        while t.lost.len > cfg.galleryCap:
          var oldest = 0
          for k in 1 ..< t.lost.len:
            if t.lost[k].lastSample < t.lost[oldest].lastSample: oldest = k
          t.lost.delete(oldest)
      t.state.tracks.delete(i)
      t.kalmanFilters.delete(i)
    else:
      inc i

proc updateTracks*(tracker: var FaceTracker, detections: seq[FaceRect],
                  frame: ptr AVFrame): seq[Track] =
  ## Legacy IoU-only entry point: update() without pixels, then the live tracks.
  ## `frame` is unused (the old per-detection embedding of frame.data[0] was
  ## removed; the pooled slot is not an AVFrame).
  discard update(tracker, detections, BgrView(), false)
  result = tracker.state.tracks

proc getActiveTracks*(tracker: FaceTracker): seq[Track] =
  ## Get confirmed active tracks (hitStreak >= minHits)
  ##
  ## Filters out newly detected faces that may be false positives.
  ## Per research, require confirmation over multiple frames.
  ##
  ## Args:
  ##   tracker: Face tracker
  ##
  ## Returns:
  ##   Sequence of confirmed tracks only

  result = tracker.state.tracks.filterIt(it.hitStreak >= tracker.state.minHits)

proc getActiveSpeaker*(tracker: FaceTracker, timestamp: float64,
                      transcript: Transcript): Option[Track] =
  ## Find active speaker at given timestamp using transcript diarization
  ##
  ## Matches speaker from transcript to face track using largest face heuristic.
  ## Per research Pattern 3: largest face during speaking segment likely = speaker.
  ##
  ## Args:
  ##   tracker: Face tracker with current tracks
  ##   timestamp: Timestamp in seconds
  ##   transcript: Transcript with speaker diarization
  ##
  ## Returns:
  ##   Track of active speaker, or none if no match

  # Convert timestamp to milliseconds for transcript lookup
  let timestampMs = (timestamp * 1000.0).int64

  # Find speaker at this timestamp from transcript
  var activeSpeakerId = -1
  for segment in transcript.segments:
    if timestampMs >= segment.startMs and timestampMs <= segment.endMs:
      activeSpeakerId = segment.speaker
      break

  if activeSpeakerId < 0:
    return none(Track)

  # Get confirmed tracks only
  let confirmedTracks = tracker.getActiveTracks()
  if confirmedTracks.len == 0:
    return none(Track)

  # Match using largest face heuristic
  # Score = face area * confidence * stability
  var bestTrack: Track
  var maxScore = 0.0
  var foundMatch = false

  for track in confirmedTracks:
    let faceArea = track.bbox.width * track.bbox.height
    let score = faceArea.float * track.bbox.confidence *
                min(track.hitStreak.float / 10.0, 1.0)

    if score > maxScore:
      maxScore = score
      bestTrack = track
      foundMatch = true

  if foundMatch:
    result = some(bestTrack)
  else:
    result = none(Track)
