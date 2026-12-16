import std/[strformat, strutils, os, json, algorithm, times, terminal]
import ../log
import ../ml/backend
from ../ml/detector import lastBackendDecision
import ../util/fun
import ../util/bar
import ../util/engagepath
import ../av
import ../ffmpeg
import ../analyze/[engagement, engagement_types, hooks]
import ../transcript/[types, extract]

# Import BarType from log for initBar
from ../log import BarType

proc paramsToJson*(params: EngagementParams): JsonNode =
  ## Convert engagement params to JSON
  %* {
    "audio_weight": params.audioWeight,
    "motion_weight": params.motionWeight,
    "speech_weight": params.speechWeight,
    "hook_boost": params.hookBoost,
    "face_boost_per_face": params.faceBoostPerFace,
    "min_segment_duration_ms": params.minSegmentDurationMs,
    "merge_threshold": params.mergeThreshold,
    "normalize_low_pct": params.normalizeLowPct,
    "normalize_high_pct": params.normalizeHighPct
  }

proc segmentToJson*(seg: EngagementSegment): JsonNode =
  ## Convert engagement segment to JSON
  %* {
    "start_ms": seg.startMs,
    "end_ms": seg.endMs,
    "text": seg.text,
    "score": seg.score,
    "score_relative": seg.scoreRelative,
    "score_absolute": seg.scoreAbsolute,
    "audio_score": seg.audioScore,
    "motion_score": seg.motionScore,
    "speech_score": seg.speechScore,
    "has_hook": seg.hasHook,
    "hooks": seg.hookMatches,
    "face_count": seg.faceCount,
    "speaker": seg.speaker
  }

proc analysisOptionsJson*(noFaces, noTranscript: bool): JsonNode =
  ## Which analyses produced a timeline. Stored in the JSON as "analysis" so a
  ## cached file can be checked against the options a caller wants (WR-05).
  %* {"no_faces": noFaces, "no_transcript": noTranscript}

proc timelineToJson*(timeline: EngagementTimeline, compact: bool = false,
                     analysis: JsonNode = nil): string =
  ## Convert engagement timeline to JSON
  var root = %* {
    "duration_ms": timeline.duration,
    "avg_score": timeline.avgScore,
    "hook_count": timeline.hookCount,
    "params": paramsToJson(timeline.params),
    "segments": newJArray()
  }

  for seg in timeline.segments:
    root["segments"].add(segmentToJson(seg))
  if analysis != nil:
    root["analysis"] = analysis

  if compact:
    result = $root
  else:
    result = root.pretty()

proc formatTimestamp*(ms: int64): string =
  ## Format milliseconds as [M:SS]
  let totalSeconds = ms div 1000
  let minutes = totalSeconds div 60
  let seconds = totalSeconds mod 60
  &"[{minutes}:{seconds:02}]"

proc printSummary*(timeline: EngagementTimeline) =
  ## Print human-readable summary to stdout
  echo ""
  echo "Engagement Analysis Summary"
  echo "==========================="

  # Duration and average
  let durationSec = timeline.duration div 1000
  let minutes = durationSec div 60
  let seconds = durationSec mod 60
  echo &"Duration: {minutes}m {seconds}s"
  echo &"Average Score: {timeline.avgScore:.1f}"
  echo &"Hooks Detected: {timeline.hookCount}"
  echo ""

  # Top segments (highest scores)
  echo "Top Segments:"
  var sortedSegs = timeline.segments
  sortedSegs.sort(proc(a, b: EngagementSegment): int = cmp(b.score, a.score))

  let topCount = min(5, sortedSegs.len)
  for i in 0 ..< topCount:
    let seg = sortedSegs[i]
    let startTime = formatTimestamp(seg.startMs)
    let endTime = formatTimestamp(seg.endMs)
    # Truncate text to 50 chars
    var text = seg.text
    if text.len > 50:
      text = text[0..47] & "..."
    echo &"  {i+1}. {startTime}-{endTime} Score: {seg.score:.0f} \"{text}\""

  echo ""

  # Score distribution
  echo "Score Distribution:"
  var high = 0
  var medium = 0
  var low = 0
  for seg in timeline.segments:
    if seg.score >= 75.0:
      high += 1
    elif seg.score >= 50.0:
      medium += 1
    else:
      low += 1
  echo &"  High (75-100): {high} segments"
  echo &"  Medium (50-74): {medium} segments"
  echo &"  Low (0-49): {low} segments"
  echo ""

