import std/[strformat, strutils, os, json, terminal, tables]
import ../log
import ../ml/backend
import ../util/fun
import ../util/bar
import ../util/engagepath
import ../av
import ../ffmpeg
import ../analyze/[engagement, engagement_types, hooks, clips, presets]
import ../exports/[edl, project]
import ../transcript/[types, extract]
import ../cmds/engagement as engagementModule

from ../log import BarType

proc generateOutputPath(inputPath: string, suffix: string, ext: string): string =
  let (dir, name, _) = splitFile(inputPath)
  result = dir / name & suffix & ext

proc printTopClips(clips: seq[Clip], limit: int = 5) =
  echo ""
  echo &"Top {min(limit, clips.len)} Clips"
  echo "================="
  for i in 0 ..< min(limit, clips.len):
    let clip = clips[i]
    let startSec = clip.startMs div 1000
    let endSec = clip.endMs div 1000
    let hookStr = if clip.hasHook: " [HOOK]" else: ""
    echo &"  #{clip.rank}: [{startSec div 60}:{startSec mod 60:02}]-[{endSec div 60}:{endSec mod 60:02}] Virality: {clip.viralityScore:.0f} (Engagement: {clip.engagementScore:.0f}){hookStr}"
  echo ""

proc promptNextAction(): string =
  ## TTY-aware prompt for next action
  if not stdin.isatty():
    return "done"  # Non-interactive mode

  echo "What would you like to do next?"
  echo "  [e] Export clips as video files"
  echo "  [n] Export to NLE (Premiere/Resolve/FCP)"
  echo "  [d] Done (exit)"
  echo ""
  stdout.write("Choice [e/n/d]: ")
  stdout.flushFile()

  let response = stdin.readLine().strip().toLowerAscii()
  case response:
  of "e", "export": return "export"
  of "n", "nle": return "nle"
  else: return "done"

