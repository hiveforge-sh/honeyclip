## Backend selection for ML inference (`--gpu auto|cuda|coreml|cpu`).
##
## Pure module: it only returns or raises. Callers log `decisionLogLine` and
## turn `BackendUnavailable` into a non-zero exit. Probes are injected so the
## whole matrix is testable without a GPU.

import std/strutils
import ./gpu_runtime
export gpu_runtime.GpuBackend

const
  GpuFailureMarker* = "[gpu-failure]"
    ## Printed on stderr by the engage child so the batch parent can tell a GPU
    ## failure from any other failure, even under -q (D-05).
  GpuFallbackMarker* = "[gpu-fallback]"
    ## Printed when auto mode recovered to CPU in-process, even under -q (D-06).

proc gpuFailureMessage*(msg: string): string = GpuFailureMarker & " " & msg

const CudaUnavailableText* = "CUDA is unavailable"
  ## The only failure text that closes the batch CUDA gate for the run.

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
    deviceNameFn*: ProbeFn
      ## Lazy alternative to deviceName (e.g. nvidia-smi); called only when
      ## CUDA is actually chosen. Returns the name, or "" when unknown.

  BackendDecision* = object
    backend*: GpuBackend
    useOnnx*: bool
    reason*: string
    fellBack*: bool
    recovered*: bool
      ## True only when an accelerator (CUDA/CoreML) was actually tried in this
      ## process and failed, and detection continued on CPU (D-06). "CUDA was
      ## never usable" (no GPU, no ONNX Runtime, failing probe) is not a
      ## recovery: fellBack is set then, recovered is not.

  BackendUnavailable* = object of CatchableError
  FaceModelUnavailable* = object of BackendUnavailable
    ## The YuNet model could not be fetched or found. Not a GPU problem: it
    ## carries no GpuFailureMarker, so batch neither retries it on CPU nor
    ## closes the CUDA gate (WR-03).

proc fatalBackendMessage*(e: ref BackendUnavailable): string =
  ## The fatal error text for a BackendUnavailable: GPU causes carry the
  ## [gpu-failure] marker, a missing face model does not (WR-03).
  if e of FaceModelUnavailable: e.msg else: gpuFailureMessage(e.msg)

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
    " is unavailable: " & reason)  # CUDA: contains CudaUnavailableText

proc platformCheck*(req: GpuChoice): string =
  ## "" when `req` can work on this platform, else the reason text.
  if req == gcCoreml and not (defined(macosx) and defined(arm64)):
    return "CoreML is only available on macOS (Apple Silicon)"
  if req == gcCuda and defined(macosx):
    return "CUDA is not available on macOS"
  ""

proc probeOk(f: ProbeFn): string =
  if f == nil: "" else: f()

proc cudaReason(p: Probes): string =
  ## Device name for the decision reason; the lazy probe runs only here.
  var name = p.deviceName
  if name.len == 0 and p.deviceNameFn != nil: name = p.deviceNameFn()
  if name.len > 0: name else: "CUDA"

proc resolveBackend*(req: GpuChoice, p: Probes): BackendDecision =
  let pc = platformCheck(req)
  if pc.len > 0: raise unavailable(req, pc)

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
                           reason: cudaReason(p))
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
                             reason: cudaReason(p))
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
