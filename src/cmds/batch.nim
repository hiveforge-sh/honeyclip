import std/[strformat, strutils, os, times, sequtils]
import ../log
import ../http_client
import ../config as hcconfig
import ../exportkinds
import ../batch/[templates, discover, runner, checkpoint, validate, progress, gpugate]
import ../ml/backend
import ../social/[types, runner as postrunner, batchpost, probe]

type
  BatchArgs* = object
    inputPath*, templatePath*, outputDir*: string
    jobs*: int
    gpu*: string
    gpuWorkers*: int
    resume*, dryRun*, check*, postFlag*, postDryRun*, yes*: bool
    postTo*: seq[Platform]

const UsageText = "Usage: honeyclip batch <input-path> --template <template.toml> [options]\n\n" &
  "Options:\n" &
  "  -t, --template FILE    TOML template with processing settings (required)\n" &
  "  -o, --output DIR       Output directory (default: same as input)\n" &
  "  -j, --jobs N           Number of parallel workers (default: CPU cores)\n" &
  "  --gpu BACKEND          Face detection backend for engage: auto (default), cuda, coreml, cpu (also HONEYCLIP_GPU, template gpu)\n" &
  "  --gpu-workers N        Max files on CUDA at once (default: from free VRAM; 0 = all CPU; also HONEYCLIP_GPU_WORKERS)\n" &
  "  --resume               Resume from previous checkpoint\n" &
  "  --check                Validate the template and show the plan without processing\n" &
  "  --dry-run              Show what would be processed without doing it\n" &
  "  --post                 Post each output afterwards (metadata from the template [post] section)\n" &
  "  --post-to LIST         Platforms to post to (youtube,tiktok,instagram); implies --post\n" &
  "  --post-dry-run         Show what would be posted without uploading; implies --post\n" &
  "  --yes                  Skip the posting confirmation (required when not interactive)"

proc parseBatchArgs*(cArgs: seq[string]): tuple[args: BatchArgs, code: int, msg: string] =
  ## No echo/quit: usage problems come back as code 2 plus a message.
  var a = BatchArgs(gpuWorkers: -1)
  var i = 0
  template bad(m: string) =
    return (a, 2, m)
  while i < cArgs.len:
    let arg = cArgs[i]
    case arg
    of "--template", "-t":
      inc i
      if i >= cArgs.len: bad "--template requires a file"
      a.templatePath = cArgs[i]
    of "--output", "-o":
      inc i
      if i >= cArgs.len: bad "--output requires a directory"
      a.outputDir = cArgs[i]
    of "--jobs", "-j":
      inc i
      if i >= cArgs.len: bad "--jobs requires a number"
      try:
        a.jobs = parseInt(cArgs[i])
      except ValueError:
        bad &"--jobs requires a whole number, got '{cArgs[i]}'"
      if a.jobs < 0: bad &"--jobs must not be negative, got '{cArgs[i]}'"
    of "--gpu":
      inc i
      if i >= cArgs.len: bad "--gpu requires a backend (auto, cuda, coreml or cpu)"
      try:
        discard parseGpuChoice(cArgs[i])
      except ValueError as e:
        bad e.msg
      a.gpu = cArgs[i]
    of "--gpu-workers":
      inc i
      if i >= cArgs.len: bad "--gpu-workers requires a number"
      try:
        a.gpuWorkers = parseInt(cArgs[i])
      except ValueError:
        bad &"--gpu-workers requires a whole number >= 0, got '{cArgs[i]}'"
      if a.gpuWorkers < 0: bad &"--gpu-workers requires a whole number >= 0, got '{cArgs[i]}'"
    of "--resume": a.resume = true
    of "--dry-run": a.dryRun = true
    of "--check": a.check = true
    of "--post": a.postFlag = true
    of "--post-dry-run":
      a.postFlag = true
      a.postDryRun = true
    of "--yes": a.yes = true
    of "--post-to":
      inc i
      if i >= cArgs.len: bad "--post-to requires a platform list"
      try:
        a.postTo = parsePlatformList(cArgs[i])
      except ValueError as e:
        bad &"Invalid --post-to: {e.msg}"
      a.postFlag = true
    else:
      if a.inputPath == "":
        a.inputPath = arg
      else:
        bad &"Unknown argument: {arg}"
    inc i
  (a, 0, "")

