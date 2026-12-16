## Reframe command - Auto-reframe video to center active speaker
##
## This command ties together face detection, tracking, and compositor to
## produce speaker-centered vertical videos suitable for mobile/social platforms.

import std/[strformat, strutils, os, osproc, tempfiles, sha1, times]
import ../log
import ../ml/backend
import ../ml/detector
import ../ml/modelcache
import ../util/fun
import ../util/bar
import ../util/exe
import ../av
import ../ffmpeg
import ../analyze/faces
import ../tracking/tracker
import ../tracking/types as trackingTypes
import ../tracking/embeddings
import ../reframe/compositor
import ../reframe/crop
import ../reframe/easing
import ../reframe/follow
import ../transcript/[types, extract]

proc parseAspectRatio(val: string): AspectRatio =
  ## Parse aspect ratio string to enum
  case val
  of "9:16", "9/16":
    return Portrait
  of "16:9", "16/9":
    return Landscape
  of "1:1":
    return Square
  else:
    error &"Unknown aspect ratio: {val}. Use 9:16, 16:9, or 1:1"

proc parseEasingPreset(val: string): EasingPreset =
  ## Parse transition speed string to enum
  case val
  of "slow":
    return Slow
  of "medium":
    return Medium
  of "fast":
    return Fast
  else:
    error &"Unknown speed preset: {val}. Use slow, medium, or fast"

