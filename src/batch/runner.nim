## Batch runner: per-file pipeline (engage pre-step -> edit -> brand steps) as
## argv-list subprocesses, exactly `-j` workers, per-file progress and
## checkpointing, and a BatchReport for the posting handoff.

import std/[os, strformat, strutils, cpuinfo, times, atomics, locks, json]
import malebolgia
import ./templates
import ./checkpoint
import ./discover
import ./exec
import ./progress
import ./gpugate
import ../ml/backend
import ./brandsteps
import ../util/exe
import ../util/engagepath
import ../exportkinds

type
  BatchConfig* = object
    tmpl*: BatchTemplate
    inputPath*: string
    outputDir*: string
    jobs*: int
    resume*: bool
    templatePath*: string
    exePath*: string          ## "" means getAppFilename()
    whisperModel*: string
    progressWrite*: WriteProc ## nil = stdout (test hook)
    stepTimeoutMs*: int       ## per subprocess; 0 = from env, <0 = none (WR-14)
    gpu*: GpuSettings
    gpuSet*: bool             ## false = defaultGpuSettings() (tests, older callers)

  BatchResult* = object
    path*: string
    success*: bool
    error*: string
    durationMs*: int64
    outputPath*: string
    startedAt*, endedAt*: float
    notice*: string             ## skipped-step note on success (WR-12)
    gpuRetried*, gpuRecovered*, gpuOverflow*: bool
      ## gpuRetried: the CPU retry after a GPU failure succeeded (WR-04)
    gpuClosed*: bool            ## CPU because the CUDA gate had closed
    gpuRetryFailed*: bool       ## GPU failure, and the CPU retry failed too

  BatchReport* = object
    results*: seq[BatchResult]    ## this run's results, in input order
    completed*: seq[BatchResult]  ## every completed input (this and earlier runs)
    failed*: seq[BatchResult]
    failedCount*, total*: int
    gpuRetried*, gpuRecovered*, gpuOverflow*: int
    gpuClosed*, gpuRetryFailed*: int
    cudaSlots*: int               ## -1 when engage is not CUDA-gated

proc engageArgs*(input: string, tmpl: BatchTemplate, gpu = ""): seq[string] =
  ## The pre-step writes `<file name>.engage.json` beside the input (D-22), the
  ## name the editor reads first, so same-stem inputs never share it (CR-02).
  result = @["engage", input, "-q", "-o", engageJsonPath(input)]
  if tmpl.noFaces: result.add "--no-faces"
  if tmpl.noTranscript: result.add "--no-transcript"
  if gpu != "" and not tmpl.noFaces: result.add ["--gpu", gpu]

proc effectiveWorkers*(jobs, pending: int): int =
  ## Worker count for a run: jobs <= 0 means all processors, clamped to the
  ## pending files and the thread pool size.
  let w = if jobs <= 0: cpuinfo.countProcessors() else: jobs
  max(1, min(w, min(pending, ThreadPoolSize)))

proc plannedPendingCount*(files: seq[string], inputPath, templatePath: string,
                          resume: bool, isDone: proc(p: string): bool): int =
  ## How many files runBatch would process: all of them, or with --resume and
  ## a usable checkpoint the ones it still has to do. `--check` sizes its
  ## worker count from this, like the real run (IN-02).
  if not resume: return files.len
  var st: CheckpointState
  if not tryLoadCheckpoint(checkpointPath(inputPath), st): return files.len
  if st.checkpointMismatch(templatePath, inputPath).len > 0: return files.len
  st.pendingFiles(files, isDone).len

proc engageOptionsMatch*(p: string, tmpl: BatchTemplate): bool =
  ## True when the JSON at `p` records (in "analysis") the same noFaces /
  ## noTranscript the template asks for. Files without that record (older
  ## versions, hand-made) never match, so the pre-step re-runs (WR-05).
  try:
    let j = parseFile(p)
    let a = j{"analysis"}
    if a == nil or a.kind != JObject: return false
    let nf = a{"no_faces"}
    let nt = a{"no_transcript"}
    if nf == nil or nt == nil or nf.kind != JBool or nt.kind != JBool: return false
    result = nf.getBool() == tmpl.noFaces and nt.getBool() == tmpl.noTranscript
  except CatchableError:
    result = false

proc engageFresh*(input: string, tmpl: BatchTemplate): bool =
  ## True when <dir>/<file name>.engage.json exists, is not older than the
  ## input, and was made with the template's noFaces / noTranscript (WR-05).
  ## The legacy `<stem>.engage.json` is never trusted here: it may belong to a
  ## same-stem sibling, and re-running the pre-step is cheap and safe.
  let p = engageJsonPath(input)
  try:
    result = fileExists(p) and fileExists(input) and
      getLastModificationTime(p) >= getLastModificationTime(input) and
      engageOptionsMatch(p, tmpl)
  except CatchableError:
    result = false

