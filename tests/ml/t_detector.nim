import std/[unittest, os, strutils]
import ../../src/ml/detector
import ../../src/ml/backend
import ../../src/ml/gpu_runtime
import ../../src/ml/modelcache
import ../../src/ml/facedetect
import ../../src/ml/onnx
import ../../src/ml/yunet

const
  fixture = "tests/fixtures/yunet/face_detection_yunet_2026may.onnx"
  frame = "tests/fixtures/yunet/face_320x320.bgr"

suite "nvidia-smi device name (WR-06)":
  test "accepted only on exit 0 with a plausible name":
    check deviceNameFrom("NVIDIA GeForce RTX 3090 Ti\r\n", 0) == "NVIDIA GeForce RTX 3090 Ti"
    check deviceNameFrom("\nNVIDIA RTX A4000\nNVIDIA RTX A2000\n", 0) == "NVIDIA RTX A4000"
    check deviceNameFrom("NVIDIA GeForce RTX 3090 Ti", 9) == ""
    check deviceNameFrom("NVIDIA-SMI has failed because it couldn't communicate " &
                         "with the NVIDIA driver. Make sure that the latest NVIDIA " &
                         "driver is installed and running.", 9) == ""
    check deviceNameFrom("NVIDIA-SMI has failed because it couldn't communicate " &
                         "with the NVIDIA driver.", 0) == ""
    check deviceNameFrom("No devices were found", 0) == ""
    check deviceNameFrom("[N/A]", 0) == ""
    check deviceNameFrom("", 0) == ""
    check deviceNameFrom("x".repeat(150), 0) == ""
    check deviceNameFrom("timed out\nError! timed out after 10s and was stopped", 124) == ""

when not defined(enable_ort):
  echo "SKIP: ONNX Runtime unavailable: -d:enable_ort not set"
