## Backend selection for ML inference (`--gpu auto|cuda|coreml|cpu`).
##
## Pure module: it only returns or raises. Callers log `decisionLogLine` and
## turn `BackendUnavailable` into a non-zero exit. Probes are injected so the
## whole matrix is testable without a GPU.

import std/strutils
import ./gpu_runtime
export gpu_runtime.GpuBackend

type
  GpuChoice* = enum
    gcAuto = "auto"
    gcCuda = "cuda"
    gcCoreml = "coreml"
    gcCpu = "cpu"

  ProbeFn* = proc(): string {.closure.}
    ## "" means usable, anything else is the human readable reason it is not.

  Probes* = object
    ortLoaded*: ProbeFn
    cudaUsable*: ProbeFn
    coremlUsable*: ProbeFn
    deviceName*: string

  BackendDecision* = object
    backend*: GpuBackend
    useOnnx*: bool
    reason*: string
    fellBack*: bool

  BackendUnavailable* = object of CatchableError

proc parseGpuChoice*(s: string): GpuChoice =
  case s.toLowerAscii
  of "auto": gcAuto
  of "cuda": gcCuda
  of "coreml": gcCoreml
  of "cpu": gcCpu
  else:
    raise newException(ValueError,
      "Unknown --gpu value: " & s & ". Use auto, cuda, coreml or cpu")

proc platformAccelerator*(): GpuChoice =
  when defined(windows) or defined(linux):
    gcCuda
  elif defined(macosx) and defined(arm64):
    gcCoreml
  else:
    gcCpu

proc accelName(c: GpuChoice): string =
  case c
  of gcCuda: "CUDA"
  of gcCoreml: "CoreML"
  else: "CPU"

proc unavailable(req: GpuChoice, reason: string): ref BackendUnavailable =
  newException(BackendUnavailable,
    "--gpu " & $req & " requested but " & accelName(req) &
    " is unavailable: " & reason)

proc probeOk(f: ProbeFn): string =
  if f == nil: "" else: f()

proc resolveBackend*(req: GpuChoice, p: Probes): BackendDecision =
  if req == gcCoreml and not (defined(macosx) and defined(arm64)):
    raise unavailable(req, "CoreML is only available on macOS (Apple Silicon)")
  if req == gcCuda and defined(macosx):
    raise unavailable(req, "CUDA is not available on macOS")

  let ortReason = probeOk(p.ortLoaded)
  if ortReason.len > 0:
    if req in {gcCuda, gcCoreml}:
      raise unavailable(req, "ONNX Runtime could not be loaded: " & ortReason)
    return BackendDecision(backend: CPU, useOnnx: false, reason: ortReason,
                           fellBack: true)

  case req
  of gcCpu:
    return BackendDecision(backend: CPU, useOnnx: true, reason: "requested")
  of gcCuda:
    let r = probeOk(p.cudaUsable)
    if r.len > 0: raise unavailable(req, r)
    return BackendDecision(backend: CUDA, useOnnx: true,
                           reason: if p.deviceName.len > 0: p.deviceName else: "CUDA")
  of gcCoreml:
    let r = probeOk(p.coremlUsable)
    if r.len > 0: raise unavailable(req, r)
    return BackendDecision(backend: CoreML, useOnnx: true,
                           reason: "Apple Neural Engine/GPU")
  of gcAuto:
    let acc = platformAccelerator()
    case acc
    of gcCuda:
      let r = probeOk(p.cudaUsable)
      if r.len > 0:
        return BackendDecision(backend: CPU, useOnnx: true,
                               reason: "CUDA unavailable: " & r, fellBack: true)
      return BackendDecision(backend: CUDA, useOnnx: true,
                             reason: if p.deviceName.len > 0: p.deviceName else: "CUDA")
    of gcCoreml:
      let r = probeOk(p.coremlUsable)
      if r.len > 0:
        return BackendDecision(backend: CPU, useOnnx: true,
                               reason: "CoreML unavailable: " & r, fellBack: true)
      return BackendDecision(backend: CoreML, useOnnx: true,
                             reason: "Apple Neural Engine/GPU")
    else:
      return BackendDecision(backend: CPU, useOnnx: true,
                             reason: "no supported accelerator on Intel macOS")

proc decisionLogLine*(d: BackendDecision): string =
  if not d.useOnnx:
    return "[gpu] backend: none (ONNX Runtime unavailable: " & d.reason & ")"
  case d.backend
  of CUDA: "[gpu] backend: cuda (" & d.reason & ")"
  of CoreML: "[gpu] backend: coreml (" & d.reason & ")"
  of CPU: "[gpu] backend: cpu (" & d.reason & ")"

const GpuHelpLine* =
  "  --gpu BACKEND           Face detection backend: auto (default), cuda, coreml, cpu"
