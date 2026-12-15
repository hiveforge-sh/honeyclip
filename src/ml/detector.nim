## Face detector facade: resolves the backend with real probes, fetches the
## YuNet model, and falls back to libfacedetection or "none" with notices.
## Never logs: callers print `logLines` on the main thread.

import std/[os, osproc, streams, strutils]
import ../util/exe
import ./backend
import ./gpu_runtime
import ./onnx
import ./modelcache
import ./yunet
import ./yunet_decode
import ./facedetect

export backend.GpuChoice, backend.BackendUnavailable, backend.BackendDecision,
       backend.Probes, backend.ProbeFn

type
  DetectorKind* = enum
    dkYuNet = "yunet"
    dkLibfd = "libfacedetection"
    dkNone = "none"

  FaceDetector* = object
    kind*: DetectorKind
    decision*: BackendDecision
    notices*: seq[string]
    yunet: YuNetDetector

const LibfdId = "libfd-v3"

var
  sharedEnv: ptr OrtEnv
  lastId: string
  lastDecision: BackendDecision =
    BackendDecision(backend: CPU, useOnnx: true, reason: "default")

proc sharedOrtEnv*(): ptr OrtEnv =
  ## Created once on first use (main thread).
  if sharedEnv == nil:
    sharedEnv = create(OrtEnv)
    sharedEnv[] = initOrtEnv()
  sharedEnv

proc lastBackendDecision*(): BackendDecision = lastDecision

proc lastDetectorId*(): string = lastId

proc firstLine(s: string, maxLen = 100): string =
  let l = s.splitLines()
  result = if l.len > 0: l[0].strip() else: ""
  if result.len > maxLen: result.setLen maxLen

proc deviceNameProbe(): string =
  ## nvidia-smi from an absolute PATH entry only (std/os.findExe looks in the
  ## CWD first on Windows), started directly with no shell.
  let exe = findExeOnPath("nvidia-smi")
  if exe.len == 0: return ""
  try:
    let p = startProcess(exe, args = ["--query-gpu=name", "--format=csv,noheader"],
                         options = {poStdErrToStdOut})
    defer: p.close()
    let o = p.outputStream.readAll()
    if p.waitForExit() == 0: result = firstLine(o)
  except CatchableError:
    result = ""

proc realProbes*(): Probes =
  result.ortLoaded = proc(): string =
    let r = loadOrt()
    if r.len > 0: return r
    try:
      discard sharedOrtEnv()
      ""
    except CatchableError as e:
      e.msg
  result.cudaUsable = proc(): string =
    when defined(macosx):
      "CUDA is not available on macOS"
    else:
      when defined(windows):
        if not nvidiaDriverPresent():
          return "no NVIDIA driver (nvcuda.dll not found)"
      try:
        probeCuda(sharedOrtEnv()[])
      except CatchableError as e:
        e.msg
  result.coremlUsable = proc(): string =
    try:
      probeCoreml(sharedOrtEnv()[])
    except CatchableError as e:
      e.msg
  result.deviceNameFn = deviceNameProbe  # lazy: only runs when CUDA is chosen

proc fallback(d: var FaceDetector, why: string) =
  when defined(enable_ml):
    d.kind = dkLibfd
    d.notices.add "ONNX face detector unavailable (" & why &
                  "); using libfacedetection (CPU)"
  else:
    d.kind = dkNone
    d.notices.add "ONNX face detector unavailable (" & why &
                  ") and libfacedetection is not in this build; " &
                  "face detection is disabled"

proc openFaceDetectorWith*(req: GpuChoice, probes: Probes,
                           ensure: proc(): EnsureResult): FaceDetector =
  result.decision = resolveBackend(req, probes) # BackendUnavailable propagates
  let explicit = req in {gcCuda, gcCoreml}
  if not result.decision.useOnnx:
    result.fallback(result.decision.reason)
    lastDecision = result.decision
    return
  let m = ensure()
  if not m.ok:
    if explicit:
      raise newException(BackendUnavailable,
        "--gpu " & $req & " requested but the face model is unavailable: " & m.err)
    result.fallback(m.err)
    result.decision.fellBack = true
    result.decision.backend = CPU
    lastDecision = result.decision
    return
  if m.downloaded:
    result.notices.add "downloaded face model to " & m.path & " (SHA-256 verified)"
  var backendUsed = result.decision.backend
  try:
    result.yunet = newYuNetDetector(sharedOrtEnv()[], m.path, backendUsed)
  except OrtProviderError as e:
    if explicit:
      raise newException(BackendUnavailable,
        "--gpu " & $req & " requested but the session failed: " & e.msg)
    result.notices.add backendUsed.`$`.toUpperAscii & " session failed (" &
                       e.msg & "); using CPU"
    result.decision.backend = CPU
    result.decision.fellBack = true
    result.decision.reason = "CUDA session failed: " & e.msg
    try:
      result.yunet = newYuNetDetector(sharedOrtEnv()[], m.path, CPU)
    except CatchableError as e2:
      result.fallback(e2.msg)
      lastDecision = result.decision
      return
  except CatchableError as e:
    result.fallback(e.msg)
    result.decision.fellBack = true
    result.decision.backend = CPU
    lastDecision = result.decision
    return
  result.kind = dkYuNet
  lastDecision = result.decision

proc detectorId*(d: FaceDetector): string =
  case d.kind
  of dkYuNet: YuNetDetectorId
  of dkLibfd: LibfdId
  of dkNone: "none"

proc openFaceDetector*(req: GpuChoice, allowDownload = true): FaceDetector =
  result = openFaceDetectorWith(req, realProbes(),
    proc(): EnsureResult = ensureModel(YuNetSpec, allowDownload))
  lastId = detectorId(result)

proc detect*(d: var FaceDetector, image: ptr uint8,
             width, height, stride: int): seq[FaceRect] =
  case d.kind
  of dkYuNet: d.yunet.detect(image, width, height, stride)
  of dkLibfd: facedetect.detect(image, width, height, stride)
  of dkNone: @[]

proc logLines*(d: FaceDetector): seq[string] =
  result = @[decisionLogLine(d.decision)]
  for n in d.notices: result.add n
