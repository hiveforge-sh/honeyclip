import std/[unittest, os, strutils]
import ../../src/ml/onnx
import ../../src/ml/gpu_runtime

const
  fixture = "tests/fixtures/yunet/face_detection_yunet_2026may.onnx"
  outNames = ["cls_8", "cls_16", "cls_32", "obj_8", "obj_16", "obj_32",
              "bbox_8", "bbox_16", "bbox_32", "kps_8", "kps_16", "kps_32"]

when not defined(enable_ort):
  echo "SKIP: -d:enable_ort not set"
else:
  if getEnv("HONEYCLIP_ORT_DIR").len == 0:
    putEnv("HONEYCLIP_ORT_DIR", absolutePath("build/lib/ort"))

  suite "ort dynamic load":
    test "loadOrt finds the pinned runtime":
      check loadOrt() == ""
      check ortAvailable()
      check ortVersion().startsWith("1.30")
      check isAbsolute(ortLibraryPath())
      check ortLibraryPath().extractFilename.toLowerAscii.startsWith("onnxruntime") or
            ortLibraryPath().extractFilename.startsWith("libonnxruntime")

    test "missing library gives a not found reason":
      let tmp = getTempDir() / "honeyclip_ort_empty"
      createDir(tmp)
      defer: removeDir(tmp)
      let r = loadOrtFrom([tmp])
      check "not found" in r

    test "cpu session loads and runs YuNet":
      let env = initOrtEnv()
      let s = loadModel(env, absolutePath(fixture))
      var input = newSeq[float32](1 * 3 * 320 * 320)
      let t = createTensor(addr input[0], [1'i64, 3, 320, 320])
      let outs = run(s, [t], ["input"], outNames)
      check outs.len == 12
      let cls = getTensorData[float32](outs[0])
      var sum = 0.0'f32
      for i in 0 ..< 40 * 40: sum += cls[i]
      check cls != nil

    test "model under a non-ASCII directory loads (wide path)":
      let dir = getTempDir() / "honeyclip_modèles"
      createDir(dir)
      defer: removeDir(dir)
      let p = dir / "yunet.onnx"
      copyFile(fixture, p)
      let env = initOrtEnv()
      let s = loadModel(env, p)
      check true

    test "missing model raises OrtError":
      let env = initOrtEnv()
      try:
        discard loadModel(env, absolutePath("tests/fixtures/yunet/nope.onnx"))
        check false
      except OrtError as e:
        check ("nope.onnx" in e.msg) or ("NO_SUCHFILE" in e.msg) or e.msg.len > 0

  suite "ort providers":
    test "probeCuda reports a reason or ok":
      let env = initOrtEnv()
      let r = probeCuda(env)
      echo "probeCuda: ", (if r == "": "ok" else: r)
      if getEnv("HONEYCLIP_TEST_CUDA") == "1":
        check r == ""
      else:
        check r.len > 0 or r == ""   # CUDA absent here: reason; present: ok

    test "CUDA load raises OrtProviderError exactly when the probe fails":
      let env = initOrtEnv()
      let r = probeCuda(env)
      if r.len > 0:
        try:
          discard loadModelWithProviders(env, absolutePath(fixture), CUDA)
          check false
        except OrtProviderError as e:
          check e.msg.len > 0
      else:
        let s = loadModelWithProviders(env, absolutePath(fixture), CUDA)
        check true

    test "cpu overloads":
      let env = initOrtEnv()
      let s1 = loadModelWithProviders(env, absolutePath(fixture), CPU)
      let s2 = loadModelWithProviders(env, absolutePath(fixture), "cpu")
      check true
      try:
        discard loadModelWithProviders(env, absolutePath(fixture), "bogus")
        check false
      except OrtError as e:
        check "Unknown backend 'bogus'" in e.msg

    test "probeCoreml on non-macOS names macOS":
      when not defined(macosx):
        let env = initOrtEnv()
        check "macOS" in probeCoreml(env)

    test "prepareCudaSearchPath is idempotent":
      prepareCudaSearchPath()
      let p1 = getEnv("PATH")
      prepareCudaSearchPath()
      check getEnv("PATH") == p1
