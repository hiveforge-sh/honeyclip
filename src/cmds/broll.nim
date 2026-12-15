## honeyclip broll subcommand
##
## Detects B-roll insertion points from a transcript, generates B-roll clips
## via ComfyUI or Veo, rewrites prompts via Gemini Flash, optionally muxes
## the final video, and writes a marker JSON sidecar.

import std/[strformat, strutils, os, terminal, times]
import ../log
import ../ml/backend
import ../util/fun
import ../util/bar
import ../av
import ../ffmpeg
import ../config
import ../http_client
import ../analyze/[broll, engagement, engagement_types, hooks]
import ../broll/[comfyurl, provider, fitting, flash, markers, render, veo]
import ../transcript/[types, extract]
from ../log import BarType

const helpText = """usage: honeyclip broll file [model] [options]

Auto-generate B-roll inserts at detected timeline points.

Arguments:
  file                    Input video file
  model                   Whisper model (auto-detected from ~/.cache/whisper/)

Options:
  --backend BACKEND       comfyui | veo | auto (default: auto -- local first)
  --comfy-url URL         ComfyUI server URL (default: http://127.0.0.1:8188);
                          https, or http to localhost/127.0.0.1/[::1]
  --allow-insecure-comfy  Allow plain-http ComfyUI on a LAN, WSL or Docker host
                          (also HONEYCLIP_ALLOW_INSECURE_COMFY=1)
  --workflow PATH         ComfyUI workflow JSON template (required for ComfyUI)
  --model NAME            Veo model (default: veo-3.0-fast-generate-001)
  --max-broll N           Cap on inserted B-roll clips (default: derived from duration)
  --min-spacing SECS      Minimum seconds between insertions (default: 30)
  --render                Mux final video with B-roll inserts
  -o, --output PATH       Output path (default: {input}_broll.json or _broll.mp4)
  --gpu BACKEND           Face detection backend: auto (default), cuda, coreml, cpu
                          (not --backend, which picks the B-roll provider)
  --no-faces              Skip face detection (faster; -q no longer turns it off)
  --yes                   Skip cost-confirmation prompt (Veo)
  -q, --quiet             Suppress progress output (face detection still runs)
  --debug                 Show debug information
  --help                  Show this help

Examples:
  honeyclip broll video.mp4                                   # marker JSON, auto backend
  honeyclip broll video.mp4 --backend veo --yes               # Veo, skip cost prompt
  honeyclip broll video.mp4 --workflow wf.json --render -o out.mp4
"""

type BrollArgs* = object
  inputPath*, whisperModel*: string
  backend*: string
  comfyUrl*, workflowPath*: string
  veoModel*: string
  maxBroll*, minSpacingSec*: int
  doRender*: bool
  outputPath*: string
  autoYes*, quiet*, debug*: bool
  gpu*: GpuChoice
  noFaces*, allowInsecureComfy*, showHelp*: bool

proc parseBrollArgs*(cArgs: seq[string]): tuple[args: BrollArgs, code: int, msg: string] =
  ## Pure argument parser: no echo, quit or global writes.
  var a = BrollArgs(backend: "auto", veoModel: "veo-3.0-fast-generate-001",
                    maxBroll: -1, minSpacingSec: 30, gpu: gcAuto)
  var expecting = ""
  for rawKey in cArgs:
    let key = handleKey(rawKey)
    case key
    of "--help", "-h":
      a.showHelp = true
      return (a, 0, "")
    of "--backend":
      expecting = "backend"
    of "--comfy-url":
      expecting = "comfy-url"
    of "--workflow":
      expecting = "workflow"
    of "--model":
      expecting = "model"
    of "--max-broll":
      expecting = "max-broll"
    of "--min-spacing":
      expecting = "min-spacing"
    of "--render":
      a.doRender = true
    of "-o", "--output":
      expecting = "output"
    of "--gpu":
      expecting = "gpu"
    of "--yes":
      a.autoYes = true
    of "--no-faces":
      a.noFaces = true
    of AllowInsecureComfyFlag:
      a.allowInsecureComfy = true
    of "-q", "--quiet":
      a.quiet = true
    of "--debug":
      a.debug = true
    else:
      if key.startsWith("--"):
        return (a, 1, &"Unknown option: {key}")
      case expecting
      of "":
        if a.inputPath == "":
          a.inputPath = key
        elif a.whisperModel == "":
          a.whisperModel = key
        else:
          return (a, 1, &"Unexpected positional argument: {key}")
      of "backend":
        a.backend = key
        expecting = ""
      of "comfy-url":
        a.comfyUrl = key
        expecting = ""
      of "workflow":
        a.workflowPath = key
        expecting = ""
      of "model":
        a.veoModel = key
        expecting = ""
      of "max-broll":
        try:
          a.maxBroll = parseInt(key)
        except ValueError:
          return (a, 1, &"--max-broll requires an integer, got: {key}")
        expecting = ""
      of "min-spacing":
        try:
          a.minSpacingSec = parseInt(key)
        except ValueError:
          return (a, 1, &"--min-spacing requires an integer, got: {key}")
        expecting = ""
      of "gpu":
        try:
          a.gpu = parseGpuChoice(key)
        except ValueError as e:
          return (a, 1, e.msg)
        expecting = ""
      of "output":
        a.outputPath = key
        expecting = ""
      else:
        expecting = ""
  if expecting != "":
    return (a, 1, &"Missing value for --{expecting}")
  (a, 0, "")

