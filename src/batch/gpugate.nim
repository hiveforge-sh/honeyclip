## Batch GPU control: backend resolution (GPU-04), VRAM-derived CUDA slot cap
## and gate (GPU-05), GPU-failure classification (GPU-06). Pure + atomics;
## never opens ORT or CUDA, the VRAM probe is nvidia-smi only.

import std/[os, strutils, strformat, atomics]
import ../ml/backend
import ../util/exe
import ./exec

const
  GpuEnv* = "HONEYCLIP_GPU"
  GpuWorkersEnv* = "HONEYCLIP_GPU_WORKERS"
  GpuReserveEnv* = "HONEYCLIP_GPU_RESERVE_MIB"
  GpuSessionEnv* = "HONEYCLIP_GPU_SESSION_MIB"
  DefaultReserveMiB* = 1024
  DefaultSessionMiB* = 768
  NoProbeCudaSlots* = 1
    ## D-04 conservative cap used when VRAM cannot be probed. Without
    ## nvidia-smi there is most likely no NVIDIA GPU, so one CUDA attempt at a
    ## time costs little, and an explicit cuda failure is retried on CPU anyway.
  GateClosedNotice* = "[batch] CUDA is unavailable; the remaining files run face detection on CPU"
  NoticeRetried* = "face detection retried on CPU after a GPU failure"
  NoticeOverflow* = "face detection on CPU, no free CUDA slot"
  NoticeClosed* = "face detection on CPU, CUDA unavailable earlier in this run"
  NoticeRecovered* = "face detection fell back to CPU in-process"

type
  GpuSource* = enum
    gsFlag = "flag"
    gsEnv = "HONEYCLIP_GPU"
    gsTemplate = "template"
    gsDefault = "default"

  VramInfo* = tuple[freeMiB, totalMiB: int, ok: bool]
  VramProbeFn* = proc (): VramInfo {.nimcall, gcsafe.}

  GpuSettings* = object
    choice*: GpuChoice
    source*: GpuSource
    workersOverride*: int   ## -1 = derive from VRAM
    overrideSource*: string ## "--gpu-workers" or "HONEYCLIP_GPU_WORKERS"
    reserveMiB*, sessionMiB*: int
    probe*: VramProbeFn     ## nil = probeVram

  SlotResult* = enum srGranted, srFull, srClosed

  GpuGate* = object
    cap*: int
    inUse: Atomic[int]
    closed: Atomic[bool]

proc defaultGpuSettings*(): GpuSettings =
  GpuSettings(choice: gcAuto, source: gsDefault, workersOverride: -1,
              reserveMiB: DefaultReserveMiB, sessionMiB: DefaultSessionMiB)

proc shownValue*(v: string): string =
  ## Safe to echo: at most 40 chars, control characters shown as '?'.
  for i, c in v:
    if i >= 40:
      result.add "..."
      break
    result.add(if c < ' ' or c == '\x7f': '?' else: c)

const ChoiceHelp = "(use auto, cuda, coreml or cpu)"

proc gpuProblemField*(src: GpuSource): string =
  case src
  of gsFlag: "--gpu"
  of gsEnv: GpuEnv
  of gsTemplate: "gpu"
  of gsDefault: ""

proc resolveGpu*(flag, env, tmpl: string): tuple[choice: GpuChoice, src: GpuSource, err: string] =
  var src = gsDefault
  var raw = ""
  if flag.strip.len > 0: (src, raw) = (gsFlag, flag.strip)
  elif env.strip.len > 0: (src, raw) = (gsEnv, env.strip)
  elif tmpl.strip.len > 0: (src, raw) = (gsTemplate, tmpl.strip)
  if src == gsDefault: return (gcAuto, gsDefault, "")
  let prefix =
    case src
    of gsFlag: "--gpu '" & shownValue(raw) & "'"
    of gsEnv: GpuEnv & "='" & shownValue(raw) & "'"
    else: "gpu = '" & shownValue(raw) & "'"
  var choice: GpuChoice
  try:
    choice = parseGpuChoice(raw)
  except ValueError:
    return (gcAuto, src, prefix & " is not valid " & ChoiceHelp)
  let pc = platformCheck(choice)
  if pc.len > 0: return (choice, src, prefix & ": " & pc)
  (choice, src, "")

