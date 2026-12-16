## ArcFace embedder with CPU fallback for re-ID (TRACK-03, D-03, D-05)
##
## Wraps FaceEmbedder so that a failing accelerator never silently turns
## re-ID off:
##   - open (or warm-up) fails on CUDA/CoreML -> reopen on CPU, recovered = true
##   - run fails on CUDA/CoreML -> reopen on CPU, retry the same face once,
##     recovered = true, later embeds stay on CPU (sticky)
##   - CPU fails -> disabled = true with a loud notice (IoU-only tracking)
## Notices are appended to `notices` and printed by the caller on the main
## thread; nothing is logged from inside embedFace. The shape and wording mirror
## detector.recoverFromFailure, except that D-03 lets the embedder fall back to
## CPU even under an explicit --gpu cuda (the detector's D-04 stays fatal).

import std/[options, monotimes, times]
import ../ml/gpu_runtime
import ../ml/facedetect
import embeddings
import types

when defined(embedFaultInject):
  import std/os

type
  ReidEmbedder* = object
    modelPath*: string
    backend*: GpuBackend      ## backend in use now
    requested*: GpuBackend    ## backend first asked for
    recovered*: bool          ## an accelerator was tried and failed, CPU took over
    disabled*: bool           ## no working session: IoU-only from here on (sticky)
    reason*: string           ## last failure text
    notices*: seq[string]     ## appended; printed by the caller
    openSeconds*: float       ## session creation + one warm-up inference (D-05)
    emb: Option[FaceEmbedder]
    factory: EmbedSessionFactory
    run: EmbedRunFn

when defined(embedFaultInject):
  # Test-harness only: compiled solely with -d:embedFaultInject. The production
  # honeyclip binary is never built with this define (threat T-29-09).
  var faultRunFired = false

  proc faultMode(): string = getEnv("HONEYCLIP_EMBED_FAULT")

proc accelLabel(b: GpuBackend): string =
  case b
  of CUDA: "CUDA"
  of CoreML: "CoreML"
  of CPU: "CPU"

proc cpuNotice(why: string): string =
  "ArcFace: embedding failed on CPU (" & why &
    "); continuing with IoU-only tracking"

proc openSession(r: var ReidEmbedder, backend: GpuBackend) =
  ## Raises CatchableError on failure; sets r.emb and r.backend on success.
  when defined(embedFaultInject):
    let m = faultMode()
    if m == "cpu" or (m == "open" and backend != CPU):
      raise newException(EmbeddingError, "injected fault: open")
  r.emb = some(r.factory(r.modelPath, backend))
  r.backend = backend

proc runOne(r: var ReidEmbedder, view: BgrView, box: FaceRect,
            warm: bool): seq[float32] =
  when defined(embedFaultInject):
    let m = faultMode()
    if m == "cpu":
      raise newException(EmbeddingError, "injected fault: cpu")
    if r.backend != CPU:
      if warm and m == "warmup":
        raise newException(EmbeddingError, "injected fault: warmup")
      if not warm and m == "run" and not faultRunFired:
        faultRunFired = true
        raise newException(EmbeddingError, "injected fault: run")
  r.run(r.emb.get, view, box)

proc greyView(buf: var seq[uint8]): BgrView =
  buf = newSeq[uint8](112 * 112 * 3)
  for i in 0 ..< buf.len: buf[i] = 128
  BgrView(data: addr buf[0], stride: 112 * 3, width: 112, height: 112)

proc warmUp(r: var ReidEmbedder) =
  ## One inference on a synthetic mid-grey frame. Raises on failure.
  var buf: seq[uint8]
  let v = greyView(buf)
  discard r.runOne(v, FaceRect(x: 0, y: 0, width: 112, height: 112), true)

proc disable(r: var ReidEmbedder, why: string) =
  r.emb = none(FaceEmbedder)
  r.disabled = true
  r.reason = why
  r.notices.add cpuNotice(why)

proc openReidEmbedder*(modelPath: string, backend: GpuBackend,
                       factory: EmbedSessionFactory = realEmbedSession,
                       run: EmbedRunFn = realEmbedRun): ReidEmbedder =
  ## Open the ArcFace session on `backend`, falling back to CPU (D-03), then
  ## run ONE warm-up inference on a synthetic mid-grey 112x112 frame. The
  ## warm-up is timed inside openSeconds: D-05 keeps one-time model load and
  ## first-inference costs (CUDA kernel selection) out of the steady-state
  ## 30% face-stage budget, and reports them separately. It is not counted in
  ## the tracker's embedCalls. A warm-up failure on an accelerator is handled
  ## like an open failure; on CPU it disables re-ID.
  result = ReidEmbedder(modelPath: modelPath, backend: backend,
                        requested: backend, factory: factory, run: run)
  let t0 = getMonoTime()
  var skipWarm = false
  when defined(embedFaultInject):
    skipWarm = faultMode() == "run"   # let the first real embed fail instead

  if backend != CPU:
    try:
      result.openSession(backend)
      if not skipWarm:
        try:
          result.warmUp()
        except CatchableError as e:
          raise newException(EmbeddingError, "warm-up: " & e.msg)
    except CatchableError as e:
      result.emb = none(FaceEmbedder)   # release the failed session first
      result.recovered = true
      result.reason = e.msg
      result.notices.add "ArcFace: " & accelLabel(backend) &
        " session failed (" & e.msg & "); embedding on CPU"

  if result.emb.isNone:
    try:
      result.openSession(CPU)
      try:
        result.warmUp()
      except CatchableError as e:
        raise newException(EmbeddingError, "warm-up: " & e.msg)
    except CatchableError as e:
      result.disable(e.msg)
  result.openSeconds = float(inNanoseconds(getMonoTime() - t0)) / 1e9

proc recoverEmbedder*(r: var ReidEmbedder, why: string): bool =
  ## Called when a run failed. On an accelerator: notice, reopen on CPU, return
  ## true (sticky). On CPU or when the CPU reopen fails: disable, return false.
  if r.disabled: return false
  r.reason = why
  if r.backend != CPU:
    let was = r.backend
    r.emb = none(FaceEmbedder)   # release the failed session before reopening
    r.recovered = true
    r.notices.add "ArcFace: " & accelLabel(was) & " embedding failed (" &
      why & "); retrying on CPU"
    try:
      r.openSession(CPU)
      return true
    except CatchableError as e:
      r.disable(e.msg)
      return false
  r.disable(why)
  false

proc embedFace*(r: var ReidEmbedder, view: BgrView, box: FaceRect): seq[float32] =
  ## @[] when disabled. Never raises CatchableError.
  if r.disabled or r.emb.isNone: return @[]
  try:
    return r.runOne(view, box, false)
  except CatchableError as e:
    if not r.recoverEmbedder(e.msg): return @[]
  # recovered onto CPU: retry the same face once
  try:
    result = r.runOne(view, box, false)
  except CatchableError as e:
    r.disable(e.msg)
    result = @[]

proc embedFnFor*(r: ptr ReidEmbedder): EmbedFn =
  ## Closure for newReidTracker; `r` must outlive the tracker.
  result = proc (view: BgrView, box: FaceRect): seq[float32] =
    r[].embedFace(view, box)