proc editorArgs*(input, output: string, tmpl: BatchTemplate): seq[string] =
  result = tmpl.toArgs() & @["-o", output, "--no-open", "--progress", "none", "-q", input]

const StepTimeoutEnv* = "HONEYCLIP_BATCH_STEP_TIMEOUT"

proc stepTimeoutFromEnv*(value: string): tuple[ms: int, warning: string] =
  ## Minutes (decimals allowed) from HONEYCLIP_BATCH_STEP_TIMEOUT. Unset or
  ## empty means no timeout: a long legitimate encode must never be cut off,
  ## so the limit is opt-in (WR-14).
  let v = value.strip()
  if v.len == 0: return (0, "")
  try:
    let m = parseFloat(v)
    if m > 0: return (int(m * 60_000), "")
  except ValueError:
    discard
  (0, &"{StepTimeoutEnv}='{v}' is not a positive number of minutes; no step timeout")

proc addNotice(r: var BatchResult, n: string) =
  if n.len == 0: return
  if r.notice.len > 0: r.notice.add "; "
  r.notice.add n

proc processOneFile*(input: string, tmpl: BatchTemplate, inputRoot, outputDir,
                     exePath, whisperModel: string, timeoutMs = 0,
                     gpu = gcAuto, gate: ptr GpuGate = nil,
                     prog: ptr BatchProgress = nil): BatchResult =
  let started = epochTime()
  var output = ""
  var gpuRetried, gpuRecovered, gpuOverflow, gpuClosed, gpuRetryFailed = false
  var gpuNotes: seq[string]
  proc finish(ok: bool, err: string): BatchResult =
    let ended = epochTime()
    BatchResult(path: input, success: ok, error: err, outputPath: output,
                durationMs: max(1'i64, int64((ended - started) * 1000)),
                startedAt: started, endedAt: ended,
                gpuRetried: gpuRetried, gpuRecovered: gpuRecovered,
                gpuOverflow: gpuOverflow, gpuClosed: gpuClosed,
                gpuRetryFailed: gpuRetryFailed, notice: gpuNotes.join("; "))
  # With brand steps, the edit and every brand pass work on `<name>.brand0<ext>`
  # (a brand temp name, never rediscovered as an input) and the result is moved
  # to the output name only when every step succeeded. On failure the temp is
  # deleted, so an unbranded or half-branded file never sits at the output
  # name (WR-04).
  var work = ""
  try:
    output = plannedOutput(input, inputRoot, outputDir, tmpl.outputSuffix,
                           tmpl.outputFormat)
    createDir(parentDir(output))
    let branded = not isNleKind(tmpl.outputFormat) and anyBrandSteps(tmpl.brand)
    work = if branded: brandTempPath(output, 0) else: output

    if tmpl.engage != "" and not engageFresh(input, tmpl):
      let name = extractFilename(input)
      let faces = not tmpl.noFaces
      var attempt = gpu
      var holding = false
      if faces and gate != nil and gpuIsGated(gpu):
        case gate[].tryAcquire()
        of srGranted: holding = true
        of srFull:
          attempt = gcCpu
          gpuOverflow = true
          gpuNotes.add NoticeOverflow
          progressNote(prog, overflowLine(name, gate[].cap))
        of srClosed:
          attempt = gcCpu
          gpuClosed = true
          gpuNotes.add NoticeClosed
          progressNote(prog, closedLine(name))
      var eo: string
      var ec: int
      try:
        (eo, ec) = runCaptured(exePath,
          engageArgs(input, tmpl, if faces: $attempt else: ""),
          timeoutMs = timeoutMs)
      finally:
        if holding: gate[].release()
      if ec == 0:
        if hasGpuFallback(eo):
          gpuRecovered = true
          gpuNotes.add NoticeRecovered
      elif faces and isGpuFailure(eo, ec, attempt) and not cancelRequested():
        let reason = gpuFailureReason(eo, ec)
        if cudaUnavailable(eo) and gate != nil and gate[].close():
          progressNote(prog, GateClosedNotice)
        progressNote(prog, retryLine(name, reason))
        gpuNotes.add NoticeRetried
        let (eo2, ec2) = runCaptured(exePath, engageArgs(input, tmpl, "cpu"),
                                     timeoutMs = timeoutMs)
        if ec2 != 0:
          gpuRetryFailed = true
          return finish(false, "engage: " & failureText(eo2, ec2) &
            " (after GPU failure: " & reason & ")")
        gpuRetried = true
      else:
        return finish(false, "engage: " & failureText(eo, ec))

    let (o, c) = runCaptured(exePath, editorArgs(input, work, tmpl), timeoutMs = timeoutMs)
    if c != 0:
      if branded: cleanTmp(work)
      return finish(false, "edit: " & failureText(o, c))
    if not fileExists(work):
      let tail = errorTail(o)
      return finish(false, "edit: no output produced" &
        (if tail.len > 0: " (" & tail & ")" else: ""))

    if branded:
      let r = runBrandSteps(work, tmpl.brand,
        BrandCtx(exePath: exePath, ffmpeg: bundledFfmpegBin(), whisperModel: whisperModel,
                 timeoutMs: timeoutMs))
      if not r.ok:
        cleanTmp(work)
        return finish(false, r.step & ": " & r.err)
      let e = replaceOutput(work, output)
      if e.len > 0:
        cleanTmp(work)
        return finish(false, "output: " & e)
      result = finish(true, "")
      addNotice(result, r.notice)
      return
    result = finish(true, "")
  except CatchableError as e:
    if work.len > 0 and work != output: cleanTmp(work)
    result = finish(false, e.msg)

type
  SharedCtx = object
    files: seq[string]
    tmpl: BatchTemplate
    inputRoot, outputDir, exePath, whisperModel, cpPath: string
    timeoutMs: int
    gpu: GpuChoice
    gate: GpuGate
    gateOn: bool
    next: Atomic[int]
    results: seq[BatchResult]
    state: CheckpointState
    progress: BatchProgress
    cpWarned: bool              ## guarded by progress.lock (WR-07)

proc checkpointWarning*(path, msg: string): string =
  &"[batch] Warning: could not write checkpoint {path}: {msg}; --resume will not work"

proc trySaveCheckpoint(state: CheckpointState, path: string, warned: var bool,
                       write: WriteProc) =
  ## Saves the checkpoint; on failure warns once per run instead of failing
  ## silently, so a run on a read-only folder does not look resumable (WR-07).
  try:
    state.saveCheckpoint(path)
  except CatchableError as e:
    if not warned:
      warned = true
      write(checkpointWarning(path, e.msg))

proc workerLoop(ctx: ptr SharedCtx) {.gcsafe.} =
  while true:
    let i = ctx.next.fetchAdd(1)
    if i >= ctx.files.len: break
    let r = processOneFile(ctx.files[i], ctx.tmpl, ctx.inputRoot, ctx.outputDir,
                           ctx.exePath, ctx.whisperModel, ctx.timeoutMs, ctx.gpu,
                           (if ctx.gateOn: addr ctx.gate else: nil),
                           addr ctx.progress)
    acquire(ctx.progress.lock)
    try:
      ctx.results[i] = r
      if r.success: ctx.state.markCompleted(r.path)
      else: ctx.state.markFailed(r.path, r.error)
      trySaveCheckpoint(ctx.state, ctx.cpPath, ctx.cpWarned, ctx.progress.write)
    finally:
      release(ctx.progress.lock)
    fileDone(addr ctx.progress, extractFilename(r.path), r.success,
             r.durationMs.float / 1000.0, r.error, r.notice)

proc tallyGpu*(rep: var BatchReport) =
  ## GPU counters for the summary, from this run's results (WR-04). A file is
  ## in at most one of retried / retryFailed / overflow / closed.
  rep.gpuRetried = 0
  rep.gpuRecovered = 0
  rep.gpuOverflow = 0
  rep.gpuClosed = 0
  rep.gpuRetryFailed = 0
  for r in rep.results:
    # By flag, not by r.success: a file whose CPU retry worked but whose edit
    # step failed later still fell back to CPU successfully.
    if r.gpuRetried: inc rep.gpuRetried
    if r.gpuRetryFailed: inc rep.gpuRetryFailed
    if r.gpuRecovered: inc rep.gpuRecovered
    if r.gpuOverflow: inc rep.gpuOverflow
    if r.gpuClosed: inc rep.gpuClosed

proc runBatch*(config: BatchConfig): BatchReport {.discardable.} =
  ## Runs the batch; returns this run's results plus every completed input.
  let outputDir = if config.outputDir != "": config.outputDir else: config.tmpl.outputDir
  let inputRoot = if dirExists(config.inputPath): config.inputPath
                  else: parentDir(config.inputPath)
  let exePath = if config.exePath != "": config.exePath else: getAppFilename()
  let suffix = config.tmpl.outputSuffix
  let fmt = config.tmpl.outputFormat

  let allFiles = filterBatchInputs(findVideoFiles(config.inputPath), inputRoot,
                                   outputDir, suffix, fmt)
  let cpPath = checkpointPath(config.inputPath)
  let isDone = proc (p: string): bool {.closure.} =
    fileExists(plannedOutput(p, inputRoot, outputDir, suffix, fmt))

  let write: WriteProc = if config.progressWrite != nil: config.progressWrite
                        else: stdoutWrite
  var cpWarned = false
  var state: CheckpointState
  var pending: seq[string]
  var loaded = false
  if config.resume:
    loaded = tryLoadCheckpoint(cpPath, state)
    if not loaded:
      if fileExists(cpPath):
        echo "[batch] Checkpoint unreadable; starting from scratch."
      else:
        echo "[batch] No checkpoint found. Starting from scratch."
    else:
      let why = state.checkpointMismatch(config.templatePath, config.inputPath)
      if why.len > 0:
        write(&"[batch] Warning: ignoring checkpoint {cpPath}: {why}; starting from scratch.")
        loaded = false
  if loaded:
    pending = state.pendingFiles(allFiles, isDone)
    var retry = 0
    for f in pending:
      if state.isFailed(f): inc retry
    echo &"[batch] Resuming: {pending.len} files remaining ({state.completed.len} completed, {retry} to retry)"
  else:
    state = newCheckpoint(config.templatePath, config.inputPath, allFiles.len)
    pending = allFiles
  state.totalFiles = allFiles.len

  result.cudaSlots = -1
  if pending.len == 0:
    echo "[batch] No files to process."
  else:
    if config.jobs > ThreadPoolSize:
      echo &"[batch] Notice: -j {config.jobs} limited to {ThreadPoolSize} workers"
    let workers = effectiveWorkers(config.jobs, pending.len)
    echo &"[batch] Processing {pending.len} files with {workers} worker(s)"
    var timeoutMs = config.stepTimeoutMs
    if timeoutMs == 0:
      let t = stepTimeoutFromEnv(getEnv(StepTimeoutEnv))
      if t.warning.len > 0: write("[batch] Warning: " & t.warning)
      timeoutMs = t.ms
    if timeoutMs > 0:
      write(&"[batch] Notice: each step is stopped after {timeoutText(timeoutMs)} ({StepTimeoutEnv})")
    else:
      timeoutMs = 0

    let ctx = createShared(SharedCtx)
    ctx.files = pending
    ctx.tmpl = config.tmpl
    ctx.inputRoot = inputRoot
    ctx.outputDir = outputDir
    ctx.exePath = exePath
    ctx.whisperModel = config.whisperModel
    ctx.cpPath = cpPath
    ctx.timeoutMs = timeoutMs
    let gs = if config.gpuSet: config.gpu else: defaultGpuSettings()
    ctx.gpu = gs.choice
    let engageFaces = config.tmpl.engage.strip() != "" and not config.tmpl.noFaces
    var cudaSlots = -1
    if engageFaces and gpuIsGated(gs.choice):
      let c = computeCudaSlots(workers, gs)
      initGpuGate(ctx.gate, c.slots)
      ctx.gateOn = true
      cudaSlots = c.slots
      write(formatGpuPlan(gs, c.slots, workers, c.why))
    elif engageFaces:
      write(formatGpuPlan(gs, 0, workers, ""))
    ctx.results = newSeq[BatchResult](pending.len)
    ctx.state = state
    initProgress(addr ctx.progress, pending.len)
    if config.progressWrite != nil:
      ctx.progress.write = config.progressWrite
    ctx.next.store(0)

    var m = createMaster()
    m.awaitAll:
      for w in 0 ..< workers:
        m.spawn workerLoop(ctx)

    result.results = ctx.results
    state = ctx.state
    cpWarned = ctx.cpWarned
    deinitProgress(addr ctx.progress)
    reset(ctx[])
    freeShared(ctx)

    result.cudaSlots = cudaSlots
    for r in result.results:
      if not r.success: result.failed.add r
    tallyGpu(result)
    result.failedCount = result.failed.len

  # Report completed inputs under this run's spelling of their path, so an
  # earlier run with `vids` and this one with `.\vids\` still match (WR-08).
  for p in allFiles:
    if state.isCompleted(p) and isDone(p):
      result.completed.add BatchResult(path: p, success: true,
        outputPath: plannedOutput(p, inputRoot, outputDir, suffix, fmt))
  result.total = allFiles.len
  trySaveCheckpoint(state, cpPath, cpWarned, write)
