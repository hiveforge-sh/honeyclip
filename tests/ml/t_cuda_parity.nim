## Opt-in: HONEYCLIP_TEST_CUDA=1. Compares YuNet CPU vs CUDA and prints timings.
import std/[os, strutils, monotimes, times]
import ../../src/ml/onnx
import ../../src/ml/gpu_runtime
import ../../src/ml/detector
import ../../src/ml/yunet
import ../../src/ml/parity
import ../../src/ml/facedetect

const
  fixture = "tests/fixtures/yunet/face_detection_yunet_2026may.onnx"
  frame = "tests/fixtures/yunet/face_320x320.bgr"

proc main() =
  if getEnv("HONEYCLIP_TEST_CUDA") != "1":
    echo "SKIP: CUDA parity (set HONEYCLIP_TEST_CUDA=1 after installing CUDA 12.8+ and cuDNN 9)"
    return
  if getEnv("HONEYCLIP_ORT_DIR").len == 0:
    putEnv("HONEYCLIP_ORT_DIR", absolutePath("build/lib/ort"))
  var reason = loadOrt()
  if reason.len == 0:
    reason = probeCuda(sharedOrtEnv()[])
  if reason.len > 0:
    echo "FAIL: CUDA requested for the parity test but unavailable: " & reason
    quit(1)

  let model = absolutePath(fixture)
  var cpu = newYuNetDetector(sharedOrtEnv()[], model, CPU)
  var cuda = newYuNetDetector(sharedOrtEnv()[], model, CUDA)
  let raw = readFile(frame)

  proc canvas(w, h, ox, oy: int, flip = false, bright = 0): seq[uint8] =
    result = newSeq[uint8](w * h * 3)
    for i in 0 ..< result.len: result[i] = 128
    for y in 0 ..< 320:
      for x in 0 ..< 320:
        let sx = if flip: 319 - x else: x
        for c in 0 .. 2:
          let v = int(uint8(raw[y * 960 + sx * 3 + c])) + bright
          result[((y + oy) * w + x + ox) * 3 + c] = uint8(clamp(v, 0, 255))

  var inputs: seq[tuple[name: string, w, h: int, data: seq[uint8]]] = @[
    ("fixture", 320, 320, canvas(320, 320, 0, 0)),
    ("flipped", 320, 320, canvas(320, 320, 0, 0, flip = true)),
    ("brighter", 320, 320, canvas(320, 320, 0, 0, bright = 20)),
    ("853x480", 853, 480, canvas(853, 480, 20, 40)),
    ("1280x720", 1280, 720, canvas(1280, 720, 100, 100))]
  var matched = 0
  for i in 0 ..< inputs.len:
    let (n, w, h, _) = inputs[i]
    let a = cpu.detect(addr inputs[i].data[0], w, h, w * 3)
    let b = cuda.detect(addr inputs[i].data[0], w, h, w * 3)
    let (ok, why) = facesMatch(a, b, DefaultParity)
    if ok: inc matched
    else: echo "MISMATCH " & n & ": " & why
  echo "parity: " & $matched & "/5 inputs matched"

  proc timeIt(d: var YuNetDetector): float =
    var img = inputs[3].data
    for _ in 0 ..< 5: discard d.detect(addr img[0], 853, 480, 853 * 3)
    let t0 = getMonoTime()
    for _ in 0 ..< 50: discard d.detect(addr img[0], 853, 480, 853 * 3)
    float((getMonoTime() - t0).inNanoseconds) / 50e6
  let tc = timeIt(cpu)
  let tg = timeIt(cuda)
  echo "timing: cpu " & formatFloat(tc, ffDecimal, 2) & " ms/frame, cuda " &
       formatFloat(tg, ffDecimal, 2) & " ms/frame, speedup " &
       formatFloat(tc / tg, ffDecimal, 2) & "x"
  if matched != 5: quit(1)

when defined(enable_ort):
  main()
else:
  echo "SKIP: CUDA parity (-d:enable_ort not set)"
