## Face detector facade: resolves the backend with real probes, fetches the
## YuNet model, and falls back to libfacedetection or "none" with notices.
## Never logs: callers print `logLines` on the main thread.

import std/[os, strutils]
import ../util/exe
import ../batch/exec
import ./backend
import ./gpu_runtime
import ./onnx
import ./modelcache
import ./yunet
import ./yunet_decode
import ./facedetect

export backend.GpuChoice, backend.BackendUnavailable, backend.FaceModelUnavailable,
       backend.BackendDecision,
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
    modelPath: string  ## the YuNet model in use (for a CPU re-open)
    modelTag: string   ## "" for the pinned model, else "+<sha256 prefix>"

const LibfdId = "libfd-v3"

var
  sharedEnv: ptr OrtEnv
  lastId: string
  lastDecision: BackendDecision =
    BackendDecision(backend: CPU, useOnnx: true, reason: "default")

proc sharedOrtEnv*(): ptr OrtEnv =
  ## Created once on first use (main thread). A failed initOrtEnv raises and
  ## caches nothing, so a later call retries instead of returning a nil env.
  if sharedEnv == nil:
    var e = initOrtEnv()   # may raise
    let p = create(OrtEnv)
    p[] = move(e)
    sharedEnv = p
  sharedEnv

proc lastBackendDecision*(): BackendDecision = lastDecision

proc lastDetectorId*(): string = lastId

proc deviceNameFrom*(output: string, code: int): string =
  ## The GPU name from `nvidia-smi --query-gpu=name`, or "" unless nvidia-smi
  ## exited 0 and printed something that looks like a name. stderr is merged
  ## into the output, so a failing nvidia-smi ("NVIDIA-SMI has failed because
  ## it couldn't communicate with the NVIDIA driver...") must never become the
  ## device name (WR-06).
  if code != 0: return ""
  var line = ""
  for raw in output.splitLines():
    let l = raw.strip()
    if l.len > 0:
      line = l
      break
  if line.len == 0 or line.len > 100: return ""
  let low = line.toLowerAscii()
  for bad in ["failed", "error", "not found", "n/a", "no devices", "couldn't",
              "unable", "not supported"]:
    if bad in low: return ""
  for c in line:
    if c < ' ' or c == '\x7f': return ""
  line

proc deviceNameProbe(): string =
  ## nvidia-smi from an absolute PATH entry only (std/os.findExe looks in the
  ## CWD first on Windows), started directly with no shell.
  let exe = findExeOnPath("nvidia-smi")
  if exe.len == 0: return ""
  try:
    # runProbe reads to EOF and kills nvidia-smi after ProbeTimeoutMs (WR-05).
    let r = runProbe(exe, @["--query-gpu=name", "--format=csv,noheader"])
    result = deviceNameFrom(r.output, r.code)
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
  ## The decision must describe the detector that actually runs: ONNX is
  ## not used any more (reframe reads useOnnx to place ArcFace).
  d.decision.useOnnx = false
  d.decision.backend = CPU
  d.decision.reason = why
  when defined(enable_ml):
    d.kind = dkLibfd
    d.notices.add "ONNX face detector unavailable (" & why &
                  "); using libfacedetection (CPU)"
  else:
    d.kind = dkNone
    d.notices.add "ONNX face detector unavailable (" & why &
                  ") and libfacedetection is not in this build; " &
                  "face detection is disabled"

proc modelFingerprint(path: string): string =
  ## Goes into the face cache key: a model other than the pinned one (e.g.
  ## HONEYCLIP_FACE_MODEL) must not share cached detections with it. The
  ## pinned YuNet is 229 KB, so hashing it is cheap.
  if path == modelsDir() / YuNetSpec.name: return ""  # SHA-256 checked by ensureModel
  try:
    let h = sha256File(path)
    if h == YuNetSpec.sha256: "" else: "+" & h[0 ..< 12]
  except CatchableError:
    "+unhashed"  # unreadable: the session will fail and fall back anyway

type SessionFactory* = proc(modelPath: string, backend: GpuBackend): YuNetDetector
  ## Creates the YuNet session. Injected by tests to simulate ORT failures.

proc realSession(modelPath: string, backend: GpuBackend): YuNetDetector =
  newYuNetDetector(sharedOrtEnv()[], modelPath, backend)

proc accelLabel(b: GpuBackend): string =
  case b
  of CUDA: "CUDA"
  of CoreML: "CoreML"
  of CPU: "CPU"

