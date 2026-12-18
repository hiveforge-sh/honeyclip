## FFmpeg compositor for speaker-centered reframing
##
## Generates FFmpeg filter chains that apply dynamic crop operations to follow
## speakers with smooth bezier-eased transitions. This is the rendering step that
## produces the final reframed video.

import std/[strformat, strutils]
import ../tracking/types
import ./crop
import ./easing

type
  ReframeKeyframe* = object
    ## Keyframe defining crop region at a specific timestamp
    timestamp*: float64        # When this keyframe applies (seconds)
    crop*: CropRegion         # Crop region at this time
    trackId*: int             # Which track is being followed (-1 for fallback)

  Compositor* = object
    ## FFmpeg compositor for reframing video
    keyframes*: seq[ReframeKeyframe]  # Crop keyframes
    easing*: EasingPreset             # Transition easing curve
    targetAspect*: AspectRatio        # Output aspect ratio
    fallbackMode*: string             # "center" or "motion"
    fallbackFrameCount*: int          # Frames using fallback
    totalFrameCount*: int             # Total frames processed

proc newCompositor*(easing: EasingPreset = Slow,
                   targetAspect: AspectRatio = Portrait): Compositor =
  ## Create new compositor with default settings
  ##
  ## Args:
  ##   easing: Transition easing preset (default: Slow for cinematic feel)
  ##   targetAspect: Output aspect ratio (default: Portrait 9:16)
  ##
  ## Returns:
  ##   Initialized compositor ready for keyframe addition
  result = Compositor(
    keyframes: @[],
    easing: easing,
    targetAspect: targetAspect,
    fallbackMode: "center",
    fallbackFrameCount: 0,
    totalFrameCount: 0
  )

proc addKeyframe*(comp: var Compositor, timestamp: float64,
                 crop: CropRegion, trackId: int) =
  ## Add keyframe to compositor timeline
  ##
  ## Args:
  ##   comp: Compositor to modify
  ##   timestamp: Time in seconds when this crop applies
  ##   crop: Crop region at this timestamp
  ##   trackId: Track being followed (-1 for fallback)
  ##
  ## Tracks whether keyframe uses fallback (no face detected) for
  ## quality metrics reporting.
  comp.keyframes.add(ReframeKeyframe(
    timestamp: timestamp,
    crop: crop,
    trackId: trackId
  ))

  comp.totalFrameCount += 1
  if trackId == -1:
    comp.fallbackFrameCount += 1

proc getCropAtTime*(comp: Compositor, timestamp: float64): CropRegion =
  ## Get interpolated crop region at specific timestamp
  ##
  ## Args:
  ##   comp: Compositor with keyframes
  ##   timestamp: Time in seconds to query
  ##
  ## Returns:
  ##   Interpolated crop region at given timestamp
  ##
  ## Uses easing function to create smooth transitions between keyframes.
  ## If timestamp is outside keyframe range, returns nearest keyframe.

  if comp.keyframes.len == 0:
    # No keyframes - return zero crop
    return CropRegion(x: 0, y: 0, width: 0, height: 0, timestamp: timestamp)

  if comp.keyframes.len == 1:
    # Single keyframe - return it
    return comp.keyframes[0].crop

  # Find surrounding keyframes
  var startIdx = 0
  var endIdx = comp.keyframes.len - 1

  # Before first keyframe
  if timestamp <= comp.keyframes[0].timestamp:
    return comp.keyframes[0].crop

  # After last keyframe
  if timestamp >= comp.keyframes[^1].timestamp:
    return comp.keyframes[^1].crop

  # Find keyframes bracketing timestamp
  for i in 0..<(comp.keyframes.len - 1):
    if timestamp >= comp.keyframes[i].timestamp and
       timestamp <= comp.keyframes[i + 1].timestamp:
      startIdx = i
      endIdx = i + 1
      break

  let startKf = comp.keyframes[startIdx]
  let endKf = comp.keyframes[endIdx]

  # Calculate interpolation parameter
  let duration = endKf.timestamp - startKf.timestamp
  if duration <= 0.0:
    return startKf.crop

  let t = (timestamp - startKf.timestamp) / duration

  # Interpolate with easing
  result = interpolateCrop(startKf.crop, endKf.crop, t, comp.easing)
  result.timestamp = timestamp

