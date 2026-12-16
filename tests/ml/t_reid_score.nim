import std/[unittest, json, tables, os]
import ./reid_score

proc mkGt(): GroundTruth =
  GroundTruth(width: 1280, height: 720, detectHeight: 480, guard: 0.6,
    cuts: @[6.4],
    segments: @[
      GtSegment(t0: 0, t1: 6.4, rects: @[
        GtRect(id: "A", x: 80, y: 180, w: 360, h: 360),
        GtRect(id: "B", x: 840, y: 180, w: 360, h: 360)]),
      GtSegment(t0: 6.4, t1: 12, rects: @[
        GtRect(id: "A", x: 840, y: 180, w: 360, h: 360),
        GtRect(id: "B", x: 80, y: 180, w: 360, h: 360)])])

proc seqObs(id: string, tracks: seq[int]): seq[Obs] =
  for i, t in tracks:
    result.add (t: float(i), gt: id, track: t)

suite "reid_score":
  test "one switch and two fragments":
    let s = scoreObservations(seqObs("A", @[0, 0, 0, 1, 1]))
    check s.perIdentity["A"] == 1
    check s.fragments["A"] == 2
    check s.switches == 1
    check s.observations == 5

  test "returning to an old id is still a switch":
    check scoreObservations(seqObs("A", @[0, 1, 0])).switches == 2

  test "negative tracks are skipped":
    let s = scoreObservations(seqObs("A", @[0, -1, 0]))
    check s.switches == 0
    check s.observations == 2

  test "interleaved identities and unsorted input":
    var obs: seq[Obs]
    obs.add (t: 3.0, gt: "A", track: 1)
    obs.add (t: 1.0, gt: "B", track: 5)
    obs.add (t: 0.0, gt: "A", track: 0)
    obs.add (t: 2.0, gt: "B", track: 5)
    obs.add (t: 4.0, gt: "A", track: 1)
    let s = scoreObservations(obs)
    check s.perIdentity["A"] == 1
    check s.perIdentity["B"] == 0
    check s.switches == 1
    check s.fragments["B"] == 1

  test "empty identity observations are ignored":
    var obs: seq[Obs]
    obs.add (t: 0.0, gt: "", track: 3)
    let s = scoreObservations(obs)
    check s.observations == 0
    check s.switches == 0

  test "identityAt guard window and rects":
    let gt = mkGt()
    check identityAt(gt, 0.3, 200, 300) == ""     # guard window
    check identityAt(gt, 1.0, 200, 300) == "A"
    check identityAt(gt, 1.0, 1000, 300) == "B"
    check identityAt(gt, 1.0, 600, 300) == ""     # outside every rect
    check identityAt(gt, 6.5, 200, 300) == ""     # guard after cut
    check identityAt(gt, 7.5, 200, 300) == "B"    # swapped
    check identityAt(gt, 7.5, 1000, 300) == "A"
    check identityAt(gt, 30.0, 200, 300) == ""    # after the last segment

  test "toSourceCentre scales by 1.5":
    let c = toSourceCentre(mkGt(), 100, 40, 20, 20)
    check c.cx == 165.0
    check c.cy == 75.0

  test "scoreHarnessJson object and bare array forms":
    let gt = mkGt()
    # detection space: A tile centre (260,360)/1.5 = (173,240); B (1020,360)/1.5 = (680,240)
    let frames = parseJson("""[
      {"timestamp": 1.0, "faces": [
        {"x": 163, "y": 230, "width": 20, "height": 20, "trackId": 0},
        {"x": 670, "y": 230, "width": 20, "height": 20, "trackId": 1}]},
      {"timestamp": 2.0, "faces": [
        {"x": 163, "y": 230, "width": 20, "height": 20, "trackId": 2},
        {"x": 670, "y": 230, "width": 20, "height": 20},
        {"x": 400, "y": 10, "width": 20, "height": 20, "trackId": 9}]}
    ]""")
    for h in [frames, %*{"frames": frames}]:
      let s = scoreHarnessJson(gt, h)
      check s.perIdentity["A"] == 1
      check s.perIdentity["B"] == 0
      check s.switches == 1
      check s.unassigned == 1
      check s.observations == 3

  test "loadGroundTruth round trip":
    let p = getTempDir() / "reid_gt_roundtrip.json"
    writeFile(p, """{"width":1280,"height":720,"detectHeight":480,"guard":0.6,
      "cuts":[6.4],"segments":[{"t0":0,"t1":6.4,"rects":[
      {"id":"A","x":80,"y":180,"w":360,"h":360}]}]}""")
    let gt = loadGroundTruth(p)
    removeFile(p)
    check gt.width == 1280
    check gt.detectHeight == 480
    check gt.guard == 0.6
    check gt.cuts == @[6.4]
    check gt.segments.len == 1
    check gt.segments[0].rects[0].id == "A"
    check gt.segments[0].rects[0].w == 360