proc planSteps*(tmpl: BatchTemplate): seq[string] =
  result = @[]
  if tmpl.engage.strip() != "":
    var notes: seq[string] = @[]
    if tmpl.noFaces: notes.add "no faces"
    if tmpl.noTranscript: notes.add "no transcript"
    result.add(if notes.len > 0: "engage pre-step (" & notes.join(", ") & ")"
               else: "engage pre-step")
  if isNleKind(tmpl.outputFormat):
    result.add "edit (export " & tmpl.outputFormat.strip() & ")"
    return
  result.add "edit"
  let b = tmpl.brand
  if b.captionStyle.enabled:
    let p = if b.captionStyle.preset != "": b.captionStyle.preset else: "default"
    result.add &"captions ({p})"
  if b.watermark.enabled:
    let p = if b.watermark.position != "": b.watermark.position else: "bottom-right"
    result.add &"watermark ({p})"
  if b.introOutro.introPath != "" or b.introOutro.outroPath != "":
    result.add "intro/outro join"

proc formatPlan*(files: seq[string], tmpl: BatchTemplate, inputRoot, outputDir: string,
    postTargets: seq[string]): string =
  var lines = @[&"[batch] Plan for {files.len} file(s):"]
  for f in files:
    lines.add &"  {f} -> {plannedOutput(f, inputRoot, outputDir, tmpl.outputSuffix, tmpl.outputFormat)}"
  lines.add "  Steps: " & planSteps(tmpl).join(" -> ")
  if postTargets.len > 0:
    lines.add "  Post: " & postTargets.join(", ") & " (after confirmation)"
  lines.join("\n")

proc usageFail(msg: string) {.noreturn.} =
  if msg != "": echo &"Error! {msg}\n"
  echo UsageText
  quit 2