proc generateOutputPath*(inputPath: string, outputDir: string, ext: string): string =
  ## Generate output file path
  ## If outputDir is empty, use same directory as input
  let (dir, name, _) = splitFile(inputPath)
  let targetDir = if outputDir != "": outputDir else: dir
  result = targetDir / name & ext

proc main*(cArgs: seq[string]) =
  var inputPath: string = ""
  var model: string = ""
  var outputPath: string = ""
  var outputDir: string = ""
  var hooksPath: string = ""
  var showSummary: bool = false
  var useStdout: bool = false
  var compact: bool = false
  var noFaces: bool = false
  var noTranscript: bool = false
  var isDebug: bool = false
  var quietMode: bool = false
  var verboseMode: bool = false

  var expecting: string = ""
  var gpu = gcAuto
  for rawKey in cArgs:
    let key = handleKey(rawKey)
    case key:
    of "--help", "-h":
      echo """usage: honeyclip engage file [model] [options]

Analyze video engagement with audio, motion, speech, and face detection

Arguments:
  file                    Input video file
  model                   Whisper model (auto-detected from ~/.cache/whisper/)

Options:
  -o, --output PATH       Output JSON path (default: <file name>.engage.json beside the input, e.g. talk.mp4.engage.json)
  --summary               Print summary instead of writing JSON
  --stdout                Output JSON to terminal
  --no-faces              Skip face detection (faster)
  --gpu BACKEND           Face detection backend: auto (default), cuda, coreml, cpu
  --no-transcript         Skip transcript extraction (motion/faces only)
  --hooks PATH            Custom hook patterns JSON file
  --compact               Minified JSON output
  -q, --quiet             Suppress progress output
  --verbose               Show detailed progress even when piped
  --debug                 Show debug information
  --help                  Show this help
"""
      quit(0)
    of "--debug":
      isDebug = true
    of "-q", "--quiet":
      quietMode = true
      quiet = true  # Set global quiet flag for log.nim
    of "--verbose":
      verboseMode = true
    of "--summary":
      showSummary = true
    of "--stdout":
      useStdout = true
    of "--compact":
      compact = true
    of "--gpu":
      expecting = "gpu"
    of "--no-faces":
      noFaces = true
    of "--no-transcript":
      noTranscript = true
    of "-o", "--output":
      expecting = "output"
    of "--hooks":
      expecting = "hooks"
    else:
      if key.startsWith("--"):
        error &"Unknown option: {key}"

      case expecting:
      of "":
        if inputPath == "":
          inputPath = key
        elif model == "":
          model = key
      of "output":
        outputPath = key
      of "gpu":
        try:
          gpu = parseGpuChoice(key)
        except ValueError as e:
          error e.msg
      of "hooks":
        hooksPath = key
      expecting = ""

  # Validate arguments
  if inputPath == "":
    error "A video file is required. Usage: honeyclip engage file [model] [options]"

  if not noTranscript and model == "":
    model = findWhisperModel()
    if model == "":
      error "No whisper model found. Download one to ~/.cache/whisper/ or specify path (or use --no-transcript).\nFind models at: https://huggingface.co/ggerganov/whisper.cpp"
    else:
      echo &"Using whisper model: {extractFilename(model)}"

  if not fileExists(inputPath):
    error &"Input file not found: {inputPath}"

  if not noTranscript and model != "" and not fileExists(model):
    error &"Model not found: {model}\nDownload from: https://huggingface.co/ggerganov/whisper.cpp"

  # Note: We don't check if hooksPath exists here - loadAllHooks handles it
  # (generates template if explicit path doesn't exist)

  # Determine output path
  if outputPath == "" and not showSummary and not useStdout:
    outputPath = (if outputDir != "": outputDir / extractFilename(engageJsonPath(inputPath))
                  else: engageJsonPath(inputPath))

  # Load hooks (built-in + custom if provided)
  var patterns: seq[HookPattern]
  var hooksLoadedPath: string
  try:
    let videoDir = parentDir(inputPath)
    (patterns, hooksLoadedPath) = loadAllHooks(hooksPath, videoDir, isDebug)
  except ValueError as e:
    error e.msg
  except IOError as e:
    error e.msg

  # If template was generated (hooksPath specified but file didn't exist), exit early
  if hooksPath != "" and hooksLoadedPath == "" and fileExists(hooksPath):
    # Template was just generated
    quit(0)

  if isDebug and hooksLoadedPath != "":
    debug &"Using custom hooks from: {hooksLoadedPath}"

  # Determine effective verbosity
  let isTTY = stdin.isatty()
  let showProgress = (isTTY or verboseMode) and not quietMode

  var bar = initBar(if showProgress: BarType.modern else: BarType.none)
  defer: bar.destroy()

  # Step 1: Extract transcript with progress (unless --no-transcript)
  var transcript: Transcript
  var transcriptTime: float = 0.0
  if not noTranscript:
    let transcriptStart = epochTime()
    if showProgress:
      bar.start(100.0, "Extracting transcript")
    try:
      transcript = extractTranscript(inputPath, model, "", "")
    except IOError as e:
      error &"Failed to extract transcript: {e.msg}"
    if showProgress:
      bar.`end`()
    transcriptTime = epochTime() - transcriptStart

    if transcript.words.len == 0:
      warning "No transcript content extracted - scoring will use motion/faces only"

  # Step 2: Open container for analysis
  var container: InputContainer
  try:
    container = av.open(inputPath)
  except IOError as e:
    error &"Failed to open media file: {e.msg}"
  defer: container.close()

  if container.video.len == 0 and container.audio.len == 0:
    error "No video or audio stream found"
  let tb = container.analysisRate()  # a frame rate, not the stream time_base

  # Step 3: Analyze engagement (uses internal per-step progress)
  let analyzeStart = epochTime()
  var timeline: EngagementTimeline
  try:
    let params = defaultEngagementParams()
    timeline = analyzeEngagement(bar, container, inputPath, transcript, tb,
                                  params, patterns, not noFaces, gpu = gpu)
  except Exception as e:
    error &"Failed to analyze engagement: {e.msg}"
  if not noFaces and gpu != gcCpu and lastBackendDecision().recovered:
    # Direct stderr write: log.warning/info are hidden by -q, which batch
    # always passes (D-06). Only a real in-process recovery (CUDA/CoreML was
    # tried and failed) is marked; a machine where CUDA was never usable is
    # not (WR-01).
    try:
      stderr.writeLine GpuFallbackMarker & " face detection fell back to CPU: " &
        lastBackendDecision().reason
    except IOError: discard
  let analyzeTime = epochTime() - analyzeStart

  # Print timing summary if not quiet and not outputting to stdout/summary
  if showProgress and not showSummary and not useStdout:
    echo ""
    echo "Analysis complete"
    if not noTranscript:
      echo &"  Transcript: {transcriptTime:.1f}s ({transcript.words.len} words)"
    else:
      echo "  Transcript: skipped (--no-transcript)"
    echo &"  Analysis: {analyzeTime:.1f}s ({timeline.segments.len} segments)"
    if timeline.hookCount > 0:
      echo &"  Hooks detected: {timeline.hookCount}"

  # Step 3: Output results
  if showSummary:
    printSummary(timeline)
  elif useStdout:
    echo timelineToJson(timeline, compact, analysisOptionsJson(noFaces, noTranscript))
  else:
    # Write to file
    let jsonStr = timelineToJson(timeline, compact, analysisOptionsJson(noFaces, noTranscript))
    try:
      writeFile(outputPath, jsonStr)
      if showProgress:
        conwrite("")
        echo &"Created: {outputPath}"
    except IOError as e:
      error &"Failed to write output file: {e.msg}"