else:
  if getEnv("HONEYCLIP_ORT_DIR").len == 0:
    putEnv("HONEYCLIP_ORT_DIR", absolutePath("build/lib/ort"))
  putEnv("HONEYCLIP_FACE_MODEL", absolutePath(fixture))

  proc okP(): Probes =
    Probes(ortLoaded: proc(): string = "",
           cudaUsable: proc(): string = "",
           coremlUsable: proc(): string = "",
           deviceName: "Fake GPU")
  proc cudaFails(why: string): Probes =
    result = okP()
    result.cudaUsable = proc(): string = why
  proc ortFails(why: string): Probes =
    result = okP()
    result.ortLoaded = proc(): string = why
  proc ensureOk(): EnsureResult = (true, absolutePath(fixture), "", false)
  proc ensureBad(): EnsureResult =
    (false, "", "download failed for face_detection_yunet_2026may.onnx: timeout", false)
  let libfdKind = when defined(enable_ml): dkLibfd else: dkNone

  suite "face detector facade":
    let raw = readFile(frame)
    var bgr = newSeq[uint8](raw.len)
    for i in 0 ..< raw.len: bgr[i] = uint8(raw[i])

    test "cpu -> yunet":
      let d = openFaceDetectorWith(gcCpu, okP(), ensureOk)
      check d.kind == dkYuNet
      check d.decision.backend == CPU
      check d.detectorId == "yunet-2026may-s0.6-n0.3"

    test "auto with failing cuda falls back to cpu yunet with notice":
      let d = openFaceDetectorWith(gcAuto, cudaFails("no cuDNN"), ensureOk)
      check d.kind == dkYuNet
      check d.decision.backend == CPU
      check "CUDA unavailable: no cuDNN" in d.logLines[0]
      check d.decision.fellBack
      check not d.decision.recovered  # CUDA never usable is not a recovery (WR-01)

    test "auto and cpu give identical results (SC-2)":
      var a = openFaceDetectorWith(gcAuto, cudaFails("none"), ensureOk)
      var c = openFaceDetectorWith(gcCpu, okP(), ensureOk)
      let ra = a.detect(addr bgr[0], 320, 320, 960)
      let rc = c.detect(addr bgr[0], 320, 320, 960)
      check ra.len >= 1
      check ra == rc

    test "ort failure falls back to libfd/none":
      let d = openFaceDetectorWith(gcAuto, ortFails("not found"), ensureOk)
      check d.kind == libfdKind
      var found = false
      for n in d.logLines:
        if "not found" in n and "libfacedetection" in n: found = true
      check found
      check d.detectorId == (if libfdKind == dkLibfd: "libfd-v3" else: "none")
      check not d.decision.recovered

    test "model download failure falls back with the reason":
      let d = openFaceDetectorWith(gcCpu, okP(), ensureBad)
      check d.kind == libfdKind
      var found = false
      for n in d.notices:
        if "download failed" in n: found = true
      check found
      check not d.decision.recovered

    test "explicit cuda with model failure raises":
      expect BackendUnavailable:
        discard openFaceDetectorWith(gcCuda, okP(), ensureBad)
      try:
        discard openFaceDetectorWith(gcCuda, okP(), ensureBad)
      except BackendUnavailable as e:
        check "download failed" in e.msg
        check e of FaceModelUnavailable  # no [gpu-failure], not retried (WR-03)
        check GpuFailureMarker notin fatalBackendMessage(e)

    test "explicit cuda with failing probe raises":
      expect BackendUnavailable:
        discard openFaceDetectorWith(gcCuda, cudaFails("x"), ensureOk)

    test "probe lies on auto: session failure falls back to cpu":
      let d = openFaceDetectorWith(gcAuto, okP(), ensureOk)
      when defined(windows) or defined(linux):
        # only meaningful where CUDA is absent; if CUDA works the session is CUDA
        if d.decision.fellBack:
          check d.kind == dkYuNet
          check d.decision.backend == CPU
          var found = false
          for n in d.notices:
            if "CUDA session failed" in n: found = true
          check found
      check d.kind == dkYuNet

    test "explicit cuda with lying probe raises":
      when defined(windows) or defined(linux):
        let d0 = openFaceDetectorWith(gcAuto, okP(), ensureOk)
        if d0.decision.fellBack:
          expect BackendUnavailable:
            discard openFaceDetectorWith(gcCuda, okP(), ensureOk)

    test "dkNone detect returns empty":
      var d = FaceDetector(kind: dkNone)
      check d.detect(addr bgr[0], 320, 320, 960).len == 0
      check d.detectorId == "none"

    test "lastBackendDecision tracks the last opened detector":
      let d = openFaceDetectorWith(gcAuto, cudaFails("zzz"), ensureOk)
      check lastBackendDecision() == d.decision

  # CR-04: failures raised from CreateSession (plain OrtError), not only from
  # the provider append (OrtProviderError), must follow D-03 / D-04.
  proc failOn(bad: set[GpuBackend], msg = "CUDA failure 35: driver too old"):
      SessionFactory =
    result = proc(path: string, b: GpuBackend): YuNetDetector =
      if b in bad: raise newException(OrtError, "ONNX Runtime error: " & msg)
      newYuNetDetector(sharedOrtEnv()[], path, b)

  suite "session failure fallback chain":
    when defined(windows) or defined(linux):
      test "auto: CreateSession OrtError on CUDA retries ONNX on CPU":
        let d = openFaceDetectorWith(gcAuto, okP(), ensureOk, failOn({CUDA}))
        check d.kind == dkYuNet
        check d.decision.backend == CPU
        check d.decision.fellBack
        check d.decision.recovered  # CUDA was tried in-process and failed (WR-01)
        check d.detectorId == "yunet-2026may-s0.6-n0.3"
        var found = false
        for n in d.notices:
          if "CUDA session failed" in n and "driver too old" in n: found = true
        check found

      test "explicit cuda: CreateSession OrtError raises BackendUnavailable":
        expect BackendUnavailable:
          discard openFaceDetectorWith(gcCuda, okP(), ensureOk, failOn({CUDA}))
        try:
          discard openFaceDetectorWith(gcCuda, okP(), ensureOk, failOn({CUDA}))
        except BackendUnavailable as e:
          check "driver too old" in e.msg
          check "--gpu cuda" in e.msg

      test "explicit cuda: OrtProviderError raises BackendUnavailable":
        let f: SessionFactory = proc(path: string, b: GpuBackend): YuNetDetector =
          raise newException(OrtProviderError, "cudnn64_9.dll missing")
        expect BackendUnavailable:
          discard openFaceDetectorWith(gcCuda, okP(), ensureOk, f)

      test "auto: CUDA and CPU sessions both fail -> libfacedetection":
        let d = openFaceDetectorWith(gcAuto, okP(), ensureOk, failOn({CUDA, CPU}))
        check d.kind == libfdKind

    test "cpu: CreateSession OrtError falls back to libfacedetection":
      let d = openFaceDetectorWith(gcCpu, okP(), ensureOk, failOn({CPU}))
      check d.kind == libfdKind
      var found = false
      for n in d.notices:
        if "driver too old" in n: found = true
      check found

  suite "face model identity in the cache key (WR-05)":
    test "pinned model keeps the plain detector id":
      let d = openFaceDetectorWith(gcCpu, okP(), ensureOk)
      check d.detectorId == "yunet-2026may-s0.6-n0.3"

    test "a different model file gets a fingerprinted id":
      let tmp = getTempDir() / "honeyclip_t_detector_model_copy.onnx"
      var data = readFile(fixture)
      writeFile(tmp, data & "\0")   # same graph, different bytes
      defer: removeFile(tmp)
      let other = proc(): EnsureResult = (true, tmp, "", false)
      # the session itself always loads the real fixture; only the id matters
      let real: SessionFactory = proc(path: string, b: GpuBackend): YuNetDetector =
        newYuNetDetector(sharedOrtEnv()[], absolutePath(fixture), b)
      let d = openFaceDetectorWith(gcCpu, okP(), other, real)
      check d.kind == dkYuNet
      check d.detectorId.startsWith("yunet-2026may-s0.6-n0.3+")

  suite "backend log reflects the detector in use (WR-09)":
    test "model unavailable: decision says no ONNX, log names libfacedetection":
      let d = openFaceDetectorWith(gcAuto, okP(), ensureBad)
      check d.kind == libfdKind
      check not d.decision.useOnnx
      check d.decision.backend == CPU
      check "download failed" in d.decision.reason
      check "Fake GPU" notin d.logLines[0]
      if libfdKind == dkLibfd:
        check d.logLines[0].startsWith("[gpu] backend: libfacedetection")
      else:
        check d.logLines[0].startsWith("[gpu] backend: none")
      check lastBackendDecision() == d.decision

    test "session failure on CPU: decision says no ONNX":
      let d = openFaceDetectorWith(gcCpu, okP(), ensureOk, failOn({CPU}))
      check not d.decision.useOnnx
      check "[gpu] backend: cpu (requested)" notin d.logLines[0]

    test "yunet keeps the ONNX decision line":
      let d = openFaceDetectorWith(gcCpu, okP(), ensureOk)
      check d.logLines[0] == "[gpu] backend: cpu (requested)"

  suite "mid-run inference failure (WR-07)":
    # a "CUDA" session that is really CPU, so the chain is testable anywhere
    let fakeAccel: SessionFactory = proc(path: string, b: GpuBackend): YuNetDetector =
      result = newYuNetDetector(sharedOrtEnv()[], path, CPU)
      result.backend = b

    when defined(windows) or defined(linux):
      test "auto: accelerated -> yunet CPU -> libfacedetection -> give up":
        var d = openFaceDetectorWith(gcAuto, okP(), ensureOk, fakeAccel)
        check d.kind == dkYuNet
        check d.decision.backend == CUDA
        check not d.decision.recovered
        check recoverFromFailure(d, gcAuto, "CUDA out of memory", fakeAccel)
        check d.kind == dkYuNet
        check d.decision.backend == CPU
        check d.decision.fellBack
        check d.decision.recovered
        check d.detectorId == "yunet-2026may-s0.6-n0.3"
        var found = false
        for n in d.notices:
          if "inference failed" in n and "out of memory" in n: found = true
        check found
        check lastBackendDecision() == d.decision
        let raw = readFile(frame)
        var px = newSeq[uint8](raw.len)
        for i in 0 ..< raw.len: px[i] = uint8(raw[i])
        let r = d.detect(addr px[0], 320, 320, 960)
        check r.len >= 1
        check recoverFromFailure(d, gcAuto, "still broken", fakeAccel)
        check d.kind == libfdKind
        check not d.decision.useOnnx
        check not recoverFromFailure(d, gcAuto, "libfd broke", fakeAccel)

      test "explicit cuda: not recovered (caller errors, D-04)":
        var d = openFaceDetectorWith(gcCuda, okP(), ensureOk, fakeAccel)
        check not recoverFromFailure(d, gcCuda, "device lost", fakeAccel)
        check d.kind == dkYuNet

      test "auto: CPU re-open fails too -> libfacedetection":
        var d = openFaceDetectorWith(gcAuto, okP(), ensureOk, fakeAccel)
        check recoverFromFailure(d, gcAuto, "TDR", failOn({CPU}))
        check d.kind == libfdKind

    test "cpu: yunet failure -> libfacedetection":
      var d = openFaceDetectorWith(gcCpu, okP(), ensureOk)
      check recoverFromFailure(d, gcCpu, "bad output")
      check d.kind == libfdKind
