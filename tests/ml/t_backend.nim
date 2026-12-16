import std/[unittest, strutils]
import ml/backend
import ml/gpu_runtime

type Counter = ref object
  n: int

proc fake(reason: string, c: Counter): ProbeFn =
  result = proc(): string =
    inc c.n
    reason

proc mk(ort, cuda, coreml: string, co, cu, cm: Counter,
        dev = "NVIDIA GeForce RTX 3090 Ti"): Probes =
  Probes(ortLoaded: fake(ort, co), cudaUsable: fake(cuda, cu),
         coremlUsable: fake(coreml, cm), deviceName: dev)

proc raisesUnavailable(req: GpuChoice, p: Probes): string =
  try:
    discard resolveBackend(req, p)
  except BackendUnavailable as e:
    return e.msg
  return ""

suite "backend resolution":
  test "parseGpuChoice accepts all values case-insensitively":
    check parseGpuChoice("auto") == gcAuto
    check parseGpuChoice("CUDA") == gcCuda
    check parseGpuChoice("coreml") == gcCoreml
    check parseGpuChoice("cpu") == gcCpu

  test "parseGpuChoice rejects unknown values":
    try:
      discard parseGpuChoice("metal")
      check false
    except ValueError as e:
      check "auto, cuda, coreml or cpu" in e.msg
      check "metal" in e.msg

  test "GpuChoice zero value is gcAuto":
    type Holder = object
      g: GpuChoice
    var h: Holder
    check h.g == gcAuto

  test "auto never calls probes needlessly when cpu requested":
    let co, cu, cm = Counter()
    let d = resolveBackend(gcCpu, mk("", "", "", co, cu, cm))
    check d.backend == CPU
    check d.useOnnx
    check not d.fellBack
    check cu.n == 0
    check cm.n == 0
    check "[gpu] backend: cpu (requested)" in decisionLogLine(d)

  when defined(windows) or defined(linux):
    test "platformAccelerator is cuda on windows/linux":
      check platformAccelerator() == gcCuda

    test "auto with working cuda picks CUDA":
      let co, cu, cm = Counter()
      let d = resolveBackend(gcAuto, mk("", "", "", co, cu, cm))
      check d.backend == CUDA
      check d.useOnnx
      check not d.fellBack
      check "[gpu] backend: cuda (NVIDIA GeForce RTX 3090 Ti)" in decisionLogLine(d)

    test "auto with unknown device name logs CUDA":
      let co, cu, cm = Counter()
      let d = resolveBackend(gcAuto, mk("", "", "", co, cu, cm, ""))
      check "[gpu] backend: cuda (CUDA)" in decisionLogLine(d)

    test "auto falls back to cpu with probe reason":
      let co, cu, cm = Counter()
      let d = resolveBackend(gcAuto, mk("", "cudnn64_9.dll missing", "", co, cu, cm))
      check d.backend == CPU
      check d.useOnnx
      check d.fellBack
      check not d.recovered  # never usable, not an in-process recovery (WR-01)
      check "cudnn64_9.dll missing" in d.reason
      check "[gpu] backend: cpu (CUDA unavailable: cudnn64_9.dll missing)" in decisionLogLine(d)

    test "explicit cuda with failing probe raises":
      let co, cu, cm = Counter()
      let msg = raisesUnavailable(gcCuda, mk("", "cudnn64_9.dll missing", "", co, cu, cm))
      check "cudnn64_9.dll missing" in msg
      check "--gpu cuda" in msg

    test "explicit cuda with working probe picks CUDA":
      let co, cu, cm = Counter()
      let d = resolveBackend(gcCuda, mk("", "", "", co, cu, cm))
      check d.backend == CUDA

    test "coreml explicit raises without probing":
      let co, cu, cm = Counter()
      let msg = raisesUnavailable(gcCoreml, mk("", "", "", co, cu, cm))
      check "only available on macOS (Apple Silicon)" in msg
      check co.n == 0
      check cu.n == 0
      check cm.n == 0

    test "ort missing: auto yields no onnx":
      let co, cu, cm = Counter()
      let d = resolveBackend(gcAuto, mk("not found", "", "", co, cu, cm))
      check not d.useOnnx
      check d.fellBack
      check not d.recovered
      check "not found" in d.reason
      check "ONNX Runtime unavailable: not found" in decisionLogLine(d)

    test "ort missing: cpu yields no onnx":
      let co, cu, cm = Counter()
      let d = resolveBackend(gcCpu, mk("not found", "", "", co, cu, cm))
      check not d.useOnnx

    test "ort missing: explicit cuda raises":
      let co, cu, cm = Counter()
      let msg = raisesUnavailable(gcCuda, mk("not found", "", "", co, cu, cm))
      check "not found" in msg

    test "auto never raises":
      let co, cu, cm = Counter()
      discard resolveBackend(gcAuto, mk("not found", "bad", "bad", co, cu, cm))
      discard resolveBackend(gcAuto, mk("", "bad", "bad", co, cu, cm))

  test "device name probe is lazy: runs only when CUDA is chosen":
    let co, cu, cm, dn = Counter()
    var p = mk("", "", "", co, cu, cm, dev = "")
    p.deviceNameFn = fake("Lazy GPU", dn)
    discard resolveBackend(gcCpu, p)
    check dn.n == 0
    var pf = mk("", "no driver", "", co, cu, cm, dev = "")
    pf.deviceNameFn = fake("Lazy GPU", dn)
    discard resolveBackend(gcAuto, pf)
    check dn.n == 0
    when defined(windows) or defined(linux):
      let d = resolveBackend(gcCuda, p)
      check dn.n == 1
      check d.reason == "Lazy GPU"