proc parseCount*(name, value: string, minValue: int): tuple[n: int, err: string] =
  let v = value.strip
  if v.len == 0: return (-1, "")
  var n = -1
  try:
    n = parseInt(v)
  except ValueError:
    return (-1, &"{name}='{shownValue(v)}' is not a whole number >= {minValue}")
  if n < minValue:
    return (-1, &"{name}='{shownValue(v)}' is not a whole number >= {minValue}")
  (n, "")

proc resolveGpuSettings*(flagGpu: string, flagWorkers: int, envGpu, envWorkers, envReserve,
                         envSession, tmplGpu: string): tuple[s: GpuSettings,
                         problems: seq[tuple[field, msg: string]]] =
  result.s = defaultGpuSettings()
  let g = resolveGpu(flagGpu, envGpu, tmplGpu)
  result.s.choice = g.choice
  result.s.source = g.src
  if g.err.len > 0: result.problems.add (gpuProblemField(g.src), g.err)
  if flagWorkers >= 0:
    result.s.workersOverride = flagWorkers
    result.s.overrideSource = "--gpu-workers"
  else:
    let w = parseCount(GpuWorkersEnv, envWorkers, 0)
    if w.err.len > 0: result.problems.add (GpuWorkersEnv, w.err)
    elif w.n >= 0:
      result.s.workersOverride = w.n
      result.s.overrideSource = GpuWorkersEnv
  let r = parseCount(GpuReserveEnv, envReserve, 0)
  if r.err.len > 0: result.problems.add (GpuReserveEnv, r.err)
  elif r.n >= 0: result.s.reserveMiB = r.n
  let ss = parseCount(GpuSessionEnv, envSession, 1)
  if ss.err.len > 0: result.problems.add (GpuSessionEnv, ss.err)
  elif ss.n >= 0: result.s.sessionMiB = ss.n

proc gpuNoEffectWarning*(src: GpuSource, hasEngage, noFaces: bool): string =
  if src in {gsEnv, gsDefault}: return ""
  if not hasEngage: "gpu has no effect without engage"
  elif noFaces: "gpu has no effect with noFaces = true"
  else: ""

proc gpuIsGated*(choice: GpuChoice): bool =
  choice == gcCuda or (choice == gcAuto and platformAccelerator() == gcCuda)

proc selectedGpuIndex*(visible, order: string): int =
  ## The nvidia-smi index of the card ORT's CUDA device 0 is, or -1 when it
  ## cannot be known. nvidia-smi numbers GPUs in PCI bus order; CUDA does so
  ## only with CUDA_DEVICE_ORDER=PCI_BUS_ID (its default is FASTEST_FIRST),
  ## so CUDA_VISIBLE_DEVICES is trusted only then, and only when its first
  ## entry is a plain index (not a GPU-/MIG- UUID) (WR-07).
  if order.strip.toUpperAscii != "PCI_BUS_ID": return -1
  let first = visible.split(',')[0].strip
  if first.len == 0: return -1
  try:
    let n = parseInt(first)
    result = if n >= 0: n else: -1
  except ValueError:
    result = -1

proc parseVramLine*(csv: string, pick = -1): VramInfo =
  ## nvidia-smi CSV, one GPU per line: "index, free, total" (or "free, total",
  ## where the line number is the index). With several GPUs the result is
  ## conservative: the GPU with the least free VRAM, unless `pick` names an
  ## index that is listed (WR-07). Any malformed line makes the whole probe
  ## not ok, so the conservative default applies.
  var best: VramInfo = (0, 0, false)
  var picked = false
  var n = 0
  for raw in csv.split('\n'):
    let line = raw.strip(chars = {' ', '\r', '\t'})
    if line.len == 0: continue
    let f = line.split(',')
    if f.len notin 2 .. 3: return (0, 0, false)
    var idx, a, b: int
    try:
      idx = if f.len == 3: parseInt(f[0].strip) else: n
      a = parseInt(f[^2].strip)
      b = parseInt(f[^1].strip)
    except ValueError:
      return (0, 0, false)
    if idx < 0 or a < 0 or b < 0: return (0, 0, false)
    inc n
    if picked: continue
    if pick >= 0 and idx == pick:
      best = (a, b, true)
      picked = true
    elif not best.ok or a < best.freeMiB:
      best = (a, b, true)
  best