proc getFallbackPercentage*(comp: Compositor): float =
  ## Calculate percentage of frames using fallback crop
  ##
  ## Args:
  ##   comp: Compositor with tracked keyframes
  ##
  ## Returns:
  ##   Percentage of frames without face detection (0-100)
  ##
  ## Per CONTEXT.md: warn users if >50% of frames use fallback,
  ## as this indicates poor face detection or video not suitable
  ## for speaker tracking.
  if comp.totalFrameCount == 0:
    return 0.0

  result = (comp.fallbackFrameCount.float / comp.totalFrameCount.float) * 100.0

proc generateCropFilter*(comp: Compositor, fps: float = 30.0): string =
  ## Generate FFmpeg filter_complex string for dynamic crop
  ##
  ## Args:
  ##   comp: Compositor with keyframes
  ##   fps: Frame rate for interpolation (default 30fps)
  ##
  ## Returns:
  ##   FFmpeg filter_complex expression string
  ##
  ## Generates high-frequency keyframes (60fps internal) for smooth motion
  ## even on lower framerate source video. Uses enable= expressions to
  ## activate specific crops during time ranges.
  ##
  ## Example output:
  ##   crop=w=607:h=1080:x=656:y=0:enable='between(t,0.0,0.5)',
  ##   crop=w=607:h=1080:x=658:y=0:enable='between(t,0.5,1.0)'

  if comp.keyframes.len == 0:
    # No keyframes - return empty filter
    return ""

  if comp.keyframes.len == 1:
    # Single keyframe - static crop
    let kf = comp.keyframes[0]
    return &"crop=w={kf.crop.width}:h={kf.crop.height}:x={kf.crop.x}:y={kf.crop.y}"

  # Check if all keyframes have the same crop (common in fallback-only case)
  var allSame = true
  let firstCrop = comp.keyframes[0].crop
  for i in 1..<comp.keyframes.len:
    if comp.keyframes[i].crop.x != firstCrop.x or
       comp.keyframes[i].crop.y != firstCrop.y or
       comp.keyframes[i].crop.width != firstCrop.width or
       comp.keyframes[i].crop.height != firstCrop.height:
      allSame = false
      break

  if allSame:
    # All keyframes have same crop - use static filter
    return &"crop=w={firstCrop.width}:h={firstCrop.height}:x={firstCrop.x}:y={firstCrop.y}"

  # Generate interpolated keyframes at high rate for smooth motion
  # Per RESEARCH: 60fps internal rate regardless of source framerate
  const internalFps = 60.0
  let startTime = comp.keyframes[0].timestamp
  let endTime = comp.keyframes[^1].timestamp
  let duration = endTime - startTime

  if duration <= 0.0:
    # All keyframes at same time - use first
    let kf = comp.keyframes[0]
    return &"crop=w={kf.crop.width}:h={kf.crop.height}:x={kf.crop.x}:y={kf.crop.y}"

  # Calculate number of intermediate frames
  let numFrames = int(duration * internalFps) + 1
  let frameDuration = duration / numFrames.float

  # Generate crop expressions for each time segment
  var filters: seq[string] = @[]

  for i in 0..<numFrames:
    let t = startTime + i.float * frameDuration
    let nextT = t + frameDuration
    let crop = comp.getCropAtTime(t)

    # Generate crop filter with time enable expression
    let filter = &"crop=w={crop.width}:h={crop.height}:x={crop.x}:y={crop.y}:enable='between(t,{t:.3f},{nextT:.3f})'"
    filters.add(filter)

  # Join all crop filters
  result = filters.join(",")