proc openFaceDetectorWith*(req: GpuChoice, probes: Probes,
                           ensure: proc(): EnsureResult,
                           newSession: SessionFactory = realSession): FaceDetector =
  result.decision = resolveBackend(req, probes) # BackendUnavailable propagates
  let explicit = req in {gcCuda, gcCoreml}
  if not result.decision.useOnnx:
    result.fallback(result.decision.reason)
    lastDecision = result.decision
    return
  let m = ensure()
  if not m.ok:
    if explicit:
      raise newException(FaceModelUnavailable,
        "--gpu " & $req & " requested but the face model is unavailable: " & m.err)
    result.fallback(m.err)
    result.decision.fellBack = true
    result.decision.backend = CPU
    lastDecision = result.decision
    return
  result.modelPath = m.path
  result.modelTag = modelFingerprint(m.path)
  if m.downloaded:
    result.notices.add "downloaded face model to " & m.path & " (SHA-256 verified)"
  let backendUsed = result.decision.backend
  try:
    result.yunet = newSession(m.path, backendUsed)
  except CatchableError as e:
    # Any failure creating the session: provider append (OrtProviderError)
    # or CreateSession itself (OrtError: old driver, no device, cuDNN
    # sub-library, allocator OOM), or a non-ORT error.
    if explicit:
      # D-04: an explicitly requested backend that fails is an error.
      raise newException(BackendUnavailable,
        "--gpu " & $req & " requested but the " & accelLabel(backendUsed) &
        " session failed: " & e.msg)
    if backendUsed != CPU:
      # D-03: retry the same ONNX model on the CPU provider first.
      result.notices.add accelLabel(backendUsed) & " session failed (" &
                         e.msg & "); using CPU"
      result.decision.backend = CPU
      result.decision.fellBack = true
      result.decision.recovered = true
      result.decision.reason = accelLabel(backendUsed) & " session failed: " & e.msg
      try:
        result.yunet = newSession(m.path, CPU)
      except CatchableError as e2:
        result.fallback(e2.msg)
        lastDecision = result.decision
        return
    else:
      # ONNX on CPU cannot be used at all: libfacedetection (D-03).
      result.fallback(e.msg)
      result.decision.fellBack = true
      result.decision.backend = CPU
      lastDecision = result.decision
      return
  result.kind = dkYuNet
  lastDecision = result.decision

proc detectorId*(d: FaceDetector): string =
  case d.kind
  of dkYuNet: YuNetDetectorId & d.modelTag
  of dkLibfd: LibfdId
  of dkNone: "none"

proc recoverFromFailure*(d: var FaceDetector, req: GpuChoice, why: string,
                         newSession: SessionFactory = realSession): bool =
  ## Called when detect() raised mid-run (CUDA out of memory, a driver reset,
  ## a lost device, an incompatible model). An explicit --gpu cuda/coreml is
  ## not recovered (false: the caller reports an error, D-04). Otherwise take
  ## one step down the D-03 chain and return true:
  ## accelerated YuNet -> YuNet on CPU -> libfacedetection.
  ## false when there is nothing left to fall back to. New notices are
  ## appended to d.notices for the caller to print.
  if req in {gcCuda, gcCoreml}: return false
  case d.kind
  of dkYuNet:
    let was = d.yunet.backend
    reset(d.yunet)  # release the failed session before opening another
    d.decision.fellBack = true
    var reopened = false
    if was != CPU:
      d.decision.recovered = true
      d.notices.add accelLabel(was) & " inference failed (" & why &
                    "); retrying on CPU"
      try:
        d.yunet = newSession(d.modelPath, CPU)
        d.decision.backend = CPU
        d.decision.reason = accelLabel(was) & " inference failed: " & why
        reopened = true
      except CatchableError as e:
        d.fallback(e.msg)
    else:
      d.fallback(why)
    if reopened: d.kind = dkYuNet
    lastDecision = d.decision
    lastId = detectorId(d)
    true
  of dkLibfd, dkNone:
    false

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

proc backendLogLine*(d: FaceDetector): string =
  ## The "[gpu] backend:" line for the detector actually in use (after any
  ## fallback), not just the resolved ONNX backend.
  case d.kind
  of dkYuNet: decisionLogLine(d.decision)
  of dkLibfd: "[gpu] backend: libfacedetection (cpu; " & d.decision.reason & ")"
  of dkNone: "[gpu] backend: none (face detection disabled: " & d.decision.reason & ")"

proc logLines*(d: FaceDetector): seq[string] =
  result = @[backendLogLine(d)]
  for n in d.notices: result.add n
