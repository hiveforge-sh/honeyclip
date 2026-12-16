## Phase 29 TRACK-01 real-model proof (opt-in).
##
## Runs the real faces() pipeline (YuNet + ArcFace) on the two-speaker fixture
## build/test-media/face2speakers_28s.mp4 and scores track-ID switches against
## its ground truth, IoU-only vs ArcFace (D-10 pass bar: arcface < iou and
## iou >= 2). A second test measures the same-person / different-person cosine
## distributions with the real model, used to pick the re-ID threshold.
##
## Skips cleanly (echo SKIP, exit 0) without the clip, ffmpeg, the ArcFace
## model or an ORT build. It NEVER downloads (it does not resolve "auto").
##
## Env: HONEYCLIP_ARCFACE_MODEL (else the models dir copy), HONEYCLIP_FFMPEG,
## HONEYCLIP_TEST_GPU (cpu default | cuda), HONEYCLIP_FACE_MODEL (offline YuNet).
import std/[unittest, os, strutils, algorithm, sequtils, tables, osproc, math, times]
import analyze/faces
import tracking/[types, embeddings, reid_embed]
import ml/[backend, facedetect, modelcache, gpu_runtime]
import util/[bar, exe]
import av, ffmpeg, log
import ./reid_score

const
  clipRel = "build/test-media/face2speakers_28s.mp4"
  jsonRel = "build/test-media/face2speakers_28s.json"
  DetH = 480

proc ffmpegPath(): string =
  let e = getEnv("HONEYCLIP_FFMPEG")
  if e.len > 0: return (if fileExists(e): e else: "")
  findExeOnPath("ffmpeg")

proc modelPath(): string =
  let e = getEnv("HONEYCLIP_ARCFACE_MODEL")
  if e.len > 0: return (if fileExists(e): e else: "")
  let p = modelsDir() / ArcFaceSpec.name
  if fileExists(p): p else: ""

proc skipReason(): string =
  when not defined(enable_ort):
    return "-d:enable_ort not set"
  if not fileExists(clipRel) or not fileExists(jsonRel):
    return "fixture clip missing"
  if modelPath().len == 0: return "ArcFace model missing"
  if ffmpegPath().len == 0: return "ffmpeg not found"
  ""

type Run = object
  score: ReidScore
  falseMerges: int   ## track ids attached to more than one ground-truth identity
  rep: TrackingReport

proc runFaces(gt: GroundTruth, mode: TrackMode, gpu: GpuChoice,
              model: string, keep: var seq[FrameFaces]): Run =
  let dir = getTempDir() / ("hc-reidfx-" & $getCurrentProcessId() & "-" & $mode)
  removeDir(dir)
  createDir(dir)
  defer:
    try: removeDir(dir)
    except OSError: discard
  let work = dir / extractFilename(clipRel)
  copyFile(clipRel, work)
  var params = defaultFaceParams()
  params.gpu = gpu
  params.track = mode
  if mode == tmArcface:
    params.arcfacePath = model
    params.arcfaceId = "test"
  if mode != tmOff: params.cutScoreThreshold = DefaultCutScore
  var container = av.open(work)
  defer: container.close()
  let tb = container.analysisRate()
  var b = initBar(BarType.none)
  let res = faces(b, container, work, tb, params)
  var obs: seq[Obs]
  var unassigned = 0
  for fr in res:
    for f in fr.faces:
      let c = toSourceCentre(gt, f.x, f.y, f.width, f.height)
      let id = identityAt(gt, fr.timestamp, c.cx, c.cy)
      if id.len == 0: inc unassigned
      obs.add (t: fr.timestamp, gt: id, track: f.trackId)
  result.score = scoreObservations(obs)
  var idsOfTrack = initTable[int, seq[string]]()
  for o in obs:
    if o.gt.len == 0 or o.track < 0: continue
    var l = idsOfTrack.getOrDefault(o.track)
    if o.gt notin l: l.add o.gt
    idsOfTrack[o.track] = l
  for _, l in idsOfTrack:
    if l.len > 1: inc result.falseMerges
  result.score.unassigned = unassigned
  result.rep = lastTrackingStats()
  keep = res

proc echoRun(label: string, r: Run) =
  let s = r.score
  echo label, ": falseMerges=", r.falseMerges, " switches=", s.switches, " perIdentity=", $s.perIdentity,
       " fragments=", $s.fragments, " observations=", s.observations,
       " unassigned=", s.unassigned
  let t = r.rep.stats
  echo label, " tracking: found=", r.rep.found, " reids=", r.rep.reids,
       " embedCalls=", t.embedCalls, " cutSamples=", t.cutSamples,
       " skippedSmall=", t.skippedSmall, " capSkipped=", t.capSkipped,
       " backend=", r.rep.backend, " recovered=", r.rep.recovered,
       " disabled=", r.rep.disabled

