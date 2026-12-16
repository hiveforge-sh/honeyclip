import std/[unittest, os, strutils]
import ../../src/ml/gpu_runtime
import ../../src/ml/modelcache
import ../../src/ml/detector
import ../../src/ml/backend
import ../../src/tracking/embeddings

const
  fixture = "tests/fixtures/yunet/face_detection_yunet_2026may.onnx"
  frame = "tests/fixtures/yunet/face_320x320.bgr"

when not defined(enable_ort):
  echo "SKIP: -d:enable_ort not set"
else:
  if getEnv("HONEYCLIP_ORT_DIR").len == 0:
    putEnv("HONEYCLIP_ORT_DIR", absolutePath("build/lib/ort"))
  let fixtureAbs = absolutePath(fixture)
  let realArc = getEnv("HONEYCLIP_ARCFACE_MODEL")
  let modelsTmp = getTempDir() / "honeyclip_t_embedder_models"
  removeDir(modelsTmp)
  createDir(modelsTmp)
  putEnv("HONEYCLIP_MODELS_DIR", modelsTmp)
  delEnv("HONEYCLIP_ARCFACE_MODEL")

  var downloadCalls = 0
  proc junkDownload(url, dest: string): bool =
    inc downloadCalls
    writeFile(dest, "junk junk junk")
    true
  proc countingDownload(url, dest: string): bool =
    inc downloadCalls
    false

  suite "arcface embedder":
    test "initEmbedder loads a valid onnx on CPU through provider loader":
      let e = initEmbedder(fixtureAbs, CPU)
      check e.embeddingDim == 512

    test "initEmbedder CUDA on a machine without CUDA raises EmbeddingError":
      if realProbes().cudaUsable() == "":
        echo "SKIP: CUDA usable here"
      else:
        expect EmbeddingError:
          discard initEmbedder(fixtureAbs, CUDA)

    test "missing model message points at --arcface auto, not garavv":
      try:
        discard initEmbedder("missing.onnx")
        check false
      except EmbeddingError as e:
        check "--arcface auto" in e.msg
        check "onnx/models" in e.msg
        check "garavv" notin e.msg

    test "resolve empty never downloads":
      downloadCalls = 0
      let r = resolveArcfaceModel("", countingDownload)
      check r.path == ""
      check r.err == ""
      check downloadCalls == 0

    test "resolve auto with junk download: checksum mismatch, no file left":
      downloadCalls = 0
      let r = resolveArcfaceModel("auto", junkDownload)
      check "checksum mismatch" in r.err
      check downloadCalls == 1
      var n = 0
      for f in walkDir(modelsTmp): inc n
      check n == 0

    test "resolve auto with env override skips download":
      putEnv("HONEYCLIP_ARCFACE_MODEL", fixtureAbs)
      defer: delEnv("HONEYCLIP_ARCFACE_MODEL")
      downloadCalls = 0
      let r = resolveArcfaceModel("auto", countingDownload)
      check r.err == ""
      check r.path == fixtureAbs
      check downloadCalls == 0

    test "resolve missing explicit path":
      let r = resolveArcfaceModel("C:/nope.onnx", countingDownload)
      check "ArcFace model not found" in r.err

    test "resolve existing explicit path":
      let r = resolveArcfaceModel(fixtureAbs, countingDownload)
      check r.err == ""
      check r.path == fixtureAbs

    test "preprocess emits raw RGB without normalization":
      var px = newSeq[uint8](3 * 4 * 4)
      for i in 0 ..< 16:
        px[i*3] = 10; px[i*3+1] = 20; px[i*3+2] = 30
      check ArcFaceRawInput
      # centre pixel: the margin-expanded square extends beyond a 4x4 image,
      # so the corner samples are zero padding (D-09)
      let t = preprocessFace(addr px[0], 0, 0, 4, 4, 12, 4, 4)
      let c = 56 * 112 + 56
      check t[c] == 30.0'f32
      check t[112*112 + c] == 20.0'f32
      check t[2*112*112 + c] == 10.0'f32

    test "preprocess golden: red square lands in R, margin is black":
      var img = newSeq[uint8](200 * 160 * 3)
      for yy in 40 .. 99:
        for xx in 60 .. 119:
          img[yy * 600 + xx * 3 + 2] = 255   # BGR: R
      let t = preprocessFace(addr img[0], 60, 40, 60, 60, 600, 200, 160)
      check t.len == 3 * 112 * 112
      let c = 56 * 112 + 56
      check t[c] >= 250'f32
      check t[112*112 + c] <= 5'f32
      check t[2*112*112 + c] <= 5'f32
      check t[0] < 5'f32            # corner: margin region, black
      for v in t:
        check v >= 0'f32 and v <= 255'f32

    test "preprocess out of bounds box pads with zero and does not crash":
      var img = newSeq[uint8](40 * 40 * 3)
      for i in 0 ..< img.len: img[i] = 200
      let t = preprocessFace(addr img[0], 0, 0, 20, 20, 120, 40, 40)
      check t.len == 3 * 112 * 112
      check t[0] == 0'f32           # top-left is outside the image
      check t[56 * 112 + 56] > 190'f32
      let u = preprocessFace(addr img[0], -500, -500, 20, 20, 120, 40, 40)
      check u.len == 3 * 112 * 112
      for v in u: check v == 0'f32

    test "preprocess crop is square: a 40x80 box is not stretched":
      var img = newSeq[uint8](300 * 200 * 3)
      for yy in 0 ..< 200:
        for xx in 100 .. 139:
          img[yy * 900 + xx * 3 + 2] = 255
      let t = preprocessFace(addr img[0], 100, 60, 40, 80, 900, 300, 200)
      var n = 0
      for ox in 0 ..< 112:
        if t[56 * 112 + ox] > 128'f32: inc n
      # side 80 * 1.3 = 104 -> 40 px stripe is 40 * 112 / 104 = 43.08 px
      check abs(n - 43) <= 2

    test "real ArcFace similarity (opt-in)":
      if realArc == "" or not fileExists(realArc):
        echo "SKIP: real ArcFace model (set HONEYCLIP_ARCFACE_MODEL)"
      else:
        putEnv("HONEYCLIP_FACE_MODEL", fixtureAbs)
        var det = openFaceDetector(gcCpu, allowDownload = false)
        let raw = readFile(frame)
        var bgr = newSeq[uint8](raw.len)
        for i in 0 ..< raw.len: bgr[i] = uint8(raw[i])
        let faces = det.detect(addr bgr[0], 320, 320, 960)
        check faces.len >= 1
        let f = faces[0]
        let emb = initEmbedder(realArc, CPU)
        let a = emb.extractEmbedding(addr bgr[0], f.x, f.y, f.width, f.height, 960, 320, 320)
        let b = emb.extractEmbedding(addr bgr[0], f.x, f.y, f.width, f.height, 960, 320, 320)
        check a.len == 512
        check cosineSimilarity(a, b) > 0.99
        if getEnv("HONEYCLIP_TEST_CUDA") == "1":
          # D-15: same crop, CPU vs CUDA embedding
          let embC = initEmbedder(realArc, CUDA)
          let c = embC.extractEmbedding(addr bgr[0], f.x, f.y, f.width, f.height, 960, 320, 320)
          let sim = cosineSimilarity(a, c)
          echo "arcface cpu-vs-cuda similarity: ", sim
          check sim > 0.99

  removeDir(modelsTmp)