proc main*(cArgs: seq[string]) =
  var inputPath: string = ""
  var model: string = ""
  var outputDir: string = ""
  var hooksPath: string = ""
  var topN: int = 5
  var noFaces: bool = false
  var noTranscript: bool = false
  var fresh: bool = false
  var dryRun: bool = false
  var presetName: string = ""
  var isDebug: bool = false
  var quietMode: bool = false
  var verboseMode: bool = false

  var expecting: string = ""
  var gpu = gcAuto
  for rawKey in cArgs:
    let key = handleKey(rawKey)
    case key:
    of "--help", "-h":
      echo """usage: honeyclip analyze file model [options]

Analyze video engagement and detect clips (convenience workflow)

Arguments:
  file                    Input video file
  model                   Whisper model for transcript extraction

Options:
  -n, --top N             Number of top clips to show (default: 5)
  -o, --output DIR        Output directory for files
  --preset NAME           Use named preset (viral, podcast, tutorial, interview,
                          tiktok, youtube, instagram)
  --hooks PATH            Custom hook patterns JSON file
  --no-faces              Skip face detection (faster)
  --gpu BACKEND           Face detection backend: auto (default), cuda, coreml, cpu
  --no-transcript         Skip transcript extraction (audio/motion only)
  --fresh                 Ignore cache, re-run analysis
  --dry-run               Show what would be analyzed without running
  -q, --quiet             Suppress progress output
  --verbose               Show detailed progress even when piped
  --debug                 Show debug information
  --help                  Show this help

Workflow:
  1. Extracts transcript (unless --no-transcript)
  2. Analyzes engagement (audio, motion, speech, faces)
  3. Detects optimal clip boundaries
  4. Saves engagement.json and project file
  5. Prompts for export action (TTY only)
"""
      quit(0)
    of "--debug":
      isDebug = true
    of "-q", "--quiet":
      quietMode = true
      quiet = true  # Set global quiet flag for log.nim
    of "--verbose":
      verboseMode = true
    of "--gpu":
      expecting = "gpu"
    of "--no-faces":
      noFaces = true
    of "--no-transcript":
      noTranscript = true
    of "--fresh":
      fresh = true
    of "--dry-run":
      dryRun = true
    of "-n", "--top":
      expecting = "top"
    of "-o", "--output":
      expecting = "output"
    of "--preset":
      expecting = "preset"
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
        else:
          error &"Unexpected argument: {key}"
      of "top":
        topN = parseInt(key)
      of "output":
        outputDir = key
      of "preset":
        if not Presets.hasKey(key):
          error &"Unknown preset: {key}. Available: viral, podcast, tutorial, interview, tiktok, youtube, instagram"
        presetName = key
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
    error "A video file is required. Usage: honeyclip analyze file model [options]"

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

  # Determine output paths
  let effectiveOutputDir = if outputDir != "": outputDir else: splitFile(inputPath).dir
  let engagePath = engageJsonPath(inputPath)
  let cachedEngagePath = resolveEngageJson(inputPath)
  let projectPath = generateOutputPath(inputPath, "", ".honeyclip")

  if dryRun:
    echo "Dry run - would perform these steps:"
    if not noTranscript:
      echo &"  1. Extract transcript from {inputPath}"
    else:
      echo "  1. Skip transcript (--no-transcript)"
    if not noFaces:
      echo "  2. Detect faces"
    else:
      echo "  2. Skip face detection (--no-faces)"
    echo "  3. Analyze engagement (audio, motion" & (if not noTranscript: ", speech" else: "") & ")"
    echo "  4. Detect clip boundaries"
    echo &"  5. Save: {engagePath}"
    echo &"  6. Save: {projectPath}"
    quit(0)

  # Determine effective verbosity
  let isTTY = stdin.isatty()
  let showProgress = (isTTY or verboseMode) and not quietMode
  let showPrompts = isTTY and not quietMode

  var bar = initBar(if showProgress: BarType.modern else: BarType.none)
  defer: bar.destroy()

  # Check cache
  var timeline: EngagementTimeline
  if not fresh and fileExists(cachedEngagePath):
    if showProgress:
      echo &"Using cached engagement data: {cachedEngagePath}"
      echo "(Use --fresh to re-analyze)"
    # Load cached engagement data
    let engageData = parseFile(cachedEngagePath)
    timeline.duration = engageData["duration_ms"].getBiggestInt()
    timeline.avgScore = engageData["avg_score"].getFloat().float32
    timeline.hookCount = engageData["hook_count"].getInt(0)

    for seg in engageData["segments"]:
      var hookMatches: seq[string] = @[]
      if seg.hasKey("hooks"):
        for hook in seg["hooks"]:
          hookMatches.add(hook.getStr())
      timeline.segments.add(EngagementSegment(
        startMs: seg["start_ms"].getBiggestInt(),
        endMs: seg["end_ms"].getBiggestInt(),
        score: seg["score"].getFloat().float32,
        scoreRelative: seg["score_relative"].getFloat().float32,
        scoreAbsolute: seg["score_absolute"].getFloat().float32,
        audioScore: seg["audio_score"].getFloat().float32,
        motionScore: seg["motion_score"].getFloat().float32,
        speechScore: seg["speech_score"].getFloat().float32,
        text: seg["text"].getStr(""),
        hasHook: seg["has_hook"].getBool(false),
        hookMatches: hookMatches,
        faceCount: seg["face_count"].getInt(0),
        speaker: seg["speaker"].getInt(-1)
      ))
  else:
    # Full analysis pipeline
    # Step 1: Extract transcript
    var transcript: Transcript
    if not noTranscript:
      if showProgress:
        bar.start(100.0, "Extracting transcript")
      try:
        transcript = extractTranscript(inputPath, model, "", "")
      except IOError as e:
        error &"""Failed to extract transcript: {e.msg}

Try:
  - Check that the video has an audio track
  - Use --no-transcript to skip transcript (audio/motion only)
  - Run whisper directly: honeyclip whisper "{inputPath}" model"""
      if showProgress:
        bar.`end`()

    # Step 2: Open container
    var container: InputContainer
    try:
      container = av.open(inputPath)
    except IOError as e:
      error &"Failed to open media file: {e.msg}"
    defer: container.close()

    if container.video.len == 0 and container.audio.len == 0:
      error "No video or audio stream found"
    let tb = container.analysisRate()

    # Load hooks (built-in + custom if provided)
    var patterns: seq[HookPattern]
    var hooksLoadedPath: string
    try:
      let videoDir = parentDir(inputPath)
      (patterns, hooksLoadedPath) = loadAllHooks(hooksPath, videoDir, verboseMode)
    except ValueError as e:
      error e.msg
    except IOError as e:
      error e.msg

    # If template was generated (hooksPath specified but file didn't exist), exit early
    if hooksPath != "" and hooksLoadedPath == "" and fileExists(hooksPath):
      quit(0)

    # Step 3: Analyze engagement
    try:
      var params = defaultEngagementParams()
      if presetName != "":
        let preset = Presets[presetName]
        params.audioWeight = preset.audioWeight
        params.motionWeight = preset.motionWeight
        params.speechWeight = preset.speechWeight
      timeline = analyzeEngagement(bar, container, inputPath, transcript, tb,
                                    params, patterns, not noFaces, gpu = gpu)
    except Exception as e:
      error &"Failed to analyze engagement: {e.msg}"

    # Save engagement JSON
    let jsonStr = engagementModule.timelineToJson(timeline,
      analysis = engagementModule.analysisOptionsJson(noFaces, noTranscript))
    writeFile(engagePath, jsonStr)
    if showProgress:
      echo &"Created: {engagePath}"

  # Step 4: Detect scene changes
  if showProgress:
    bar.start(100.0, "Detecting scene changes")
  let sceneChanges = extractSceneChanges(inputPath)
  if showProgress:
    bar.`end`()

  # Step 5: Detect clip boundaries
  if showProgress:
    bar.start(100.0, "Detecting clip boundaries")
  var detectionParams = defaultClipDetectionParams()
  let boundaries = detectBoundaries(timeline, sceneChanges, detectionParams)
  var detectedClips = detectClips(timeline, boundaries, detectionParams)
  if showProgress:
    bar.`end`()

  # Step 6: Rank clips
  if showProgress:
    bar.start(float(detectedClips.len), "Ranking clips")
  var rankingParams = defaultClipRankingParams()
  rankingParams.topN = topN
  let rankedClips = rankClips(detectedClips, rankingParams)
  if showProgress:
    bar.`end`()

  # Step 7: Create/update project file
  var project = newProject(inputPath)
  for clip in rankedClips:
    project.clips.add(ProjectClip(
      startMs: clip.startMs,
      endMs: clip.endMs,
      engagementScore: clip.engagementScore,
      adjustedScore: clip.adjustedScore,
      text: clip.text,
      rank: clip.rank,
      viralityScore: clip.viralityScore
    ))
  saveProject(project, projectPath)
  if showProgress:
    echo &"Created: {projectPath}"

  # Step 8: Print results and prompt
  if not quietMode:
    printTopClips(rankedClips, topN)

  if showPrompts:
    let action = promptNextAction()
    case action:
    of "export":
      echo "Run: honeyclip export --project \"" & projectPath & "\" --render"
    of "nle":
      echo "Run: honeyclip export --project \"" & projectPath & "\" --nle premiere"
    else:
      echo "Analysis complete."
  elif not quietMode:
    echo "Analysis complete."
