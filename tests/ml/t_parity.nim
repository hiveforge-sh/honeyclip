import std/[unittest, strutils]
import ml/facedetect
import ml/parity

proc fr(x, y, w, h: int, c = 0.9): FaceRect =
  FaceRect(x: x, y: y, width: w, height: h, confidence: c, angle: 0)

suite "parity":
  let a = @[fr(10, 10, 200, 240, 0.9), fr(400, 100, 160, 160, 0.8)]
  test "identical":
    check facesMatch(a, a).ok
  test "order independent":
    check facesMatch(a, @[a[1], a[0]]).ok
  test "edge off by 2 ok":
    check facesMatch(a, @[fr(12, 10, 200, 240, 0.9), a[1]]).ok
  test "edge off by 3 fails":
    let r = facesMatch(a, @[fr(13, 10, 200, 240, 0.9), a[1]])
    check not r.ok
    check "edge" in r.why
  test "score diff":
    let r = facesMatch(a, @[fr(10, 10, 200, 240, 0.93), a[1]])
    check not r.ok
    check "score" in r.why
  test "count":
    let r = facesMatch(a, @[a[0]])
    check not r.ok
    check "count" in r.why
  test "empty":
    check facesMatch(@[], @[]).ok
  test "iou":
    check iouRect(a[0], a[0]) == 1.0
    check iouRect(fr(0, 0, 10, 10), fr(100, 100, 10, 10)) == 0.0