proc main*(cArgs: seq[string]) =
  var inputPath: string = ""
  var outputPath: string = ""
  var aspectRatio: AspectRatio = Portrait
  var speedPreset: EasingPreset = Slow
  var strategy: string = "active-speaker"
  var fallbackMode: string = "center"
  var modelPath: string = ""
  var arcfacePath: string = ""
  var debugSpeakers: bool = false
  var noFaces: bool = false

  # Parse arguments
  var expecting: string = ""
  var gpu = gcAuto
  for rawKey in cArgs:
    let key = handleKey(rawKey)
    case key:
    of "--help", "-h":
      echo """usage: honeyclip reframe file [options]

Auto-reframe video to center active speaker

Arguments:
  file                    Input video file

Options:
  -o, --output PATH       Output file (default: input_reframed.mp4)
  --aspect RATIO          Output aspect: 9:16, 16:9, 1:1 (default: 9:16)
  --speed PRESET          Transition speed: slow, medium, fast (default: slow)
  --strategy MODE         Speaker selection: active-speaker, largest-face (default: active-speaker)
  --fallback MODE         Fallback: center, motion (default: center)
  --model NAME            Whisper model for transcript (needed for active-speaker)
  --arcface auto|PATH     Keep each speaker on the same track across cuts with ArcFace
                          re-identification. auto downloads the pinned model once (about
                          261 MB, opt-in); PATH uses a local file. With --arcface the crop
                          follows one speaker by track id whatever --strategy says. If the
                          model is unavailable, tracking uses IoU only.
  --debug-speakers        Show colored boxes around tracked faces
  --no-faces              Skip face tracking, center crop only
  --gpu BACKEND           Face detection backend: auto (default), cuda, coreml, cpu
  --help                  Show this help

Examples:
  honeyclip reframe podcast.mp4                    # Default 9:16 slow
  honeyclip reframe video.mp4 --aspect 1:1         # Square for Instagram
  honeyclip reframe video.mp4 --speed fast         # Quick TikTok-style transitions
"""
      quit(0)
    of "-o", "--output":
      expecting = "output"
    of "--aspect":
      expecting = "aspect"
    of "--speed":
      expecting = "speed"
    of "--strategy":
      expecting = "strategy"
    of "--fallback":
      expecting = "fallback"
    of "--model":
      expecting = "model"
    of "--arcface":
      expecting = "arcface"
    of "--debug-speakers":
      debugSpeakers = true
    of "--gpu":
      expecting = "gpu"
    of "--no-faces":
      noFaces = true
    else:
      if key.startsWith("--"):
        error &"Unknown option: {key}"

      case expecting:
      of "":
        # Positional argument: input file
        if inputPath == "":
          inputPath = key
        else:
          error &"Unexpected positional argument: {key}"
      of "output":
        outputPath = key
        expecting = ""
      of "aspect":
        aspectRatio = parseAspectRatio(key)
        expecting = ""
      of "speed":
        speedPreset = parseEasingPreset(key)
        expecting = ""
      of "strategy":
        if key notin ["active-speaker", "largest-face"]:
          error &"Unknown strategy: {key}. Use active-speaker or largest-face"
        strategy = key
        expecting = ""
      of "fallback":
        if key notin ["center", "motion"]:
          error &"Unknown fallback: {key}. Use center or motion"
        fallbackMode = key
        expecting = ""
      of "model":
        modelPath = key
        expecting = ""
      of "gpu":
        try:
          gpu = parseGpuChoice(key)
        except ValueError as e:
          error e.msg
        expecting = ""
      of "arcface":
        arcfacePath = key
        expecting = ""

  # Check for incomplete argument
  if expecting != "":
    error &"Missing value for {expecting}"

  # Validate arguments
  if inputPath == "":
    error "A video file is required. Usage: honeyclip reframe file [options]"

  if not fileExists(inputPath):
    error &"Input file not found: {inputPath}"

  # Generate default output path if not specified
  if outputPath == "":
    let (dir, name, _) = splitFile(inputPath)
    outputPath = dir / name & "_reframed.mp4"

  # Validate strategy requirements
  if strategy == "active-speaker" and modelPath == "" and not noFaces:
    echo "Warning: active-speaker strategy requires --model. Falling back to largest-face strategy."
    strategy = "largest-face"

  # Step 1: Open video and get dimensions
  conwrite(&"Opening {inputPath}...")
  var container = av.open(inputPath)
  defer: container.close()

  if container.video.len == 0:
    error "No video stream found in input file"

  # faces() takes the analysis frame rate (as engage passes), not the stream time_base.
  let tb = container.analysisRate()

  let videoStream = container.video[0]
  let sourceWidth = videoStream.codecpar.width
  let sourceHeight = videoStream.codecpar.height
  let duration = container.duration

  conwrite(&"Video: {sourceWidth}x{sourceHeight}, duration: {duration:.1f}s")

  var tracker: FaceTracker
  var frameFaces: seq[FrameFaces]
  var track = tmOff
  var trackRep: TrackingReport

  if noFaces and arcfacePath != "":
    info "ArcFace: --arcface is ignored with --no-faces"

  if not noFaces:
    conwrite("Detecting faces...")

    # Run face detection
    var bar = initBar(BarType.modern)
    var faceParams = FaceAnalysisParams(
      stream: 0,
      targetHeight: DetectHeight.int32,
      minConfidence: 0.3,
      consensusWindow: 3,
      consensusThreshold: 0.6,
      minFaceRatio: 0.05,
      baseFps: 1.0,
      maxFps: 5.0,
      sceneThreshold: 0.4,
      maxQueueFrames: 30,
      gpu: gpu
    )
    # D-02/D-04: only an explicit --arcface turns tracking on; the model is
    # resolved here (the one place a 261 MB fetch can start, "auto" only).
    var arcfaceResolved = ""
    var arcfaceId = ""
    if arcfacePath != "":
      track = tmArcface
      var res: tuple[path: string, err: string, downloaded: bool]
      if arcfacePath == "auto" and getEnv(ArcFaceSpec.envOverride) == "":
        # The model cache's own verdict (size + SHA-256; a corrupt copy is
        # removed) decides whether a download is coming. This is the same
        # single hash every "auto" run already paid inside ensureModel, not an
        # extra one: a verified copy is used directly below.
        let cached = ensureModel(ArcFaceSpec, allowDownload = false)
        if cached.ok:
          res = (cached.path, "", false)
        else:
          # D-04: size notice before the download, straight to stderr so -q
          # cannot hide it.
          try:
            stderr.writeLine "ArcFace: downloading the pinned ArcFace model " &
              "(about 261 MB, one time) to " & (modelsDir() / ArcFaceSpec.name)
          except IOError: discard
          res = resolveArcfaceModel(arcfacePath)
      else:
        res = resolveArcfaceModel(arcfacePath)
      if res.err != "":
        warning "ArcFace: " & res.err & "; tracking with IoU only"
        track = tmIou
      else:
        arcfaceResolved = res.path
        let cachedCopy = absolutePath(modelsDir() / ArcFaceSpec.name)
        if getEnv(ArcFaceSpec.envOverride) == "" and
            absolutePath(res.path) == cachedCopy:
          arcfaceId = "sha:" & ArcFaceSpec.sha256[0 ..< 16]
        else:
          let fp = absolutePath(res.path) & ":" & $getFileSize(res.path) & ":" &
                   $getLastModificationTime(res.path).toUnix
          arcfaceId = "file:" & ($secureHash(fp)).toLowerAscii()[0 ..< 16]
    applyTracking(faceParams, track, arcfaceResolved, arcfaceId)
    frameFaces = faces(bar, container, inputPath, tb, faceParams)

    conwrite(&"Detected faces in {frameFaces.len} frames")

    if track != tmOff:
      trackRep = lastTrackingStats()
      # One line per fallback event (IN-05), all straight to stderr so -q
      # cannot hide them (D-03): the accelerator->CPU fallback is the single
      # [gpu-fallback] line carrying the embedder's own notice text; the CPU
      # failure ("continuing with IoU-only tracking") is its own line.
      var fallbackShown = false
      for n in trackRep.notices:
        if "continuing with IoU-only tracking" in n:
          try: stderr.writeLine n
          except IOError: discard
        elif trackRep.recovered and not fallbackShown and
            ("embedding on CPU" in n or "retrying on CPU" in n):
          fallbackShown = true
          try: stderr.writeLine GpuFallbackMarker & " " & n
          except IOError: discard
        else:
          warning n
      if trackRep.recovered and not fallbackShown:
        try:
          stderr.writeLine GpuFallbackMarker &
            " ArcFace embedding fell back to CPU: " & trackRep.reason
        except IOError: discard
      if trackRep.backend != "":
        info "ArcFace: model ready in " & &"{trackRep.modelOpenSeconds:.1f}" & "s"

    conwrite("Tracking speakers across frames...")
  else:
    conwrite("Skipping face tracking (--no-faces)")

  # Step 3: Extract transcript if needed for active-speaker strategy
  var transcript: Transcript
  if strategy == "active-speaker" and modelPath != "" and not noFaces:
    conwrite("Extracting transcript for speaker diarization...")
    try:
      transcript = extractTranscript(inputPath, modelPath, "", "")
      conwrite(&"Transcript extracted: {transcript.segments.len} segments")
    except IOError as e:
      echo &"Warning: Failed to extract transcript: {e.msg}"
      echo "Falling back to largest-face strategy"
      strategy = "largest-face"

  # Step 4: Build crop keyframes
  conwrite("Building crop keyframes...")

  # Calculate target dimensions based on aspect ratio
  # Round to even numbers for codec compatibility (libx264 requires this)
  proc roundEven(n: int): int = (n div 2) * 2

  var targetWidth, targetHeight: int
  case aspectRatio
  of Portrait:
    targetHeight = roundEven(sourceHeight)
    targetWidth = roundEven(int(targetHeight.float * 9.0 / 16.0))
  of Landscape:
    targetWidth = roundEven(sourceWidth)
    targetHeight = roundEven(int(targetWidth.float * 9.0 / 16.0))
  of Square:
    targetWidth = roundEven(min(sourceWidth, sourceHeight))
    targetHeight = targetWidth

  # Initialize compositor
  var comp = newCompositor(speedPreset, aspectRatio)
  comp.fallbackMode = fallbackMode

  if noFaces or frameFaces.len == 0:
    # No face tracking - use center crop for entire video
    conwrite("Using center crop (no face tracking)")
    let centerCrop = CropRegion(
      x: (sourceWidth - targetWidth) div 2,
      y: (sourceHeight - targetHeight) div 2,
      width: targetWidth,
      height: targetHeight,
      timestamp: 0.0
    )
    comp.addKeyframe(0.0, centerCrop, -1)
    comp.addKeyframe(duration, centerCrop, -1)
  else:
    # Track faces and build crop keyframes
    var lastCrop: CropRegion
    var lastTrackId = -1
    var lastTimestamp = -1.0  # Start negative so first keyframe always added
    var isFirstKeyframe = true
    const debounceThreshold = 0.5  # 0.5 second minimum hold per CONTEXT
    # With --arcface (track != tmOff) the crop follows one speaker by track id
    # whatever --strategy says: the starting target is the largest face and is
    # then followed by identity, with a 0.5 s hold before switching (D-02).
    var follow = initFollowState()

    for frameData in frameFaces:
      if frameData.faces.len == 0:
        # No faces - use fallback
        let fallbackCrop = if fallbackMode == "center":
          CropRegion(
            x: (sourceWidth - targetWidth) div 2,
            y: (sourceHeight - targetHeight) div 2,
            width: targetWidth,
            height: targetHeight,
            timestamp: frameData.timestamp
          )
        else:
          # Motion fallback would analyze motion here
          # For now, default to center
          CropRegion(
            x: (sourceWidth - targetWidth) div 2,
            y: (sourceHeight - targetHeight) div 2,
            width: targetWidth,
            height: targetHeight,
            timestamp: frameData.timestamp
          )

        # Always add first keyframe, then apply debounce
        if isFirstKeyframe or frameData.timestamp - lastTimestamp >= debounceThreshold:
          comp.addKeyframe(frameData.timestamp, fallbackCrop, -1)
          lastCrop = fallbackCrop
          lastTrackId = -1
          lastTimestamp = frameData.timestamp
          isFirstKeyframe = false
      else:
        # Select face to follow based on strategy
        var selectedFace = frameData.faces[0]

        if track != tmOff:
          let idx = chooseFace(follow, frameData.faces, frameData.timestamp)
          if idx < 0:
            continue  # target briefly missing: keep the previous crop
          selectedFace = frameData.faces[idx]
        elif strategy == "largest-face":
          # Simple: pick largest face
          var maxArea = 0
          for face in frameData.faces:
            let area = face.width * face.height
            if area > maxArea:
              maxArea = area
              selectedFace = face
        # active-speaker strategy would use transcript correlation here

        # Calculate crop to center selected face
        # faces() boxes are in the DetectHeight-high detection frame; convert to
        # source pixels before the crop math (TRACK-05).
        let src = detectionToSource(selectedFace.x, selectedFace.y,
                                    selectedFace.width, selectedFace.height,
                                    sourceWidth, sourceHeight)
        let (cropX, cropY) = cropOriginFor(src.cx, src.cy, targetWidth,
                                           targetHeight, sourceWidth, sourceHeight)

        let crop = CropRegion(
          x: cropX,
          y: cropY,
          width: targetWidth,
          height: targetHeight,
          timestamp: frameData.timestamp
        )

        # Always add first keyframe, then apply debounce
        if isFirstKeyframe or frameData.timestamp - lastTimestamp >= debounceThreshold:
          let kfId = if track != tmOff and selectedFace.trackId >= 0:
                       selectedFace.trackId else: 0
          comp.addKeyframe(frameData.timestamp, crop, kfId)
          lastCrop = crop
          lastTrackId = kfId
          lastTimestamp = frameData.timestamp
          isFirstKeyframe = false

    # Add final keyframe at video end if we have any keyframes
    if comp.keyframes.len > 0 and lastTimestamp < duration:
      comp.addKeyframe(duration, lastCrop, lastTrackId)

  # Step 5: Generate filter and render
  conwrite("Rendering reframed video...")

  let fallbackPct = comp.getFallbackPercentage()
  if fallbackPct > 50.0:
    echo ""
    echo &"Warning: {fallbackPct:.1f}% of frames used fallback crop (no face detected)"
    echo "Video may not be suitable for speaker tracking reframing"
    echo ""

  # Generate FFmpeg crop: static geometry plus sendcmd x/y updates for motion
  # (crop has no timeline/enable support, and a per-step filter chain would
  # exceed the Windows command-line limit).
  let cropCmds = comp.generateCropCommands()
  if cropCmds.width <= 0 or cropCmds.height <= 0:
    error "Failed to generate crop filter"

  # The commands file lives in a fresh temp dir that becomes ffmpeg's working
  # directory, so the filter refers to it by bare name (no drive-letter colon
  # escaping in the filter graph). createTempDir picks a random name and
  # creates it exclusively, so a pre-created directory or a planted crop.cmd
  # symlink on a shared temp dir is never used.
  let cmdFileName = "crop.cmd"
  var cropExpr = &"crop=w={cropCmds.width}:h={cropCmds.height}:x={cropCmds.x}:y={cropCmds.y}"

  # Find ffmpeg: honeyclip's own build first, then PATH (never the CWD)
  let ffmpegPath = ffmpegBin()
  if ffmpegPath == "":
    error "Could not find ffmpeg executable (set HONEYCLIP_FFMPEG or add ffmpeg to PATH)"

  var workDir = ""
  var exitCode = -1
  try:
    if cropCmds.commands.len > 0:
      workDir = createTempDir("honeyclip_reframe_", "")
      writeFile(workDir / cmdFileName, cropCmds.commands)
      cropExpr = &"sendcmd=f={cmdFileName},{cropExpr}"

    # Build complete filter chain
    let filterChain = &"{cropExpr},scale={targetWidth}:{targetHeight}"

    # Execute FFmpeg command
    let args = @[
      "-y",
      "-i", absolutePath(inputPath),
      "-vf", filterChain,
      "-c:v", "libx264",
      "-preset", "fast",
      "-crf", "23",
      "-c:a", "copy",
      absolutePath(outputPath)
    ]

    echo "Running FFmpeg..."
    echo &"  Filter: {filterChain}"
    let process = startProcess(ffmpegPath, workingDir = workDir, args = args,
                               options = {poUsePath, poParentStreams})
    defer: process.close()
    exitCode = process.waitForExit()
  finally:
    if workDir != "":
      try: removeDir(workDir)
      except OSError: discard
  if exitCode != 0:
    error &"FFmpeg failed with exit code {exitCode}"

  conwrite("")
  echo ""
  echo &"Reframed video saved to: {outputPath}"
  echo &"  Aspect ratio: {aspectRatio}"
  echo &"  Transition speed: {speedPreset}"
  if not noFaces:
    echo &"  Fallback usage: {fallbackPct:.1f}%"
  if track != tmOff:
    let label =
      if trackRep.fromCache:
        (if track == tmArcface: "ArcFace, from cache" else: "IoU only, from cache")
      elif track == tmArcface and trackRep.backend != "" and not trackRep.disabled:
        "ArcFace on " & trackRep.backend
      else: "IoU only"
    echo &"  Tracks: {trackRep.found} found, {trackRep.reids} re-identifications ({label})"
    if not trackRep.fromCache:
      info &"Tracks: {trackRep.stats.tracksCreated} created (including unconfirmed)"