proc brollUsesFaces*(a: BrollArgs): bool =
  ## Face detection depends only on --no-faces; -q must not change it.
  not a.noFaces

proc usageExit(msg: string) {.noreturn.} =
  try:
    if not noColor:
      stderr.styledWriteLine(fgRed, bgBlack, "Error! ", msg, resetStyle)
    else:
      stderr.writeLine("Error! " & msg)
  except IOError:
    discard
  quit(2)

proc main*(cArgs: seq[string]) =
  let parsed = parseBrollArgs(cArgs)
  if parsed.code != 0:
    error parsed.msg
  var a = parsed.args
  if a.showHelp:
    echo helpText
    quit(0)
  quiet = a.quiet
  isDebug = a.debug

  if a.inputPath == "":
    echo helpText
    quit(1)

  # Validate the ComfyUI URL before anything touches the network.
  var comfyUrl = if a.comfyUrl != "": a.comfyUrl else: resolveComfyUrl()
  if a.backend.toLowerAscii in ["auto", "", "comfyui"]:
    let optIn = comfyInsecureOptIn(a.allowInsecureComfy)
    let rejection = checkComfyUrl(comfyUrl, optIn)
    if rejection != "":
      usageExit(rejection)
    if not isAllowedBaseUrl(comfyUrl):
      # Deliberately not log.warning: -q must not silence a security notice.
      try:
        stderr.writeLine("Warning! ComfyUI traffic (prompts and generated clips) to " &
          "this server is unencrypted plain http. The opt-in was enabled by " &
          AllowInsecureComfyFlag & " or " & AllowInsecureComfyEnv & ".")
      except IOError:
        discard
    comfyUrl = normalizeComfyUrl(comfyUrl)

  if not fileExists(a.inputPath):
    error &"Input file not found: {a.inputPath}"

  let inputPath = a.inputPath
  var whisperModel = a.whisperModel
  let workflowPath = a.workflowPath
  let quietMode = a.quiet
  let doRender = a.doRender
  let outputPath = a.outputPath
  let autoYes = a.autoYes
  let minSpacingSec = a.minSpacingSec
  let maxBroll = a.maxBroll

  # Resolve config
  let apiKey = resolveGeminiKey()

  let http: HttpClientLike = newRealHttpClient()
  # ComfyUI gets its own client that never follows redirects: only the URL
  # checked above may be contacted (WR-01). Gemini/Veo keep the default,
  # since their file downloads legitimately redirect.
  let comfyHttp: HttpClientLike = newRealHttpClient(maxRedirects = 0)

  # Resolve provider early so we fail fast before long transcript/analysis.
  let prov =
    try:
      resolveProvider(a.backend, comfyUrl, workflowPath, apiKey, a.veoModel, comfyHttp)
    except ValueError as e:
      error e.msg

  # Find whisper model if needed
  if whisperModel == "":
    whisperModel = findWhisperModel()
    if whisperModel == "":
      error "No whisper model found. Download one to ~/.cache/whisper/ or specify path.\nFind models at: https://huggingface.co/ggerganov/whisper.cpp"
    elif not quietMode:
      echo &"Using whisper model: {extractFilename(whisperModel)}"

  if not fileExists(whisperModel):
    error &"Model not found: {whisperModel}"

  var bar = initBar(if quietMode: BarType.none else: BarType.modern)
  defer: bar.destroy()

  # Extract transcript
  var transcript: Transcript
  bar.start(100.0, "Extracting transcript")
  try:
    transcript = extractTranscript(inputPath, whisperModel, "", "")
  except IOError as e:
    error &"Failed to extract transcript: {e.msg}"
  bar.`end`()

  # Open container
  var container: InputContainer
  try:
    container = av.open(inputPath)
  except IOError as e:
    error &"Failed to open media file: {e.msg}"
  defer: container.close()

  if container.video.len == 0 and container.audio.len == 0:
    error "No video or audio stream found"
  let tb = container.analysisRate()

  # The stream's own time_base, not tb (a frame rate for analysis indexing).
  let durationMs = container.streamDurationMs()

  # Analyze engagement
  bar.start(100.0, "Analyzing engagement")
  let engagementTimeline = block:
    try:
      let params = defaultEngagementParams()
      analyzeEngagement(bar, container, inputPath, transcript, tb, params,
                        loadBuiltinPatterns(), brollUsesFaces(a), gpu = a.gpu)
    except Exception as e:
      error &"Failed to analyze engagement: {e.msg}"
  bar.`end`()

  # Detect B-roll insertion points
  var brollParams = defaultBrollParams()
  brollParams.minSpacingMs = int64(minSpacingSec) * 1000
  brollParams.maxInsertions = maxBroll

  let candidates = detectBrollInsertions(transcript, engagementTimeline, brollParams)
  let chosen = selectInsertions(candidates, brollParams, durationMs)

  if chosen.len == 0:
    echo "No B-roll insertion points detected."
    quit(0)

  if not quietMode:
    echo &"Detected {chosen.len} B-roll insertion point(s)"

  # Veo cost gate
  if prov.kind == bpVeo:
    let isTty = isatty(stdout)
    if not confirmVeoCost(chosen.len, prov.model, isTty, autoYes):
      error "Aborted by user (or non-TTY without --yes)."

  # Generate clips
  let outDir = getTempDir() / &"honeyclip_broll_{epochTime():.0f}"
  createDir(outDir)
  defer:
    try: removeDir(outDir) except CatchableError: discard
  var clips: seq[ClipResult]
  var prompts: seq[string]
  for ins in chosen:
    let visualPrompt = rewritePrompt(http, apiKey, ins.contextText)
    prompts.add visualPrompt
    var r = generate(prov, (if prov.kind == bpComfyUI: comfyHttp else: http),
                     ins, visualPrompt, outDir)
    # Apply fitting if needed
    if r.success and abs(r.actualDurationMs - ins.pauseMs) > 200:
      let strat = selectFittingStrategy(r.actualDurationMs, ins.pauseMs)
      if strat notin {fsNone, fsRequestExtra}:
        let fitted = outDir / &"broll_fit_{ins.startMs}.mp4"
        if fitClipDuration(r.clipPath, ins.pauseMs, r.actualDurationMs, strat, fitted):
          r.clipPath = fitted
          r.actualDurationMs = ins.pauseMs
    clips.add r

  # Determine output paths
  let (dir, name, ext) = splitFile(inputPath)
  let defaultMarker = dir / name & "_broll.json"
  let defaultRender = dir / name & "_broll" & ext
  let resolvedOut = if outputPath != "": outputPath
                    elif doRender: defaultRender
                    else: defaultMarker

  if doRender:
    let markerSidecar = changeFileExt(resolvedOut, "json")
    writeBrollMarkersJson(inputPath, chosen, clips, prompts, markerSidecar)
    if not renderWithBroll(inputPath, chosen, clips, durationMs, resolvedOut):
      error &"Render failed; marker JSON written to {markerSidecar}"
    if not quietMode:
      info &"Wrote {resolvedOut} and marker sidecar {markerSidecar}"
  else:
    writeBrollMarkersJson(inputPath, chosen, clips, prompts, resolvedOut)
    if not quietMode:
      info &"Wrote {resolvedOut}"
