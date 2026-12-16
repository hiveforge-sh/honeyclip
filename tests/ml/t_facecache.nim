import std/[unittest, os, strutils, options, json]
import ../../src/ffmpeg
import ../../src/av
import ../../src/ml/backend
import ../../src/util/bar
import ../../src/log
import ../../src/tracking/types
import ../../src/facecache
import ../../src/analyze/faces
import ../../src/tracking/tracker
import ../../src/ml/modelcache

let tb = AVRational(num: 30, den: 1)

proc tmpClip(tag: string): string =
  ## A throwaway file next to which .honeyclip/ is created
  let d = getTempDir() / ("hc-facecache-" & tag & "-" & $getCurrentProcessId())
  createDir(d)
  result = d / "clip.bin"
  writeFile(result, "not a video, only a cache key anchor")

suite "face cache v2":
  test "version is 2":
    check FACE_CACHE_VERSION == 2'u16

  test "v2 round trip keeps trackId and reid":
    let clip = tmpClip("rt")
    defer: removeDir(parentDir(clip))
    var f1 = CachedFace(x: 10, y: 20, width: 30, height: 40, confidence: 0.9'f32,
                        angle: 0, stable: true, trackId: 3, reid: true)
    var f2 = CachedFace(x: 1, y: 2, width: 3, height: 4, confidence: 0.5'f32,
                        angle: -90, stable: false, trackId: -1, reid: false)
    let data = @[FaceCacheEntry(frameIndex: 5, timestamp: 1.5'f32, faces: @[f1, f2])]
    writeFaceCache(data, clip, tb, "args")
    let got = readFaceCache(clip, tb, "args")
    check got.isSome
    let g = got.get()
    check g.len == 1
    check g[0].faces.len == 2
    check g[0].faces[0].trackId == 3
    check g[0].faces[0].reid == true
    check g[0].faces[1].trackId == -1
    check g[0].faces[1].reid == false
    check g[0].faces[0].x == 10
    check g[0].faces[1].angle == -90

  test "a v1 file at the cache path is a safe miss":
    let clip = tmpClip("v1")
    defer: removeDir(parentDir(clip))
    writeFaceCache(@[FaceCacheEntry(frameIndex: 0, timestamp: 0.0'f32,
                                    faces: @[CachedFace(x: 1)])], clip, tb, "v1")
    # locate the file just written and rewrite it in the v1 layout
    let dir = parentDir(clip) / ".honeyclip"
    var path = ""
    for f in walkFiles(dir / "*.bin"): path = f
    check path.len > 0
    var v1 = newString(0)
    v1.add "\x01\x00"                  # version 1 (uint16 LE)
    v1.add "\x01\x00\x00\x00"          # frameCount 1
    v1.add "\x00\x00\x00\x00"          # frameIndex
    v1.add "\x00\x00\x00\x00"          # timestamp
    v1.add "\x01\x00"                  # faceCount 1
    v1.add "\x01\x00\x01\x00\x01\x00\x01\x00"  # x y w h
    v1.add "\x00\x00\x00\x00"          # confidence
    v1.add "\x00\x00"                  # angle
    v1.add "\x01"                      # stable
    writeFile(path, v1)
    check readFaceCache(clip, tb, "v1").isNone

  test "FaceDetection defaults to untracked":
    let d = FaceDetection(x: 1)
    check d.trackId == -1
    check d.reid == false

suite "face cache key":
  test "tmOff key is the pre-phase string":
    var p = defaultFaceParams()
    check toCacheArgs(p, "yunet-test") ==
      "0,480,0.3,3,0.6,0.05,1.0,5.0,0.4,30,yunet-test"

  test "tmOff key ignores the cut threshold":
    var a = defaultFaceParams()
    var b = a
    b.cutScoreThreshold = 99.0
    check toCacheArgs(a, "d") == toCacheArgs(b, "d")

  test "tracking modes and model ids give distinct keys":
    var off = defaultFaceParams()
    var iou = off
    iou.track = tmIou
    var arc = off
    arc.track = tmArcface
    arc.arcfaceId = "m1"
    var arc2 = arc
    arc2.arcfaceId = "m2"
    let keys = [toCacheArgs(off, "d"), toCacheArgs(iou, "d"),
                toCacheArgs(arc, "d"), toCacheArgs(arc2, "d")]
    for i in 0 ..< keys.len:
      for j in i + 1 ..< keys.len:
        check keys[i] != keys[j]

  test "cut threshold changes the tracking key":
    var a = defaultFaceParams()
    a.track = tmIou
    var b = a
    b.cutScoreThreshold = a.cutScoreThreshold + 1.0
    check toCacheArgs(a, "d") != toCacheArgs(b, "d")

  test "tracking key carries the re-ID tag and the cut-score algorithm (WR-02)":
    var a = defaultFaceParams()
    a.track = tmArcface
    a.arcfaceId = "m1"
    let k = toCacheArgs(a, "d")
    check reidConfigTag(defaultReidConfig()) in k
    check (":cut=" & CutScoreAlgo & "@") in k
    check k.endsWith("@" & $DefaultCutScore)

  test "a cut threshold <= 0 means DefaultCutScore when tracking (IN-03)":
    var a = defaultFaceParams()
    a.track = tmIou
    a.cutScoreThreshold = 0.0
    check effectiveCutThreshold(a) == DefaultCutScore
    a.cutScoreThreshold = -1.0
    check effectiveCutThreshold(a) == DefaultCutScore
    var b = a
    b.cutScoreThreshold = DefaultCutScore
    check toCacheArgs(a, "d") == toCacheArgs(b, "d")
    a.cutScoreThreshold = 3.0
    check effectiveCutThreshold(a) == 3.0

  test "re-ID config tag changes with the thresholds":
    var c = defaultReidConfig()
    let t0 = reidConfigTag(c)
    c.reidThreshold += 0.1
    check reidConfigTag(c) != t0

suite "face cache write decision (CR-01)":
  test "only a working ArcFace run is cacheable under the ArcFace key":
    check trackingCacheable(tmOff, false, false)
    check trackingCacheable(tmIou, false, false)
    check trackingCacheable(tmArcface, true, false)
    check not trackingCacheable(tmArcface, false, false)  # never opened
    check not trackingCacheable(tmArcface, true, true)    # failed open / disabled mid-run

suite "foldCutScore":
  test "running maximum, returned and reset on a sampled frame":
    var run = 0.0
    check foldCutScore(run, 2.0, false) == 0.0
    check foldCutScore(run, 40.0, false) == 0.0
    check foldCutScore(run, 3.0, false) == 0.0
    check foldCutScore(run, 1.0, true) == 40.0
    check run == 0.0
    check foldCutScore(run, 0.0, true) == 0.0

  test "a sampled frame's own score counts":
    var run = 0.0
    check foldCutScore(run, 7.0, true) == 7.0

const media = "build/test-media/"

proc runFaces(clip: string, track: TrackMode, arcface = "",
              arcfaceId = ""): seq[FrameFaces] =
  ## faces() on a temp copy of a build/test-media clip (cache stays in the temp dir)
  if getEnv("HONEYCLIP_ORT_DIR").len == 0:
    putEnv("HONEYCLIP_ORT_DIR", absolutePath("build/lib/ort"))
  var p = defaultFaceParams()
  p.gpu = gcCpu
  p.track = track
  p.arcfacePath = arcface
  p.arcfaceId = arcfaceId
  let dir = getTempDir() / ("hc-faces-int-" & $getCurrentProcessId())
  createDir(dir)
  let work = dir / extractFilename(clip)
  if not fileExists(work): copyFile(clip, work)
  var container = av.open(work)
  defer: container.close()
  var b = initBar(BarType.none)
  faces(b, container, work, container.analysisRate(), p)

suite "faces() tracking (needs build/test-media)":
  let one = media & "face720_10s.mp4"
  let two = media & "face2speakers_28s.mp4"
  defer: removeDir(getTempDir() / ("hc-faces-int-" & $getCurrentProcessId()))

  test "single face: one track, none from cache, no embeds":
    if not fileExists(one):
      echo "SKIP: " & one & " missing"
    else:
      let res = runFaces(one, tmIou)
      let rep = lastTrackingStats()
      check rep.mode == tmIou
      check not rep.fromCache
      check rep.found == 1
      check rep.stats.embedCalls == 0
      var ids: seq[int]
      for f in res:
        for d in f.faces:
          check d.trackId >= 0
          if d.trackId notin ids: ids.add d.trackId
      check ids.len == 1
      let again = runFaces(one, tmIou)
      let rep2 = lastTrackingStats()
      check rep2.fromCache
      check rep2.found == 1
      check again.len == res.len

  test "two speakers: exactly the three hard cuts are flagged":
    if not fileExists(two):
      echo "SKIP: " & two & " missing"
    else:
      let truth = parseFile(media & "face2speakers_28s.json")
      discard runFaces(two, tmIou)
      let rep = lastTrackingStats()
      check rep.stats.cutSamples == truth["cuts"].len
      check rep.stats.cutSamples == 3

  test "degraded ArcFace run is not cached; a later run retries ArcFace":
    if not fileExists(one):
      echo "SKIP: " & one & " missing"
    else:
      # Same clip copy (same dir, same cache), same model id for every run:
      # the first two runs have a broken model, the third a working one.
      let dir = getTempDir() / ("hc-faces-int-" & $getCurrentProcessId())
      createDir(dir)
      let bad = dir / "broken-arcface.onnx"
      writeFile(bad, "not an onnx model")
      discard runFaces(one, tmArcface, bad, "same-id")
      let r1 = lastTrackingStats()
      check not r1.fromCache
      check r1.disabled
      discard runFaces(one, tmArcface, bad, "same-id")
      let r2 = lastTrackingStats()
      check not r2.fromCache        # nothing was written under the ArcFace key
      check r2.disabled             # the embedder was opened (retried) again
      check r2.notices.len > 0
      let real = block:
        let e = getEnv("HONEYCLIP_ARCFACE_MODEL")
        if e.len > 0 and fileExists(e): e
        elif fileExists(modelsDir() / ArcFaceSpec.name): modelsDir() / ArcFaceSpec.name
        else: ""
      if real.len == 0:
        echo "SKIP (part): real ArcFace model not cached; working-model rerun skipped"
      else:
        discard runFaces(one, tmArcface, real, "same-id")
        let r3 = lastTrackingStats()
        check not r3.fromCache
        check not r3.disabled
        check r3.backend == "cpu"
        discard runFaces(one, tmArcface, real, "same-id")
        let r4 = lastTrackingStats()
        check r4.fromCache          # a working run IS cached

  test "tracking off leaves every trackId at -1":
    if not fileExists(two):
      echo "SKIP: " & two & " missing"
    else:
      let res = runFaces(two, tmOff)
      check lastTrackingStats().mode == tmOff
      for f in res:
        for d in f.faces:
          check d.trackId == -1

suite "native cut score":
  proc solid(v: uint8, w = 128, h = 72): seq[uint8] =
    result = newSeq[uint8](w * h * 3)
    for i in 0 ..< result.len: result[i] = v

  test "identical frames score 0, a hard cut scores high, a sustained step scores low":
    var a, b, c: Thumb
    var frameA = solid(30)
    var frameB = solid(220)
    sampleThumb(addr frameA[0], 128 * 3, 128, 72, a)
    sampleThumb(addr frameB[0], 128 * 3, 128, 72, b)
    sampleThumb(addr frameB[0], 128 * 3, 128, 72, c)
    var prevM = 0.0
    check cutFrameScore(a, a, false, prevM) == 0.0
    check cutFrameScore(a, a, true, prevM) == 0.0
    let cut = cutFrameScore(b, a, true, prevM)
    check cut > 50.0
    # the next frame is identical to the new shot: mafd drops back, score = 0
    check cutFrameScore(c, b, true, prevM) == 0.0
