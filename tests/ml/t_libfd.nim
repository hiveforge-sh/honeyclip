## libfacedetection finds the fixture face (the last-resort CPU detector).
## Needs -d:enable_ml (set by nimble when build/lib/libfacedetection.a exists).
import std/unittest

when defined(enable_ml):
  import ml/facedetect

  suite "libfacedetection fallback":
    test "finds the fixture face":
      let raw = readFile("tests/fixtures/yunet/face_320x320.bgr")
      check raw.len == 320 * 320 * 3
      var data = newSeq[uint8](raw.len)
      copyMem(addr data[0], unsafeAddr raw[0], raw.len)
      let faces = facedetect.detect(addr data[0], 320, 320, 960)
      check faces.len >= 1
      if faces.len >= 1:
        var best = faces[0]
        for f in faces:
          if f.confidence > best.confidence:
            best = f
        check best.confidence >= 0.5
        check best.x >= 0 and best.y >= 0
        check best.x + best.width <= 320
        check best.y + best.height <= 320
else:
  echo "SKIP: libfacedetection not built (-d:enable_ml absent)"