proc main*(cArgs: seq[string]) =
  let parsed = parseBatchArgs(cArgs)
  if parsed.code != 0: usageFail(parsed.msg)
  let args = parsed.args
  if args.inputPath == "": usageFail("")
  if args.templatePath == "": usageFail("Template file required. Use --template <file.toml>")
  if not fileExists(args.templatePath):
    echo &"Error! Template file not found: {args.templatePath}"
    quit 2

  var tmpl: BatchTemplate
  try:
    tmpl = loadTemplate(args.templatePath)
  except IOError as e:
    echo &"Error! {e.msg}"
    quit 2

  let ctx = defaultValidateCtx(tmpl)
  var report = validateAll(tmpl, ctx)
  let gr = resolveGpuSettings(args.gpu, args.gpuWorkers, getEnv(GpuEnv),
    getEnv(GpuWorkersEnv), getEnv(GpuReserveEnv), getEnv(GpuSessionEnv), tmpl.gpu)
  for p in gr.problems:
    report.problems.add p

  let outputDir = if args.outputDir != "": args.outputDir else: tmpl.outputDir
  let inputRoot = if dirExists(args.inputPath): args.inputPath
                  else: parentDir(args.inputPath)
  # A missing input or an unreadable folder is a usage problem: one Error!
  # line and exit 2, never a traceback (WR-10).
  var found: seq[string]
  try:
    found = findVideoFiles(args.inputPath)
  except OSError, IOError:
    echo &"Error! {getCurrentExceptionMsg()}"
    quit 2
  let files = filterBatchInputs(found, inputRoot, outputDir,
                                tmpl.outputSuffix, tmpl.outputFormat)
  if files.len == 0:
    echo &"Error! No video files found at: {args.inputPath}"
    quit 2
  for p in checkOutputs(files, tmpl, inputRoot, outputDir, brandCaps(ctx)):
    report.problems.add p

  for n in report.notices:
    echo &"[batch] Notice: {n}"
  for w in report.warnings & validateTemplate(tmpl):
    echo &"[batch] Warning: {w}"
  let gpuWarn = gpuNoEffectWarning(gr.s.source, tmpl.engage.strip() != "", tmpl.noFaces)
  if gpuWarn != "": echo &"[batch] Warning: {gpuWarn}"

  if report.problems.len > 0:
    echo &"Error! Template has {report.problems.len} problem(s):"
    echo formatProblems(report)
    quit 2

  let posting = args.postFlag or tmpl.post.enabled
  if posting:
    # Platform problems are template/argument problems: refuse them before
    # any file is processed (exit 2), not after the work is done (WR-09).
    let pre = planBatchPosts(@[], tmpl.post, args.postTo, now())
    if pre.err != "":
      echo &"Error! {pre.err}"
      quit 2
  if args.check:
    var targets: seq[string] = @[]
    if posting:
      targets = if args.postTo.len > 0: args.postTo.mapIt($it) else: tmpl.post.to
    echo formatPlan(files, tmpl, inputRoot, outputDir, targets)
    if tmpl.engage.strip() != "" and not tmpl.noFaces:
      let isDone = proc (p: string): bool =
        fileExists(plannedOutput(p, inputRoot, outputDir, tmpl.outputSuffix,
                                 tmpl.outputFormat))
      let workers = effectiveWorkers(args.jobs, plannedPendingCount(files,
        args.inputPath, absolutePath(args.templatePath), args.resume, isDone))
      let cap = if gpuIsGated(gr.s.choice): computeCudaSlots(workers, gr.s)
                else: (slots: 0, why: "")
      echo formatGpuPlan(gr.s, cap.slots, workers, cap.why)
    # Validation already ran the brand ffmpeg and refused any missing
    # component (BRAND-07, WR-01), so this names what was actually checked.
    let brandFilters = neededFilters(tmpl)
    if brandFilters.len > 0 and ctx.brandProbed:
      echo "[batch] Brand: " & ctx.brandBin & " runs, filters OK (" &
        brandFilters.join(", ") & ")"
    echo "[batch] Template OK"
    quit 0

  echo &"[batch] Template: {args.templatePath}"
  echo &"[batch] Found {files.len} video file(s)"
  echo "[batch] Steps: " & planSteps(tmpl).join(" -> ")

  if args.dryRun:
    echo "[batch] Dry run -- files that would be processed:"
    for f in files:
      echo &"  {f}"
    return

  if args.resume and not hasCheckpoint(args.inputPath):
    echo "[batch] No checkpoint found. Starting from scratch."

  let config = BatchConfig(
    tmpl: tmpl,
    inputPath: args.inputPath,
    outputDir: outputDir,
    jobs: args.jobs,
    resume: args.resume,
    templatePath: absolutePath(args.templatePath),
    exePath: "",
    whisperModel: ctx.whisperModel,
    gpu: gr.s,
    gpuSet: true
  )
  let batchReport = runBatch(config)

  # The run summary and failure list come first, so no posting problem can
  # hide them (WR-09).
  let ok = batchReport.total - batchReport.failedCount
  echo &"[batch] Done: {ok} succeeded, {batchReport.failedCount} failed of {batchReport.total}"
  let gsum = formatGpuSummary(batchReport.gpuRetried, batchReport.gpuRecovered,
                              batchReport.gpuOverflow, batchReport.gpuClosed,
                              batchReport.gpuRetryFailed)
  if gsum.len > 0: echo gsum
  if batchReport.failedCount > 0:
    echo formatFailureSummary(batchReport.failed.mapIt((path: it.path, err: it.error)))

  var postCode = 0
  if posting:
    var outputs: seq[BatchOutput]
    for r in batchReport.completed:
      if r.outputPath != "":
        outputs.add (input: r.path, output: r.outputPath)
    if outputs.len == 0:
      echo "[batch] Nothing to post."
    else:
      block post:
        let planned = planBatchPosts(outputs, tmpl.post, args.postTo, now())
        if planned.err != "":
          echo &"Error! {planned.err}"
          postCode = 1
          break post
        for w in planned.warnings:
          echo &"[batch] Warning: {w}"
        var deps: postrunner.RunnerDeps
        try:
          deps = defaultDeps(newLazyHttpClient(timeoutMs = 300_000), factsFromMedia)
        except hcconfig.ConfigError as e:
          echo &"Error! {e.msg}"
          postCode = 1
          break post
        postCode = runBatchPosts(planned.opts, deps, args.postDryRun, args.yes)
    if postCode != 0 and batchReport.failedCount > 0:
      echo &"[batch] Posting failed, and {batchReport.failedCount} file(s) failed (listed above)."

  # Exit 2 is kept for problems found before processing. After processing,
  # any failed file or post is non-zero; a post code above 1 wins.
  var code = if batchReport.failedCount > 0: 1 else: 0
  if postCode > code: code = postCode
  if code != 0: quit code