proc grabFrame(ff, clip: string, t: float, tmp: string): tuple[w: int, px: seq[uint8]] =
  let outp = tmp / "frame.bgr"
  removeFile(outp)
  let p = startProcess(ff, args = ["-v", "error", "-y", "-ss", t.formatFloat(ffDecimal, 3),
                                   "-i", clip, "-frames:v", "1",
                                   "-vf", "scale=-2:" & $DetH,
                                   "-f", "rawvideo", "-pix_fmt", "bgr24", outp],
                       options = {poStdErrToStdOut, poUsePath})
  discard p.waitForExit(120_000)
  p.close()
  if not fileExists(outp): return (0, @[])
  let data = readFile(outp)
  result.w = data.len div (DetH * 3)
  result.px = newSeq[uint8](data.len)
  for i in 0 ..< data.len: result.px[i] = uint8(data[i])

proc stats(v: seq[float]): string =
  if v.len == 0: return "n=0"
  let s = v.sorted
  "n=" & $s.len & " min=" & s[0].formatFloat(ffDecimal, 3) &
    " median=" & s[s.len div 2].formatFloat(ffDecimal, 3) &
    " max=" & s[^1].formatFloat(ffDecimal, 3)

proc median(v: seq[float]): float =
  let s = v.sorted
  s[s.len div 2]

if getEnv("HONEYCLIP_ORT_DIR").len == 0:
  putEnv("HONEYCLIP_ORT_DIR", absolutePath("build/lib/ort"))
let why = skipReason()
if why.len > 0:
  echo "SKIP t_reid_fixture: ", why,
       " (run tests/ml/make_test_media.sh / set HONEYCLIP_ARCFACE_MODEL)"
else:
  let gt = loadGroundTruth(jsonRel)
  let model = modelPath()
  let gpu = parseGpuChoice(getEnv("HONEYCLIP_TEST_GPU", "cpu"))
  var kept: seq[FrameFaces]

  suite "real fixture ID switches (TRACK-01)":
    test "iou vs arcface":
      var dummy: seq[FrameFaces]
      let iouRun = runFaces(gt, tmIou, gpu, model, dummy)
      echoRun "IOU", iouRun
      let arcRun = runFaces(gt, tmArcface, gpu, model, kept)
      echoRun "ARCFACE", arcRun
      echo "RESULT gpu=", $gpu, " iou_switches=", iouRun.score.switches,
           " arcface_switches=", arcRun.score.switches,
            " arcface_reids=", arcRun.rep.reids,
           " arcface_falseMerges=", arcRun.falseMerges
      check iouRun.score.switches >= 2
      check arcRun.score.switches < iouRun.score.switches
      check arcRun.rep.backend != ""
      check not arcRun.rep.disabled
      check arcRun.falseMerges == 0

    test "cosine distributions":
      let ff = ffmpegPath()
      let tmp = getTempDir() / ("hc-reidfx-frames-" & $getCurrentProcessId())
      removeDir(tmp)
      createDir(tmp)
      defer:
        try: removeDir(tmp)
        except OSError: discard
      let be = if gpu == gcCuda: CUDA else: CPU
      var emb = openReidEmbedder(model, be)
      check not emb.disabled
      let f = gt.height / DetH
      var rectEmb: seq[tuple[id: string, seg: int, v: seq[float32]]]
      var yuEmb: seq[tuple[id: string, seg: int, v: seq[float32]]]
      for si, seg in gt.segments:
        let ts = [seg.t0 + gt.guard + 0.5, (seg.t0 + seg.t1) / 2.0, seg.t1 - 0.5]
        for t in ts:
          let fr = grabFrame(ff, clipRel, t, tmp)
          check fr.w > 0
          if fr.w == 0: continue
          var px = fr.px
          let view = BgrView(data: addr px[0], stride: fr.w * 3,
                             width: fr.w, height: DetH)
          for r in seg.rects:
            let box = FaceRect(x: int(float(r.x) / f), y: int(float(r.y) / f),
                               width: int(float(r.w) / f),
                               height: int(float(r.h) / f), confidence: 1.0)
            let v = emb.embedFace(view, box)
            check v.len > 0
            if v.len > 0: rectEmb.add (r.id, si, v)
          # YuNet box nearest this timestamp from the faces() run
          var best = -1
          var bd = 1e9
          for i, fr2 in kept:
            if abs(fr2.timestamp - t) < bd:
              bd = abs(fr2.timestamp - t)
              best = i
          if best >= 0 and bd < 0.6:
            for d in kept[best].faces:
              let c = toSourceCentre(gt, d.x, d.y, d.width, d.height)
              let id = identityAt(gt, kept[best].timestamp, c.cx, c.cy)
              if id.len == 0: continue
              let v = emb.embedFace(view, FaceRect(x: d.x, y: d.y,
                                    width: d.width, height: d.height,
                                    confidence: d.confidence))
              if v.len > 0: yuEmb.add (id, si, v)
      for (label, set) in [("tile-rect", rectEmb), ("yunet-box", yuEmb)]:
        var same, cross: seq[float]
        for i in 0 ..< set.len:
          for j in i + 1 ..< set.len:
            let c = cosineSimilarity(set[i].v, set[j].v)
            if set[i].id == set[j].id: same.add c else: cross.add c
        echo "COSINE ", label, " same-identity ", stats(same)
        echo "COSINE ", label, " cross-identity ", stats(cross)
        check same.len > 0 and cross.len > 0
        if same.len > 0 and cross.len > 0:
          check median(same) > median(cross)