proc vramFromProbe*(output: string, err: string, pick = -1): tuple[v: VramInfo, why: string] =
  ## `err` is runProbe's reason ("" on exit code 0). Any failure gives a
  ## not-ok VramInfo and the reason for the plan line (WR-05).
  if err.len > 0: return ((0, 0, false), err)
  let v = parseVramLine(output, pick)
  if not v.ok: return (v, "nvidia-smi output not understood")
  (v, "")

proc probeVramWhy*(timeoutMs = ProbeTimeoutMs): tuple[v: VramInfo, why: string] {.gcsafe.} =
  ## nvidia-smi with a deadline: a wedged driver must not hang the batch
  ## parent before the first file (WR-05). runCaptured reads to EOF, so both
  ## columns arrive on Windows too.
  let exe = findExeOnPath("nvidia-smi")
  if exe.len == 0: return ((0, 0, false), "nvidia-smi not found")
  try:
    let r = runProbe(exe, @["--query-gpu=index,memory.free,memory.total",
                            "--format=csv,noheader,nounits"], timeoutMs)
    result = vramFromProbe(r.output, r.err, selectedGpuIndex(
      getEnv("CUDA_VISIBLE_DEVICES"), getEnv("CUDA_DEVICE_ORDER")))
  except CatchableError as e:
    result = ((0, 0, false), "nvidia-smi failed: " & e.msg)

proc probeVram*(): VramInfo {.gcsafe.} =
  ## appendCuda uses CUDA device 0; which card that is is known only in the
  ## cases selectedGpuIndex covers, otherwise the smallest free VRAM counts.
  probeVramWhy().v

proc cudaSlotsFrom*(workers: int, vram: VramInfo, s: GpuSettings,
                    probeWhy = ""): tuple[slots: int, why: string] =
  if s.workersOverride >= 0:
    return (clamp(s.workersOverride, 0, workers), "set by " & s.overrideSource)
  if vram.ok:
    let n = max(0, (vram.freeMiB - s.reserveMiB) div s.sessionMiB)
    return (clamp(n, 0, workers),
      &"free VRAM {vram.freeMiB} MiB, reserve {s.reserveMiB} MiB, {s.sessionMiB} MiB per session")
  let cause = if probeWhy.len > 0: probeWhy else: "nvidia-smi unavailable"
  (min(NoProbeCudaSlots, workers),
    &"{cause}, conservative default of {NoProbeCudaSlots}")

proc computeCudaSlots*(workers: int, s: GpuSettings): tuple[slots: int, why: string] =
  if s.workersOverride >= 0:
    return cudaSlotsFrom(workers, (0, 0, false), s)
  if s.probe != nil:
    return cudaSlotsFrom(workers, s.probe(), s)
  let p = probeVramWhy()
  cudaSlotsFrom(workers, p.v, s, p.why)

proc initGpuGate*(g: var GpuGate, cap: int) =
  g.cap = cap
  g.inUse.store(0)
  g.closed.store(false)

proc tryAcquire*(g: var GpuGate): SlotResult =
  if g.closed.load: return srClosed
  var cur = g.inUse.load
  while true:
    if cur >= g.cap: return srFull
    if g.inUse.compareExchange(cur, cur + 1): return srGranted

proc release*(g: var GpuGate) =
  discard g.inUse.fetchSub(1)

proc close*(g: var GpuGate): bool =
  ## True only for the call that closed the gate.
  not g.closed.exchange(true)

proc inUseNow*(g: var GpuGate): int = g.inUse.load

proc stripAnsi*(s: string): string =
  var i = 0
  while i < s.len:
    if s[i] == '\e' and i + 1 < s.len and s[i + 1] == '[':
      i += 2
      while i < s.len and not (s[i] in {'@' .. '~'}): inc i
      inc i
    else:
      result.add s[i]
      inc i

proc markerLines(output, marker: string): seq[string] =
  for raw in output.split('\n'):
    let l = stripAnsi(raw.strip(chars = {'\r'}))
    if marker in l: result.add l

var cancelFlag: Atomic[bool]