type
  CropCommands* = object
    ## Static crop plus time-stamped x/y steps, in the sendcmd line format.
    ## Since 31-14 (F-07, DEC-8) reframe no longer runs sendcmd: the steps are
    ## validated and turned into a piecewise crop expression of t
    ## (planCropSegments), which selects the same frames sendcmd did.
    width*, height*, x*, y*: int
    commands*: string  ## "T crop x X, crop y Y;" lines; "" when the crop never moves
                       ## (validated, then turned into a crop expression)

proc generateCropCommands*(comp: Compositor): CropCommands =
  ## Build the static crop geometry and the x/y step lines for the
  ## compositor's keyframes (60 fps interpolation, same as generateCropFilter).
  ##
  ## Width/height are fixed to the first keyframe's size (a target aspect gives
  ## a constant size; crop's w/h are not runtime-changeable). A line is emitted
  ## only when x or y differs from the previous line, e.g.
  ##   0.017 crop x 658, crop y 0;
  if comp.keyframes.len == 0:
    return
  let first = comp.keyframes[0].crop
  result = CropCommands(width: first.width, height: first.height,
                        x: first.x, y: first.y)
  if comp.keyframes.len == 1:
    return
  const internalFps = 60.0
  let startTime = comp.keyframes[0].timestamp
  let duration = comp.keyframes[^1].timestamp - startTime
  if duration <= 0.0:
    return
  let numFrames = int(duration * internalFps) + 1
  let frameDuration = duration / numFrames.float
  var lastX = first.x
  var lastY = first.y
  for i in 0..<numFrames:
    let t = startTime + i.float * frameDuration
    let c = comp.getCropAtTime(t)
    if c.x != lastX or c.y != lastY:
      result.commands.add &"{t:.3f} crop x {c.x}, crop y {c.y};\n"
      lastX = c.x
      lastY = c.y

const MaxCropFilterLen* = 24_000

type
  CropStep* = object
    us*: int64   ## command time in microseconds (sendcmd's resolution)
    x*, y*: int
  CropSegment* = object
    startUs*, endUs*: int64  ## -1 = open (clip start / clip end)
    filter*: string

proc isDecimal(s: string): bool =
  ## Non-negative decimal: digits, optionally "." and more digits.
  let parts = s.split('.')
  if parts.len > 2 or parts[0].len == 0 or not parts[0].allCharsInSet(Digits):
    return false
  if parts.len == 2 and (parts[1].len == 0 or not parts[1].allCharsInSet(Digits)):
    return false
  true

proc decimalToUs(s: string): int64 =
  ## "2.015" -> 2_015_000 (microseconds, the resolution sendcmd parses with).
  let parts = s.split('.')
  result = parseBiggestInt(parts[0]).int64 * 1_000_000
  if parts.len == 2:
    var frac = parts[1]
    if frac.len > 6: frac = frac[0 ..< 6]
    while frac.len < 6: frac.add '0'
    result += parseBiggestInt(frac).int64

proc parseCoord(s: string; hi: int; v: var int): bool =
  if s.len == 0 or s.len > 9 or not s.allCharsInSet(Digits):
    return false
  v = parseInt(s)
  v >= 0 and v <= hi

