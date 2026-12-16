import std/[unittest, os, strutils, options]
import ../../src/ffmpeg
import ../../src/facecache
import ../../src/analyze/faces
import ../../src/tracking/tracker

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

  test "re-ID config tag changes with the thresholds":
    var c = defaultReidConfig()
    let t0 = reidConfigTag(c)
    c.reidThreshold += 0.1
    check reidConfigTag(c) != t0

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
