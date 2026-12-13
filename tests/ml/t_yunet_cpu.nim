import std/[unittest, os]
import ../../src/ml/onnx
import ../../src/ml/gpu_runtime
import ../../src/ml/facedetect
import ../../src/ml/yunet

const
  fixture = "tests/fixtures/yunet/face_detection_yunet_2026may.onnx"
  frame = "tests/fixtures/yunet/face_320x320.bgr"

when not defined(enable_ort):
  echo "SKIP: ONNX Runtime unavailable: -d:enable_ort not set"
else:
  if getEnv("HONEYCLIP_ORT_DIR").len == 0:
    putEnv("HONEYCLIP_ORT_DIR", absolutePath("build/lib/ort"))
  let reason = loadOrt()
  if reason.len > 0:
    echo "SKIP: ONNX Runtime unavailable: " & reason
  else:
    proc place(src: string, w, h, ox, oy: int): seq[uint8] =
      ## src is 320x320 BGR; returns w*h*3 gray canvas with src at (ox, oy)
      result = newSeq[uint8](w * h * 3)
      for i in 0 ..< result.len: result[i] = 128
      for y in 0 ..< 320:
        for x in 0 ..< 960:
          result[((y + oy) * w + ox) * 3 + x] = uint8(src[y * 960 + x])

    suite "yunet cpu":
      let env = initOrtEnv()
      var det = newYuNetDetector(env, absolutePath(fixture), CPU)
      let raw = readFile(frame)
      var bgr = newSeq[uint8](raw.len)
      for i in 0 ..< raw.len: bgr[i] = uint8(raw[i])

      test "finds the fixture face":
        let faces = det.detect(addr bgr[0], 320, 320, 960)
        check faces.len >= 1
        var big = faces[0]
        for f in faces:
          if f.height > big.height: big = f
        check big.confidence >= 0.6
        let cx = float(big.x) + float(big.width) / 2
        let cy = float(big.y) + float(big.height) / 2
        check cx > 320 * 0.2 and cx < 320 * 0.8
        check cy > 320 * 0.2 and cy < 320 * 0.8
        check big.height >= 48 and big.height <= 224

      test "gray frame has no faces":
        var g = newSeq[uint8](320 * 320 * 3)
        for i in 0 ..< g.len: g[i] = 128
        check det.detect(addr g[0], 320, 320, 960).len == 0

      test "face inside a padded 853x480 canvas":
        var c = place(raw, 853, 480, 10, 20)
        let faces = det.detect(addr c[0], 853, 480, 853 * 3)
        check faces.len >= 1

      test "deterministic and buffer reused":
        let a = det.detect(addr bgr[0], 320, 320, 960)
        let p1 = det.inputBufferAddr()
        let b = det.detect(addr bgr[0], 320, 320, 960)
        let p2 = det.inputBufferAddr()
        check a == b
        check p1 == p2
