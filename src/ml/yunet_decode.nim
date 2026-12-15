## YuNet (opencv_zoo face_detection_yunet_2026may) preprocessing, output
## decoding and NMS. Pure code: no ONNX Runtime, no FFmpeg, no logging.

import std/[math, algorithm]
import ./facedetect

const
  YuNetScoreThreshold* = 0.6'f32
  YuNetNmsThreshold* = 0.3'f32
  YuNetTopK* = 5000
  YuNetDetectorId* = "yunet-2026may-s0.6-n0.3" ## goes into the face cache key
  YuNetInputName* = "input"
  YuNetOutputNames*: array[12, string] = [
    "cls_8", "cls_16", "cls_32",
    "obj_8", "obj_16", "obj_32",
    "bbox_8", "bbox_16", "bbox_32",
    "kps_8", "kps_16", "kps_32"]
  Strides = [8, 16, 32]
  MinBoxPx = 2.0'f32

proc paddedDims*(width, height: int): tuple[padW, padH: int] =
  ## Round each dimension up to a multiple of 32 (minimum 32).
  let w = max(width, 1)
  let h = max(height, 1)
  (((w - 1) div 32 + 1) * 32, ((h - 1) div 32 + 1) * 32)

proc preprocessBgr*(image: ptr uint8, width, height, stride: int,
                    dst: var seq[float32]): tuple[padW, padH: int] =
  ## BGR bytes -> float32 CHW (planes B,G,R), values 0..255, zero padded
  ## right/bottom. Reads only width*3 bytes per row for `height` rows.
  let (padW, padH) = paddedDims(width, height)
  let plane = padW * padH
  let total = 3 * plane
  if dst.len != total:
    dst.setLen(total)
  # padding must be zero on every call (buffer is reused across frames)
  for i in 0 ..< total:
    dst[i] = 0.0'f32
  if image != nil:
    let src = cast[ptr UncheckedArray[uint8]](image)
    for y in 0 ..< height:
      let row = y * stride
      for x in 0 ..< width:
        let o = y * padW + x
        let s = row + x * 3
        dst[o] = float32(src[s])
        dst[plane + o] = float32(src[s + 1])
        dst[2 * plane + o] = float32(src[s + 2])
  (padW, padH)

proc nmsGreedy*(boxes: seq[tuple[x, y, w, h, score: float32]],
                nmsThr: float32, topK: int): seq[int] =
  ## Greedy NMS (cv::dnn::NMSBoxes semantics): highest score first, a box is
  ## kept unless its IoU with an already kept box is > nmsThr; stops at topK.
  var order = newSeq[int](boxes.len)
  for i in 0 ..< boxes.len: order[i] = i
  order.sort(proc(a, b: int): int = cmp(boxes[b].score, boxes[a].score))
  result = @[]
  for i in order:
    if result.len >= topK: break
    let b = boxes[i]
    var keep = true
    for j in result:
      let k = boxes[j]
      let iw = min(b.x + b.w, k.x + k.w) - max(b.x, k.x)
      let ih = min(b.y + b.h, k.y + k.h) - max(b.y, k.y)
      if iw <= 0 or ih <= 0: continue
      let inter = iw * ih
      let uni = b.w * b.h + k.w * k.h - inter
      if uni > 0 and inter / uni > nmsThr:
        keep = false
        break
    if keep: result.add i

proc yunetCountMismatch*(counts: openArray[int], padW, padH: int): string =
  ## Validate the element counts of the 9 used outputs (cls_8..32, obj_8..32,
  ## bbox_8..32) against the padded input size. "" when they match, else a
  ## reason. decodeYuNet indexes the raw buffers, so a model with other
  ## shapes (e.g. a fixed 640x640 export via HONEYCLIP_FACE_MODEL) must be
  ## rejected before decoding.
  if counts.len < 9:
    return "YuNet model returned " & $counts.len & " outputs, expected at least 9"
  for si in 0 .. 2:
    let s = Strides[si]
    let cells = (padW div s) * (padH div s)
    let want = [cells, cells, 4 * cells]
    for k in 0 .. 2:
      let got = counts[k * 3 + si]
      if got != want[k]:
        return "YuNet output " & YuNetOutputNames[k * 3 + si] & " has " & $got &
               " elements, expected " & $want[k] & " for a " & $padW & "x" &
               $padH & " input (incompatible face model)"
  ""

proc decodeYuNet*(cls, obj, bbox: array[3, ptr UncheckedArray[float32]],
                  padW, padH, width, height: int,
                  scoreThr = YuNetScoreThreshold, nmsThr = YuNetNmsThreshold,
                  topK = YuNetTopK): seq[FaceRect] =
  ## Decode the 12-output YuNet heads into faces in unpadded frame coordinates.
  ## Rounding rule: x/y = floor of the clipped left/top edge (+1e-3 to absorb
  ## float32 error), width/height = round of the clipped size. Boxes whose
  ## clipped width or height is < 2 px are dropped. Angle is 0.
  var cand: seq[tuple[x, y, w, h, score: float32]] = @[]
  let fw = float32(width)
  let fh = float32(height)
  for si in 0 .. 2:
    let s = Strides[si]
    let cols = padW div s
    let rows = padH div s
    for r in 0 ..< rows:
      for c in 0 ..< cols:
        let idx = r * cols + c
        let cv = clamp(cls[si][idx], 0.0'f32, 1.0'f32)
        let ov = clamp(obj[si][idx], 0.0'f32, 1.0'f32)
        let score = sqrt(cv * ov)
        if not (score >= scoreThr): continue # also rejects NaN
        let b = idx * 4
        let cx = (float32(c) + bbox[si][b]) * float32(s)
        let cy = (float32(r) + bbox[si][b + 1]) * float32(s)
        let w = exp(clamp(bbox[si][b + 2], -10.0'f32, 10.0'f32)) * float32(s)
        let h = exp(clamp(bbox[si][b + 3], -10.0'f32, 10.0'f32)) * float32(s)
        let x0 = max(cx - w / 2, 0.0'f32)
        let y0 = max(cy - h / 2, 0.0'f32)
        let x1 = min(cx + w / 2, fw)
        let y1 = min(cy + h / 2, fh)
        if not (x1 - x0 >= MinBoxPx) or not (y1 - y0 >= MinBoxPx): continue
        cand.add (x: x0, y: y0, w: x1 - x0, h: y1 - y0, score: score)
  result = @[]
  for i in nmsGreedy(cand, nmsThr, topK):
    let b = cand[i]
    result.add FaceRect(x: int(floor(b.x + 1e-3'f32)), y: int(floor(b.y + 1e-3'f32)),
                        width: int(round(b.w)), height: int(round(b.h)),
                        confidence: float(b.score), angle: 0)