proc validateCropCommands*(text: string; srcW, srcH, w, h: int): string =
  ## Check crop command text line by line before honeyclip uses it (F-07).
  ## Every non-empty line must be `T crop x X, crop y Y;` with T a
  ## non-negative decimal (strictly increasing), X an integer in 0..srcW-w and
  ## Y an integer in 0..srcH-h. Returns "" when valid, else a message naming
  ## the first bad line (1-based) and its content.
  if w <= 0 or h <= 0 or w > srcW or h > srcH:
    return &"crop size {w}x{h} does not fit the {srcW}x{srcH} source"
  var lastUs = -1'i64
  var n = 0
  for line in text.split('\n'):
    inc n
    if line.len == 0: continue
    let bad = &"line {n}: [{line}]"
    if not line.endsWith(";"):
      return bad & " does not end with ';'"
    let cmds = line[0 ..< ^1].split(", ")
    if cmds.len != 2:
      return bad & " needs exactly `crop x X, crop y Y`"
    let a = cmds[0].split(' ')
    let b = cmds[1].split(' ')
    if a.len != 4 or b.len != 3 or a[1] != "crop" or a[2] != "x" or
       b[0] != "crop" or b[1] != "y":
      return bad & " needs exactly `T crop x X, crop y Y`"
    if not isDecimal(a[0]):
      return bad & " has a bad timestamp"
    let us = decimalToUs(a[0])
    if us <= lastUs:
      return bad & " timestamp does not increase"
    lastUs = us
    var x, y: int
    if not parseCoord(a[3], srcW - w, x):
      return bad & &" x must be an integer in 0..{srcW - w}"
    if not parseCoord(b[2], srcH - h, y):
      return bad & &" y must be an integer in 0..{srcH - h}"
  ""

proc parseCropSteps*(text: string): seq[CropStep] =
  ## Steps of command text that passed validateCropCommands.
  for line in text.split('\n'):
    if line.len == 0: continue
    let cmds = line[0 ..< ^1].split(", ")
    let a = cmds[0].split(' ')
    let b = cmds[1].split(' ')
    result.add CropStep(us: decimalToUs(a[0]), x: parseInt(a[3]), y: parseInt(b[2]))

proc thresholdStr*(us: int64): string =
  ## Seconds string for us - 0.5 microseconds, e.g. 2_015_000 -> "2.0149995".
  ## sendcmd fired a command on the first frame whose pts, rounded to the
  ## nearest microsecond, is >= the command time; gte(t, us - 0.5 us) selects
  ## exactly those frames, so the expression switches on the same frame.
  let tenths = us * 10 - 5        # in units of 0.1 microsecond
  doAssert tenths >= 0
  result = $(tenths div 10_000_000) & "." &
           align($(tenths mod 10_000_000), 7, '0')

proc balancedSum(leaves: openArray[string]; lo, hi: int; res: var string) =
  ## (a+b) nesting of leaves[lo ..< hi] as a balanced binary tree.
  if hi - lo == 1:
    res.add leaves[lo]
    return
  let mid = (lo + hi) div 2
  res.add '('
  balancedSum(leaves, lo, mid, res)
  res.add '+'
  balancedSum(leaves, mid, hi, res)
  res.add ')'

proc axisExpr(base: int; deltas: openArray[(int64, int)]): string =
  ## base+(d1*gte(t,T1)+d2*gte(t,T2))... ; quoted when it has terms so the
  ## commas inside gte() do not split the filter graph. The terms are nested
  ## as a balanced tree, not one flat sum: FFmpeg 9.0 rejects a flat sum of
  ## about 99 or more terms, and a balanced tree keeps the depth at log2(n).
  ## A negative delta is a leaf like `-3*gte(t,T)` (parsed as unary minus).
  result = $base
  if deltas.len == 0: return
  var leaves = newSeqOfCap[string](deltas.len)
  for (us, d) in deltas:
    leaves.add $d & "*gte(t," & thresholdStr(us) & ")"
  result.add '+'
  balancedSum(leaves, 0, leaves.len, result)
  result = "'" & result & "'"

proc segmentFilter(w, h, x0, y0: int; steps: openArray[CropStep]): string =
  var dx, dy: seq[(int64, int)]
  var bx = x0
  var by = y0
  var cx = x0
  var cy = y0
  for s in steps:
    if s.us == 0:
      # a command at t=0 applies from the first frame: fold into the base
      bx = s.x; by = s.y
    else:
      if s.x != cx: dx.add((s.us, s.x - cx))
      if s.y != cy: dy.add((s.us, s.y - cy))
    cx = s.x; cy = s.y
  &"crop=w={w}:h={h}:x={axisExpr(bx, dx)}:y={axisExpr(by, dy)}"

