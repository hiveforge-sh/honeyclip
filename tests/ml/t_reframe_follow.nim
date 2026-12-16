import std/unittest
import ../../src/analyze/faces
import ../../src/reframe/follow
import ../../src/reframe/crop

proc face(id, x, w: int): FaceDetection =
  FaceDetection(x: x, y: 10, width: w, height: w, trackId: id, stable: true)

suite "reframe follow-the-track selection":
  test "first sample picks the larger tracked face and sets the target":
    var st = initFollowState()
    let fs = @[face(1, 10, 40), face(2, 200, 80)]
    check chooseFace(st, fs, 0.0) == 1
    check st.target == 2

  test "target present but smaller keeps the target (no snap to largest)":
    var st = initFollowState()
    discard chooseFace(st, @[face(1, 10, 40), face(2, 200, 80)], 0.0)
    check chooseFace(st, @[face(1, 10, 100), face(2, 200, 60)], 1.0) == 1
    check st.target == 2

  test "target missing: hold 0.5 s then switch to the largest face":
    var st = initFollowState()
    discard chooseFace(st, @[face(1, 10, 40), face(2, 200, 80)], 9.0)
    let other = @[face(1, 10, 40), face(3, 300, 60)]
    check chooseFace(st, other, 10.0) == -1
    check chooseFace(st, other, 10.4) == -1
    check chooseFace(st, other, 10.5) == 1
    check st.target == 3

  test "target reappearing within the hold resets missingSince":
    var st = initFollowState()
    discard chooseFace(st, @[face(2, 200, 80)], 9.0)
    check chooseFace(st, @[face(1, 10, 40)], 10.0) == -1
    check st.missingSince == 10.0
    check chooseFace(st, @[face(1, 10, 40), face(2, 200, 80)], 10.3) == 1
    check st.missingSince < 0.0
    check st.target == 2

  test "untracked faces follow the largest face each sample":
    var st = initFollowState()
    check chooseFace(st, @[face(-1, 10, 40), face(-1, 200, 80)], 0.0) == 1
    check chooseFace(st, @[face(-1, 10, 90), face(-1, 200, 80)], 1.0) == 0

  test "empty faces return -1 and leave the state unchanged":
    var st = initFollowState()
    discard chooseFace(st, @[face(2, 200, 80)], 0.0)
    let before = st
    check chooseFace(st, @[], 5.0) == -1
    check st == before

  test "follow is by identity: the target moved to the other side after a cut":
    var st = initFollowState()
    discard chooseFace(st, @[face(1, 10, 80), face(2, 400, 50)], 0.0)
    check st.target == 1
    # after the cut, track 1 sits at the right and is now the smaller face
    check chooseFace(st, @[face(2, 10, 80), face(1, 400, 50)], 2.0) == 1

  test "largest-face tie picks the first":
    var st = initFollowState()
    check chooseFace(st, @[face(4, 10, 50), face(5, 200, 50)], 0.0) == 0

suite "reframe tracking params":
  test "tracking on always carries the native cut score threshold":
    var p = FaceAnalysisParams()
    applyTracking(p, tmArcface, "m.onnx", "file:abc")
    check p.track == tmArcface
    check p.cutScoreThreshold == DefaultCutScore
    check p.arcfacePath == "m.onnx" and p.arcfaceId == "file:abc"
    var q = FaceAnalysisParams()
    applyTracking(q, tmIou, "", "")
    check q.cutScoreThreshold == DefaultCutScore
    var o = FaceAnalysisParams()
    applyTracking(o, tmOff, "", "")
    check o.track == tmOff and o.cutScoreThreshold == 0.0

  test "faces() default detection height is reframe's DetectHeight (IN-02)":
    check DetectHeight == 480
    check defaultFaceParams().targetHeight == DetectHeight.int32