proc requestCancel*() =
  ## Called from the Ctrl-C hook: no CPU retry may start once the batch is
  ## being torn down (WR-02).
  cancelFlag.store(true)

proc cancelRequested*(): bool = cancelFlag.load

const
  StatusControlCExit = 0xC000_013A'u32
    ## Windows: the child was stopped by Ctrl-C / Ctrl-Break, not a crash.
  CrashSignals = [4, 6, 7, 8, 11]
    ## POSIX SIGILL, SIGABRT, SIGBUS, SIGFPE, SIGSEGV.

proc isNativeCrash*(code: int, windows = defined(windows)): bool =
  ## A child that died of a native fault (D-05), as opposed to a normal error
  ## exit, a timeout (124), Ctrl-C or a kill.
  ## Windows: an NTSTATUS error value (0xC0000000 severity bits, e.g.
  ## 0xC0000005 access violation, 0xC0000409 fast-fail) except
  ## STATUS_CONTROL_C_EXIT. POSIX: death by SIGILL/SIGABRT/SIGBUS/SIGFPE/
  ## SIGSEGV, reported by osproc as 128+signal (or -signal).
  if windows:
    let u = uint32(cast[uint](code) and 0xFFFF_FFFF'u)
    (u and 0xC000_0000'u32) == 0xC000_0000'u32 and u != StatusControlCExit
  else:
    for sig in CrashSignals:
      if code == 128 + sig or code == -sig: return true
    false

proc isGpuFailure*(output: string, code: int, attempt: GpuChoice,
                   windows = defined(windows)): bool =
  if attempt == gcCpu: return false
  markerLines(output, GpuFailureMarker).len > 0 or isNativeCrash(code, windows)

proc cudaUnavailable*(output: string): bool =
  ## Only "--gpu cuda requested but CUDA is unavailable: ..." closes the gate;
  ## a session failure or mid-run error may be transient (OOM), and a missing
  ## face model is not a CUDA problem at all (WR-03).
  for l in markerLines(output, GpuFailureMarker):
    if CudaUnavailableText in l: return true

proc hasGpuFallback*(output: string): bool =
  markerLines(output, GpuFallbackMarker).len > 0

proc gpuFailureReason*(output: string, code: int): string =
  let ls = markerLines(output, GpuFailureMarker)
  if ls.len == 0: return "native crash, " & exitCodeText(code)
  let l = ls[0]
  result = l[l.find(GpuFailureMarker) + GpuFailureMarker.len .. ^1].strip
  if result.len > 160: result.setLen 160

proc formatGpuPlan*(s: GpuSettings, slots, workers: int, why: string): string =
  result = &"[batch] GPU: {s.choice} (from {s.source}); "
  if gpuIsGated(s.choice):
    result.add &"CUDA slots {slots} of {workers} worker(s) ({why})"
  else:
    result.add "face detection does not use CUDA slots"

proc overflowLine*(name: string, cap: int): string =
  &"[batch] {name}: no free CUDA slot (cap {cap}); face detection on CPU"

proc closedLine*(name: string): string =
  &"[batch] {name}: CUDA was unavailable earlier in this run; face detection on CPU"

proc retryLine*(name, reason: string): string =
  &"[batch] {name}: GPU face detection failed ({reason}); retrying on CPU"

proc formatGpuSummary*(retried, recovered, overflow: int, closed = 0,
                       retryFailed = 0): string =
  ## `retried` counts only CPU retries that succeeded; a file that failed on
  ## the GPU and again on CPU is `retryFailed` (it is in the failed list).
  ## `closed` files ran on CPU because CUDA was found unavailable earlier in
  ## the run, not because the slot cap was reached (WR-04).
  if retried + recovered + overflow + closed + retryFailed == 0: return ""
  var parts: seq[string]
  if retried + recovered > 0:
    parts.add &"{retried + recovered} file(s) fell back to CPU ({retried} retried on CPU after a GPU failure, {recovered} recovered in-process)"
  if retryFailed > 0:
    parts.add &"{retryFailed} failed on GPU and again on CPU"
  if overflow > 0:
    parts.add &"{overflow} ran on CPU (no free CUDA slot)"
  if closed > 0:
    parts.add &"{closed} ran on CPU (CUDA unavailable earlier in this run)"
  "[batch] GPU: " & parts.join("; ")
