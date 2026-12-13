import std/[unittest, os, strutils]
import checksums/sha2

const
  dir = "tests/fixtures/yunet"
  onnxSha = "ebafce4e3c118d6554634be5c27ab333b4c047a9a8c3faf1d7cf93101c22f0f0"

suite "phase 26 fixtures":
  test "yunet onnx matches pinned size and sha256":
    let p = dir / "face_detection_yunet_2026may.onnx"
    check fileExists(p)
    check getFileSize(p) == 229738
    var h = initSha_256()
    h.update(readFile(p))
    check ($h.digest()).toLowerAscii == onnxSha

  test "face frame is 320x320 BGR24":
    let p = dir / "face_320x320.bgr"
    check fileExists(p)
    check getFileSize(p) == 320 * 320 * 3
