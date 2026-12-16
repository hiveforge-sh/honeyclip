import std/[unittest, os, strutils]
import ../../src/ml/gpu_runtime
import ../../src/ml/modelcache
import ../../src/ml/detector
import ../../src/ml/backend
import ../../src/tracking/embeddings
import ../../src/tracking/types
import ../../src/tracking/reid_embed
import ../../src/ml/facedetect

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

  var
    facCalls = 0
    factoryFail: set[GpuBackend]
    runCalls = 0
    runFail: set[GpuBackend]
    failAfter = 1
  proc lbl(b: GpuBackend): string =
    case b
    of CUDA: "CUDA"
    of CoreML: "CoreML"
    of CPU: "CPU"
  proc fakeFactory(path: string, b: GpuBackend): FaceEmbedder =
    inc facCalls
    if b in factoryFail:
      raise newException(EmbeddingError, "no " & lbl(b))
    FaceEmbedder(backend: b)
  proc fakeRun(e: FaceEmbedder, v: BgrView, box: FaceRect): seq[float32] =
    inc runCalls
    if e.backend in runFail and runCalls > failAfter:
      raise newException(EmbeddingError, "boom " & lbl(e.backend))
    result = newSeq[float32](512)
    result[0] = 1.0'f32
  proc resetFakes() =
    facCalls = 0; factoryFail = {}; runCalls = 0; runFail = {}; failAfter = 1
  var fbuf = newSeq[uint8](64 * 64 * 3)
  let fview = BgrView(data: addr fbuf[0], stride: 192, width: 64, height: 64)
  let fbox = FaceRect(x: 10, y: 10, width: 30, height: 30)

  suite "reid embedder fallback":
    test "warm-up runs once at open and openSeconds is set":
      resetFakes()
      var r = openReidEmbedder("m", CPU, fakeFactory, fakeRun)
      check runCalls == 1
      check r.openSeconds >= 0.0
      check not r.recovered and not r.disabled and r.notices.len == 0
      check r.embedFace(fview, fbox).len == 512
      check runCalls == 2

    test "warm-up failure on CUDA falls back to CPU (embedding on CPU)":
      resetFakes(); runFail = {CUDA}; failAfter = 0
      let r = openReidEmbedder("m", CUDA, fakeFactory, fakeRun)
      check r.backend == CPU
      check r.recovered and not r.disabled
      check r.notices == @["ArcFace: CUDA session failed (warm-up: boom CUDA); embedding on CPU"]

    test "open failure on CUDA continues on CPU (embedding on CPU)":
      resetFakes(); factoryFail = {CUDA}
      let r = openReidEmbedder("m", CUDA, fakeFactory, fakeRun)
      check r.backend == CPU and r.recovered and not r.disabled
      check r.notices == @["ArcFace: CUDA session failed (no CUDA); embedding on CPU"]

    test "run failure on CUDA retries on CPU and stays sticky (retrying on CPU)":
      resetFakes(); runFail = {CUDA}
      var r = openReidEmbedder("m", CUDA, fakeFactory, fakeRun)
      check r.backend == CUDA
      let e1 = r.embedFace(fview, fbox)
      check e1.len == 512
      check r.backend == CPU and r.recovered and not r.disabled
      check r.notices == @["ArcFace: CUDA embedding failed (boom CUDA); retrying on CPU"]
      let calls = facCalls
      check r.embedFace(fview, fbox).len == 512
      check facCalls == calls
      check r.notices.len == 1

    test "open failure on CPU disables with IoU-only notice (continuing with IoU-only tracking)":
      resetFakes(); factoryFail = {CPU}
      var r = openReidEmbedder("m", CPU, fakeFactory, fakeRun)
      check r.disabled and not r.recovered
      check r.notices == @["ArcFace: embedding failed on CPU (no CPU); continuing with IoU-only tracking"]
      check r.embedFace(fview, fbox).len == 0

    test "CUDA run fails and the CPU reopen fails: disabled":
      resetFakes(); runFail = {CUDA}
      var r = openReidEmbedder("m", CUDA, fakeFactory, fakeRun)
      factoryFail = {CPU}
      check r.embedFace(fview, fbox).len == 0
      check r.disabled
      check r.notices[^1] == "ArcFace: embedding failed on CPU (no CPU); continuing with IoU-only tracking"

    test "run failure on CPU disables, recovered stays false":
      resetFakes(); runFail = {CPU}
      var r = openReidEmbedder("m", CPU, fakeFactory, fakeRun)
      check r.embedFace(fview, fbox).len == 0
      check r.disabled and not r.recovered
      check r.notices == @["ArcFace: embedding failed on CPU (boom CPU); continuing with IoU-only tracking"]

    test "requested CPU and all ok: no notices, not recovered":
      resetFakes()
      let r = openReidEmbedder("m", CPU, fakeFactory, fakeRun)
      check r.backend == CPU and r.requested == CPU
      check not r.recovered and r.notices.len == 0

    test "embedFnFor never raises after disable":
      resetFakes(); runFail = {CPU}
      var r = openReidEmbedder("m", CPU, fakeFactory, fakeRun)
      let fn = embedFnFor(addr r)
      check fn(fview, fbox).len == 0
      check fn(fview, fbox).len == 0
      check r.disabled

  removeDir(modelsTmp)
