import std/[unittest, math, strutils]
import ml/facedetect
import ml/yunet_decode

type Grid = object
  cls, obj, bbox: array[3, seq[float32]]

proc newGrid(padW, padH: int): Grid =
  for i, s in [8, 16, 32]:
    let n = (padW div s) * (padH div s)
    result.cls[i] = newSeq[float32](n)
    result.obj[i] = newSeq[float32](n)
    result.bbox[i] = newSeq[float32](n * 4)

proc setCell(g: var Grid, si, cols, r, c: int, cls, obj, bx, by, bw, bh: float32) =
  let idx = r * cols + c
  g.cls[si][idx] = cls
  g.obj[si][idx] = obj
  g.bbox[si][idx*4+0] = bx
  g.bbox[si][idx*4+1] = by
  g.bbox[si][idx*4+2] = bw
  g.bbox[si][idx*4+3] = bh

proc run(g: var Grid, padW, padH, w, h: int): seq[FaceRect] =
  var cls, obj, bbox: array[3, ptr UncheckedArray[float32]]
  for i in 0 .. 2:
    cls[i] = cast[ptr UncheckedArray[float32]](addr g.cls[i][0])
    obj[i] = cast[ptr UncheckedArray[float32]](addr g.obj[i][0])
    bbox[i] = cast[ptr UncheckedArray[float32]](addr g.bbox[i][0])
  decodeYuNet(cls, obj, bbox, padW, padH, w, h)

suite "yunet preprocess":
  test "paddedDims":
    check paddedDims(853, 480) == (864, 480)
    check paddedDims(320, 320) == (320, 320)
    check paddedDims(1, 1) == (32, 32)

  test "preprocessBgr layout and padding":
    var img = newSeq[uint8](12 * 2)
    for y in 0 .. 1:
      for i in 0 .. 11:
        img[y*12 + i] = if i < 9: uint8(y*50 + i + 1) else: 0xFF'u8
    var dst: seq[float32]
    let (pw, ph) = preprocessBgr(addr img[0], 3, 2, 12, dst)
    check (pw, ph) == (32, 32)
    check dst.len == 3 * 32 * 32
    let plane = 32 * 32
    for y in 0 .. 1:
      for x in 0 .. 2:
        for ch in 0 .. 2:
          check dst[ch*plane + y*32 + x] == float32(y*50 + x*3 + ch + 1)
    check dst[3] == 0.0'f32
    check dst[2*32] == 0.0'f32
    check dst[plane + 31] == 0.0'f32
    for v in dst: check v != 255.0'f32

  test "no realloc on reuse":
    var img = newSeq[uint8](9 * 4)
    var dst: seq[float32]
    discard preprocessBgr(addr img[0], 3, 1, 9, dst)
    let p = cast[int](addr dst[0])
    discard preprocessBgr(addr img[0], 3, 1, 9, dst)
    check cast[int](addr dst[0]) == p

suite "yunet decode":
  test "single face":
    var g = newGrid(64, 64)
    g.setCell(0, 8, 3, 4, 0.9, 0.9, 0.5, 0.5, ln(4.0'f32), ln(5.0'f32))
    let f = run(g, 64, 64, 64, 64)
    check f.len == 1
    check f[0].x == 20
    check f[0].y == 8
    check f[0].width == 32
    check f[0].height == 40
    check abs(f[0].confidence - 0.9) < 1e-3
    check f[0].angle == 0

  test "overlap suppressed":
    var g = newGrid(64, 64)
    g.setCell(0, 8, 3, 4, 0.9, 0.9, 0, 0, ln(4.0'f32), ln(4.0'f32))
    g.setCell(0, 8, 3, 5, 0.8, 0.8, 0, 0, ln(4.0'f32), ln(4.0'f32))
    let f = run(g, 64, 64, 64, 64)
    check f.len == 1
    check abs(f[0].confidence - 0.9) < 1e-3

  test "disjoint both survive":
    var g = newGrid(64, 64)
    g.setCell(0, 8, 1, 1, 0.9, 0.9, 0, 0, ln(1.0'f32), ln(1.0'f32))
    g.setCell(0, 8, 6, 6, 0.8, 0.8, 0, 0, ln(1.0'f32), ln(1.0'f32))
    check run(g, 64, 64, 64, 64).len == 2

  test "below threshold dropped":
    var g = newGrid(64, 64)
    g.setCell(0, 8, 3, 4, 0.5, 0.5, 0.5, 0.5, ln(4.0'f32), ln(5.0'f32))
    check run(g, 64, 64, 64, 64).len == 0

  test "clipping and outside":
    var g = newGrid(64, 64)
    g.setCell(0, 8, 3, 4, 0.9, 0.9, 0.5, 0.5, ln(4.0'f32), ln(5.0'f32))
    var f = run(g, 64, 64, 40, 40)
    check f.len == 1
    check f[0].x == 20
    check f[0].width == 20
    var g2 = newGrid(64, 64)
    g2.setCell(0, 8, 3, 7, 0.9, 0.9, 0, 0, ln(4.0'f32), ln(4.0'f32))
    check run(g2, 64, 64, 40, 40).len == 0

  test "out of range cls/obj are clamped":
    var g = newGrid(64, 64)
    g.setCell(0, 8, 3, 4, 7.0, 3.0, 0.5, 0.5, ln(4.0'f32), ln(5.0'f32))
    let f = run(g, 64, 64, 64, 64)
    check f.len == 1
    check f[0].confidence <= 1.0

suite "nmsGreedy":
  test "topK":
    let boxes = @[(x: 0'f32, y: 0'f32, w: 10'f32, h: 10'f32, score: 0.9'f32),
                  (x: 100'f32, y: 100'f32, w: 10'f32, h: 10'f32, score: 0.8'f32)]
    check nmsGreedy(boxes, 0.3, 1).len == 1
    check nmsGreedy(boxes, 0.3, 5).len == 2

suite "yunet output size validation":
  test "matching counts pass":
    # 64x64: stride 8 -> 64 cells, 16 -> 16, 32 -> 4
    check yunetCountMismatch([64, 16, 4, 64, 16, 4, 256, 64, 16], 64, 64) == ""

  test "fixed-size model (wrong cell count) is rejected":
    let r = yunetCountMismatch([6400, 1600, 400, 6400, 1600, 400,
                                25600, 6400, 1600], 64, 64)
    check r.len > 0
    check "cls_8" in r

  test "wrong bbox count is rejected":
    check "bbox_16" in yunetCountMismatch([64, 16, 4, 64, 16, 4, 256, 16, 16], 64, 64)

  test "too few outputs is rejected":
    check yunetCountMismatch([64, 16, 4], 64, 64).len > 0