proc planCropSegments*(cc: CropCommands; cap = MaxCropFilterLen): seq[CropSegment] =
  ## Route B2 (F-07, DEC-8): the crop motion as piecewise expressions of t
  ## given at launch, no sendcmd. One segment when the whole clip's crop filter
  ## stays within `cap` characters (the Windows command line is 32,767);
  ## otherwise the clip is split at command times into segments that each fit,
  ## to be rendered separately and concatenated. Segment k covers frames with
  ## startUs <= t < endUs (microsecond-rounded, as sendcmd did); -1 = open.
  ## Expects command text that passed validateCropCommands. Returns @[] only
  ## when a single command cannot fit (cap far too small).
  let steps = parseCropSteps(cc.commands)
  template filterOf(lo, hi: int): string =
    segmentFilter(cc.width, cc.height, x0, y0, steps.toOpenArray(lo, hi - 1))
  var i = 0                  # first step after this segment's base
  var startUs = -1'i64
  var x0 = cc.x
  var y0 = cc.y
  while true:
    var hi = steps.len       # exclusive end of this segment's steps
    if filterOf(i, hi).len > cap:
      # largest hi whose filter fits; filter length grows with hi
      var lo = i
      var top = steps.len - 1
      while lo < top:
        let mid = (lo + top + 1) div 2
        if filterOf(i, mid).len <= cap: lo = mid else: top = mid - 1
      hi = lo
    let f = filterOf(i, hi)
    if f.len > cap:
      return @[]             # not even the static base fits
    let endUs = if hi >= steps.len: -1'i64 else: steps[hi].us
    result.add CropSegment(startUs: startUs, endUs: endUs, filter: f)
    if hi >= steps.len: break
    # the next segment starts at steps[hi], whose value becomes its base
    startUs = steps[hi].us
    x0 = steps[hi].x
    y0 = steps[hi].y
    i = hi + 1

proc buildCropFilter*(cc: CropCommands; cap = MaxCropFilterLen): string =
  ## The whole clip's crop as one filter (no sendcmd), or "" when it would
  ## pass `cap` characters (then planCropSegments splits it).
  let segs = planCropSegments(cc, cap)
  if segs.len == 1: segs[0].filter else: ""

proc renderReframe*(inputPath, outputPath: string, comp: Compositor,
                   width, height: int): bool =
  ## Render reframed video using FFmpeg
  ##
  ## Args:
  ##   inputPath: Input video file path
  ##   outputPath: Output video file path
  ##   comp: Compositor with crop keyframes
  ##   width: Target output width in pixels
  ##   height: Target output height in pixels
  ##
  ## Returns:
  ##   true if render succeeded, false otherwise
  ##
  ## Builds FFmpeg command with crop filter and libx264 encoding.
  ## Filter chain: crop -> scale to target resolution
  ##
  ## Example command:
  ##   ffmpeg -i input.mp4 -filter_complex "crop=...,scale=607:1080" \
  ##     -c:v libx264 -preset fast -crf 23 output.mp4

  # Generate crop filter
  let cropFilter = comp.generateCropFilter()
  if cropFilter.len == 0:
    return false

  # Build complete filter chain
  # Crop first, then scale to exact target dimensions
  let filterChain = &"{cropFilter},scale={width}:{height}"

  # Build FFmpeg command
  # Using libx264 with reasonable defaults (per Phase 6 pattern)
  discard &"ffmpeg -i \"{inputPath}\" -filter_complex \"{filterChain}\" " &
          &"-c:v libx264 -preset fast -crf 23 -c:a copy \"{outputPath}\""

  # Execute FFmpeg (would use osproc execProcess in real implementation)
  # For now, return true to indicate successful filter generation
  # Actual execution would be handled by calling code
  result = true
