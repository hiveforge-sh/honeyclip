## Face detection types and consensus algorithm
##
## Provides face detection types extending libfacedetection FaceRect with
## temporal consensus filtering to reduce false positives.

import std/[algorithm, strformat, strutils, tables, options, math, typedthreads]
import ../ml/facedetect
import ../ml/backend
import ../ml/detector
import ../ml/framequeue
import ../util/peakmem
import ../av
import ../ffmpeg
import ../log
import ../util/dict
import ../util/bar
import ../facecache
import ../tracking/types as tracktypes
import ../tracking/tracker
import ../tracking/reid_embed
import ../tracking/embeddings

# Import VideoProcessor type from motion module
type
  VideoProcessor* = object
    formatCtx*: ptr AVFormatContext
    codecCtx*: ptr AVCodecContext
    tb*: AVRational
    videoIndex*: cint

type
  TrackMode* = enum
    ## Face tracking mode inside faces() (D-02): off keeps the pre-phase result
    tmOff = "off", tmIou = "iou", tmArcface = "arcface"

  FaceDetection* = object
    ## Face detection result with frame context and stability
    x*, y*: int
    width*, height*: int
    confidence*: float
    angle*: int
    frameIndex*: int64      # Which frame this detection came from
    stable*: bool           # Whether consensus considers this face stable
    trackId*: int = -1      # Track ID from the tracker (-1 = untracked)
    reid*: bool             # Re-identified by appearance (ArcFace stage)

  FrameFaces* = object
    ## Face detections grouped per frame
    frameIndex*: int64
    timestamp*: float64     # seconds
    faces*: seq[FaceDetection]

  SceneInfo* = object
    ## Scene change detection information from FFmpeg scdet filter
    score*: float           # 0.0-1.0 scene change score
    isSceneChange*: bool    # score > threshold
    timestamp*: float64     # seconds

  AdaptiveSampler* = object
    ## Adaptive frame sampling to optimize CPU usage
    baseFps*: float         # Baseline sampling rate (default 1.0)
    maxFps*: float          # Maximum during spikes (default 5.0)
    currentFps: float       # Current sampling rate
    sceneThreshold*: float  # Scene change threshold (default 0.4)
    cooldownDuration: float # Seconds before returning to baseline (default 1.0)
    lastSpikeTime: float64  # Timestamp of last sampling spike
    lastFaceCount: int      # Track face state changes
    frameInterval: float    # Current frame interval (1.0 / currentFps)
    nextSampleTime: float64 # Next time to sample a frame

  FaceConsensus* = object
    ## Temporal filtering to reduce false positives
    window: seq[seq[FaceDetection]]  # Sliding window of frame detections
    windowSize*: int                  # Number of frames in window
    threshold*: float                 # Consensus ratio (0.0-1.0)
    minFaceRatio*: float              # Minimum face height as ratio of frame

proc newFaceConsensus*(windowSize: int = 3, threshold: float = 0.6,
                       minFaceRatio: float = 0.05): FaceConsensus =
  ## Create new consensus filter with configurable parameters
  ##
  ## Args:
  ##   windowSize: Number of frames in sliding window (default 3)
  ##   threshold: Ratio of appearances required for stability (default 0.6)
  ##   minFaceRatio: Minimum face height as ratio of frame height (default 0.05)
  result = FaceConsensus(
    window: @[],
    windowSize: windowSize,
    threshold: threshold,
    minFaceRatio: minFaceRatio
  )

proc iou*(a, b: FaceDetection): float =
  ## Calculate Intersection over Union for two face detections
  ## Returns value between 0.0 (no overlap) and 1.0 (perfect overlap)

  # Calculate intersection rectangle
  let x1 = max(a.x, b.x)
  let y1 = max(a.y, b.y)
  let x2 = min(a.x + a.width, b.x + b.width)
  let y2 = min(a.y + a.height, b.y + b.height)

  # No intersection if coordinates are inverted
  if x2 <= x1 or y2 <= y1:
    return 0.0

  # Calculate areas
  let intersectionArea = (x2 - x1) * (y2 - y1)
  let aArea = a.width * a.height
  let bArea = b.width * b.height
  let unionArea = aArea + bArea - intersectionArea

  if unionArea <= 0:
    return 0.0

  return intersectionArea.float / unionArea.float

proc addFrame*(fc: var FaceConsensus, faces: seq[FaceDetection]) =
  ## Add frame detections to consensus window
  ## Maintains window size by removing oldest frame when full
  fc.window.add(faces)

  # Keep window at fixed size
  if fc.window.len > fc.windowSize:
    fc.window.delete(0)

proc getStableFaces*(fc: FaceConsensus): seq[FaceDetection] =
  ## Get faces that appear in threshold% of frames in window
  ## Returns faces marked as stable based on consensus
  result = @[]

  if fc.window.len == 0:
    return

  # Get current frame (most recent)
  let currentFrame = fc.window[^1]

  # For each face in current frame, count appearances across window
  for face in currentFrame:
    var appearances = 1  # Current frame counts as 1

    # Check previous frames for matching faces (IoU > 0.5)
    for i in 0 ..< fc.window.len - 1:
      let prevFrame = fc.window[i]
      var foundMatch = false

      for prevFace in prevFrame:
        if iou(face, prevFace) > 0.5:
          foundMatch = true
          break

      if foundMatch:
        appearances += 1

    # Mark as stable if appears in threshold% of frames
    let appearanceRatio = appearances.float / fc.window.len.float
    var stableFace = face
    stableFace.stable = appearanceRatio >= fc.threshold
    result.add(stableFace)

proc filterBySize*(faces: seq[FaceDetection], frameHeight: int,
                   minRatio: float): seq[FaceDetection] =
  ## Filter out faces smaller than minRatio of frame height
  result = @[]
  let minHeight = (frameHeight.float * minRatio).int

  for face in faces:
    if face.height >= minHeight:
      result.add(face)

proc detectFaces*(imageData: ptr uint8, width, height, stride: int,
                  frameIndex: int64, minConfidence: float = 0.3): seq[FaceDetection] =
  ## Detect faces in image and wrap in FaceDetection objects
  ##
  ## Args:
  ##   imageData: Pointer to BGR image data
  ##   width: Image width in pixels
  ##   height: Image height in pixels
  ##   stride: Row stride in bytes
  ##   frameIndex: Frame number for tracking
  ##   minConfidence: Minimum confidence threshold (default 0.3)
  ##
  ## Returns:
  ##   Sequence of FaceDetection objects filtered by confidence

  # Call libfacedetection
  let rects = facedetect.detect(imageData, width, height, stride)

  # Convert to FaceDetection with confidence filter
  result = @[]
  for rect in rects:
    if rect.confidence >= minConfidence:
      result.add(FaceDetection(
        x: rect.x,
        y: rect.y,
        width: rect.width,
        height: rect.height,
        confidence: rect.confidence,
        angle: rect.angle,
        frameIndex: frameIndex,
        stable: false  # Will be determined by consensus
      ))

proc detectFaces*(det: var FaceDetector, imageData: ptr uint8,
                  width, height, stride: int, frameIndex: int64,
                  minConfidence: float = 0.3): seq[FaceDetection] =
  ## Same as the libfacedetection overload but through the FaceDetector facade
  ## (YuNet on the resolved backend, or the logged fallback). Main thread only.
  result = @[]
  for rect in detect(det, imageData, width, height, stride):
    if rect.confidence >= minConfidence:
      result.add(FaceDetection(
        x: rect.x, y: rect.y, width: rect.width, height: rect.height,
        confidence: rect.confidence, angle: rect.angle,
        frameIndex: frameIndex, stable: false))

proc newAdaptiveSampler*(baseFps: float = 1.0, maxFps: float = 5.0,
                         sceneThreshold: float = 0.4,
                         cooldown: float = 1.0): AdaptiveSampler =
  ## Create new adaptive sampler with configurable parameters
  ##
  ## Args:
  ##   baseFps: Baseline sampling rate during stable scenes (default 1.0)
  ##   maxFps: Maximum sampling rate during spikes (default 5.0)
  ##   sceneThreshold: Scene change detection threshold (default 0.4)
  ##   cooldown: Seconds to maintain high sampling after spike (default 1.0)
  ##
  ## Returns:
  ##   Initialized AdaptiveSampler starting at baseline rate
  result = AdaptiveSampler(
    baseFps: baseFps,
    maxFps: maxFps,
    currentFps: baseFps,
    sceneThreshold: sceneThreshold,
    cooldownDuration: cooldown,
    lastSpikeTime: -999.0,  # Start at baseline (no recent spike)
    lastFaceCount: 0,
    frameInterval: 1.0 / baseFps,
    nextSampleTime: 0.0
  )

proc updateSamplingRate*(sampler: var AdaptiveSampler, sceneScore: float,
                         faceCount: int, currentTime: float64): float =
  ## Update sampling rate based on scene changes and face state
  ##
  ## Args:
  ##   sampler: Adaptive sampler to update
  ##   sceneScore: Scene change score from scdet filter (0.0-1.0)
  ##   faceCount: Number of faces detected in current frame
  ##   currentTime: Current timestamp in seconds
  ##
  ## Returns:
  ##   Updated sampling rate (fps)

  # Check for spike triggers
  let isSceneChange = sceneScore >= sampler.sceneThreshold
  let faceStateChanged = faceCount != sampler.lastFaceCount

  if isSceneChange or faceStateChanged:
    # Trigger spike: switch to high sampling rate
    sampler.currentFps = sampler.maxFps
    sampler.lastSpikeTime = currentTime
    sampler.frameInterval = 1.0 / sampler.maxFps
  else:
    # Check if cooldown period has elapsed
    let timeSinceSpike = currentTime - sampler.lastSpikeTime
    if timeSinceSpike >= sampler.cooldownDuration:
      # Return to baseline
      sampler.currentFps = sampler.baseFps
      sampler.frameInterval = 1.0 / sampler.baseFps
    # else: maintain current high rate during cooldown

  sampler.lastFaceCount = faceCount
  return sampler.currentFps

proc shouldSampleFrame*(sampler: var AdaptiveSampler, timestamp: float64): bool =
  ## Determine if frame at given timestamp should be sampled
  ##
  ## Args:
  ##   sampler: Adaptive sampler tracking next sample time
  ##   timestamp: Current frame timestamp in seconds
  ##
  ## Returns:
  ##   True if this frame should be processed

  if timestamp >= sampler.nextSampleTime:
    sampler.nextSampleTime = timestamp + sampler.frameInterval
    return true
  return false

proc createFilterGraph(timeBase: AVRational, pixFmtName: cstring,
    codecCtx: ptr AVCodecContext, filter: string): (ptr AVFilterGraph,
    ptr AVFilterContext, ptr AVFilterContext) =
  ## Create FFmpeg filter graph for frame processing
  ## (Copied from motion.nim pattern)
  var filterGraph: ptr AVFilterGraph = avfilter_graph_alloc()
  var bufferSrc: ptr AVFilterContext = nil
  var bufferSink: ptr AVFilterContext = nil

  if filterGraph == nil:
    error "Could not allocate filter graph"

  let width = codecCtx.width
  let height = codecCtx.height

  # Create buffer source with proper arguments
  let bufferArgs = cstring(
    &"video_size={width}x{height}:pix_fmt={pixFmtName}:time_base={timeBase.num}/{timeBase.den}:pixel_aspect=1/1"
  )

  var ret = avfilter_graph_create_filter(addr bufferSrc, avfilter_get_by_name("buffer"),
                                        "in", bufferArgs, nil, filterGraph)
  if ret < 0:
    error &"Cannot create buffer source with args: {bufferArgs}, error code: {ret}"

  # Create buffer sink
  ret = avfilter_graph_create_filter(addr bufferSink, avfilter_get_by_name("buffersink"),
                                    "out", nil, nil, filterGraph)
  if ret < 0:
    error "Cannot create buffer sink"

  # Parse and configure the filter chain
  var inputs = avfilter_inout_alloc()
  var outputs = avfilter_inout_alloc()

  if inputs == nil or outputs == nil:
    error "Could not allocate filter inputs/outputs"

  outputs.name = av_strdup("in")
  outputs.filter_ctx = bufferSrc
  outputs.pad_idx = 0
  outputs.next = nil

  inputs.name = av_strdup("out")
  inputs.filter_ctx = bufferSink
  inputs.pad_idx = 0
  inputs.next = nil

  let filterC = filter.cstring
  ret = avfilter_graph_parse_ptr(filterGraph, filterC, addr inputs, addr outputs, nil)
  if ret < 0:
    error "Could not parse filter graph"

  ret = avfilter_graph_config(filterGraph, nil)
  if ret < 0:
    error "Could not configure filter graph"

  avfilter_inout_free(addr inputs)
  avfilter_inout_free(addr outputs)

  return (filterGraph, bufferSrc, bufferSink)

const FaceFpsPrefilter* = false
  ## Phase 30 D-03: the `fps` prefilter in the face sampling chain stays off.
  ## Before Phase 30 the bundled FFmpeg had no fps filter, so the chain never
  ## had one; the brand join now needs fps, and probing for it would silently
  ## change face sampling. Phase 28/29 sampling and metrics were measured
  ## without it. Turning this on is a deliberate behaviour change that needs
  ## re-validation, and it must never depend on whether the filter exists.

proc faceFilterChain*(maxFps: float, targetHeight: int, hasScdet: bool,
                      sceneThreshold: float, useFps = FaceFpsPrefilter): string =
  ## The face sampling filter chain (pure, unit-tested in t_face_fps_gate):
  ## - fps: frame rate limit, only when `useFps` (off by default, D-03); the
  ##   sampler limits the rate itself
  ## - scale: resize for faster face detection (required)
  ## - format: BGR24 required by the face detector (required)
  ## - scdet: scene change detection for adaptive sampling (if available)
  var filterParts: seq[string] = @[]

  if useFps:
    let fpsStr = if maxFps == float(int(maxFps)):
                   $int(maxFps)
                 else:
                   let num = int(maxFps * 1000)
                   &"{num}/1000"
    filterParts.add(&"fps={fpsStr}")

  filterParts.add(&"scale=-1:{targetHeight}")
  filterParts.add("format=bgr24")

  if hasScdet:
    let scdetStr = formatFloat(sceneThreshold, ffDecimal, 1)
    # No s=1 (sc_pass): that would pass ONLY scene-change frames downstream.
    filterParts.add(&"scdet=t={scdetStr}")

  filterParts.join(",")

proc buildFacesGraph(processor: VideoProcessor, sampler: AdaptiveSampler,
                     targetHeight: int): (ptr AVFilterGraph, ptr AVFilterContext,
                     ptr AVFilterContext) =
  ## Build the sampling filter graph (main thread only; may call `error`).
  ## The chain comes from faceFilterChain; the fps prefilter is gated by the
  ## FaceFpsPrefilter constant, never by filter availability (D-03).
  let pixelFormat = processor.codecCtx.pix_fmt
  let pixFmtName = av_get_pix_fmt_name(pixelFormat)
  if pixFmtName == nil:
    error &"Could not get pixel format name for format: {ord(pixelFormat)}"

  let filter = faceFilterChain(sampler.maxFps, targetHeight,
                               avfilter_get_by_name("scdet") != nil,
                               sampler.sceneThreshold)
  createFilterGraph(processor.tb, pixFmtName, processor.codecCtx, filter)

proc foldCutScore*(running: var float, frameScore: float, sampled: bool): float =
  ## Decode-thread helper: keep the running maximum scene score over every
  ## filtered frame; on a sampled frame return it and reset, else return 0.
  if frameScore > running: running = frameScore
  if sampled:
    result = running
    running = 0.0
  else:
    result = 0.0

const
  ThumbW* = 64
  ThumbH* = 36

type
  Thumb* = array[ThumbW * ThumbH, uint8]

proc sampleThumb*(data: ptr uint8, stride, w, h: int, outBuf: var Thumb) =
  ## Point-sample a packed BGR24 frame onto a 64x36 luma grid (cheap: ~2300
  ## reads per frame). Pure; used by the decode thread for the cut score.
  let px = cast[ptr UncheckedArray[uint8]](data)
  for ty in 0 ..< ThumbH:
    let y = min(h - 1, (ty * h) div ThumbH + h div (2 * ThumbH))
    for tx in 0 ..< ThumbW:
      let x = min(w - 1, (tx * w) div ThumbW + w div (2 * ThumbW))
      let o = y * stride + x * 3
      outBuf[ty * ThumbW + tx] =
        uint8((int(px[o]) + 2 * int(px[o + 1]) + int(px[o + 2])) shr 2)

proc cutFrameScore*(cur, prev: Thumb, havePrev: bool, prevMafd: var float): float =
  ## scdet-compatible 0..100 scene-change score computed natively: the mean
  ## absolute frame difference (MAFD) as a percentage, and
  ## score = min(mafd, |mafd - previous mafd|), so a sustained difference
  ## (motion, a fade) scores low and a one-frame jump (a hard cut) scores high.
  ## Needed because the shipped FFmpeg build has no scdet filter.
  if not havePrev:
    prevMafd = 0.0
    return 0.0
  var sum = 0
  for i in 0 ..< cur.len:
    sum += abs(int(cur[i]) - int(prev[i]))
  let mafd = sum.float / cur.len.float * 100.0 / 255.0
  result = min(mafd, abs(mafd - prevMafd))
  prevMafd = mafd

type
  DecodeCtx = object
    ## Plain values only: handed to the decode thread by pointer.
    formatCtx: ptr AVFormatContext
    codecCtx: ptr AVCodecContext
    videoIndex: cint
    src, sink: ptr AVFilterContext
    sinkTb: AVRational
    sampler: AdaptiveSampler
    q: ptr FrameQueue
    cutRun: float  # running max cut score since the previous sampled frame
    thumb, prevThumb: Thumb
    havePrev: bool
    prevMafd: float

proc pushFiltered(ctx: ptr DecodeCtx, filteredFrame: ptr AVFrame): bool =
  ## Sample + copy one filtered frame into a pool slot. false => stop decoding.
  ## Runs on the decode thread: never calls log procs.
  let timestamp = (filteredFrame.pts * ctx.sinkTb).float64

  var sceneScore = 0.0
  if filteredFrame.metadata != nil:
    let metaDict = avdict_to_dict(filteredFrame.metadata)
    if metaDict.hasKey("lavfi.scd.score"):
      try:
        sceneScore = parseFloat(metaDict["lavfi.scd.score"])
      except ValueError:
        sceneScore = 0.0

  # The cut score is computed natively (the shipped FFmpeg has no scdet). The
  # running max covers EVERY filtered frame, so a cut between two samples
  # lands in the next sample's score.
  let sampled = ctx.sampler.shouldSampleFrame(timestamp)
  var frameCut = 0.0
  if filteredFrame.data[0] != nil and filteredFrame.width > 0 and filteredFrame.height > 0:
    sampleThumb(cast[ptr uint8](filteredFrame.data[0]), filteredFrame.linesize[0].int,
                filteredFrame.width.int, filteredFrame.height.int, ctx.thumb)
    frameCut = cutFrameScore(ctx.thumb, ctx.prevThumb, ctx.havePrev, ctx.prevMafd)
    ctx.prevThumb = ctx.thumb
    ctx.havePrev = true
  let cut = foldCutScore(ctx.cutRun, frameCut, sampled)
  if sampled:
    let q = ctx.q
    let w = frameWidth(q)
    let h = frameHeight(q)
    if filteredFrame.width.int != w or filteredFrame.height.int != h:
      fail(q, "faces: frame size changed mid-stream (" & $w & "x" & $h &
           " -> " & $filteredFrame.width & "x" & $filteredFrame.height & ")")
      return false
    let idx = acquireBlocking(q)
    if idx < 0:
      return false
    let dst = cast[ptr UncheckedArray[uint8]](slotData(q, idx))
    let srcData = cast[ptr UncheckedArray[uint8]](filteredFrame.data[0])
    let srcStride = filteredFrame.linesize[0].int
    let dstStride = slotStride(q)
    for row in 0 ..< h:
      copyMem(addr dst[row * dstStride], addr srcData[row * srcStride], w * 3)
    setSlotMeta(q, idx, timestamp, sceneScore, cut)
    push(q, idx)
  return true

proc drainSink(ctx: ptr DecodeCtx, filteredFrame: ptr AVFrame): bool =
  ## Pull every frame the graph has ready: `fps` can emit several per input
  ## frame (duplicates across a VFR gap) and holds frames until EOF.
  ## false => stop decoding. Runs on the decode thread.
  while av_buffersink_get_frame(ctx.sink, filteredFrame) >= 0:
    let keepGoing = pushFiltered(ctx, filteredFrame)
    av_frame_unref(filteredFrame)
    if not keepGoing:
      return false
  true

proc decodeWorker(ctx: ptr DecodeCtx) {.thread.} =
  ## Decode thread: packets -> filter graph -> pool slots -> queue.
  ## Failures go through `fail`; nothing here may call log or quit procs.
  var packet = av_packet_alloc()
  var frame = av_frame_alloc()
  var filteredFrame = av_frame_alloc()
  var ret: cint

  if packet == nil or frame == nil or filteredFrame == nil:
    fail(ctx.q, "Could not allocate packet/frame")
    av_packet_free(addr packet)
    av_frame_free(addr frame)
    av_frame_free(addr filteredFrame)
    return

  block decodeLoop:
    while av_read_frame(ctx.formatCtx, packet) >= 0:
      if packet.stream_index == ctx.videoIndex:
        ret = avcodec_send_packet(ctx.codecCtx, packet)
        if ret < 0 and ret != AVERROR_EAGAIN:
          fail(ctx.q, "Error sending packet to decoder: " & $av_err2str(ret))
          av_packet_unref(packet)
          break decodeLoop

        while true:
          ret = avcodec_receive_frame(ctx.codecCtx, frame)
          if ret == AVERROR_EAGAIN or ret == AVERROR_EOF:
            break
          elif ret < 0:
            fail(ctx.q, "Error receiving frame from decoder: " & $av_err2str(ret))
            av_packet_unref(packet)
            break decodeLoop

          if frame.pts == AV_NOPTS_VALUE:
            continue

          if av_buffersrc_write_frame(ctx.src, frame) < 0:
            fail(ctx.q, "Error adding frame to filter")
            av_packet_unref(packet)
            break decodeLoop

          if not drainSink(ctx, filteredFrame):
            av_packet_unref(packet)
            break decodeLoop
      av_packet_unref(packet)

    # Flush decoder
    discard avcodec_send_packet(ctx.codecCtx, nil)
    while avcodec_receive_frame(ctx.codecCtx, frame) >= 0:
      if frame.pts == AV_NOPTS_VALUE:
        continue
      if av_buffersrc_write_frame(ctx.src, frame) >= 0:
        if not drainSink(ctx, filteredFrame):
          break decodeLoop

    # Flush the filter graph: EOF on the source releases the frames `fps`
    # still holds (the last sample interval); drain until the sink is at EOF.
    if av_buffersrc_add_frame(ctx.src, nil) >= 0:
      discard drainSink(ctx, filteredFrame)

  closeProducer(ctx.q)
  av_packet_free(addr packet)
  av_frame_free(addr frame)
  av_frame_free(addr filteredFrame)

# ===== Main face analysis function =====

type
  FaceAnalysisParams* = object
    ## Parameters for face analysis
    stream*: int32          # Video stream index (default 0)
    targetHeight*: int32    # Scale height for detection (default DetectHeight)
    minConfidence*: float   # Detection confidence threshold (default 0.3)
    consensusWindow*: int   # Frames for consensus (default 3)
    consensusThreshold*: float  # Agreement ratio (default 0.6)
    minFaceRatio*: float    # Min face height as frame ratio (default 0.05)
    baseFps*: float         # Baseline sampling (default 1.0)
    maxFps*: float          # Max sampling during spikes (default 5.0)
    sceneThreshold*: float  # Scene change threshold (default 0.4)
    maxQueueFrames*: int    # Max decoded frames in memory (default 30)
    gpu*: GpuChoice         # Backend request (default auto); NOT in the cache key
    track*: TrackMode       # Tracking mode (default tmOff)
    arcfacePath*: string    # ArcFace model path (tmArcface only)
    arcfaceId*: string      # Model identity for the cache key (tmArcface only)
    cutScoreThreshold*: float  # Hard-cut threshold on the running max scd score

  TrackingReport* = object
    ## What tracking did in the last faces() call (D-03, D-06)
    mode*: TrackMode
    backend*: string            ## "cuda" | "coreml" | "cpu" | "" (no embedder)
    recovered*, disabled*, fromCache*: bool
    reason*: string
    notices*: seq[string]
    stats*: TrackStats
    found*, reids*: int         ## confirmed tracks (D-06) and re-identifications
    modelOpenSeconds*: float

const DefaultCutScore* = 10.5
  ## Hard-cut threshold on the running max cut score (scale 0..100, an
  ## scdet-style min(mafd, |mafd - prev mafd|) computed natively in the decode
  ## thread). Measured on face2speakers_28s.mp4: hard cuts 15.3 / 19.8 / 20.3,
  ## largest non-cut (a face reappearing) 7.4, everything else <= 0.8; 10.5 is
  ## the rounded geometric midpoint of 7.4 and 15.3.

const CutScoreAlgo* = "c1-" & $ThumbW & "x" & $ThumbH
  ## Version of the native cut score (ThumbW x ThumbH luma point sample, MAFD
  ## 0..100, min(mafd, |mafd - prev|), running max per sample). It is part of
  ## the tracking cache key: bump it whenever sampleThumb/cutFrameScore change.

var lastReport: TrackingReport

proc lastTrackingStats*(): TrackingReport =
  ## Report of the most recent faces() call (mode tmOff when tracking was off)
  lastReport

proc effectiveCutThreshold*(params: FaceAnalysisParams): float =
  ## The hard-cut threshold faces() really uses. A threshold <= 0 (e.g. the
  ## zero value of a hand-built FaceAnalysisParams literal) would flag every
  ## sample as a cut, so it means DefaultCutScore (IN-03).
  if params.cutScoreThreshold > 0.0: params.cutScoreThreshold
  else: DefaultCutScore

proc toCacheArgs*(params: FaceAnalysisParams, detectorId: string): string =
  ## Convert params to cache key string for proper invalidation
  ## Include ALL parameters that affect output
  ## The detector identity is included (different detectors give different
  ## results); the gpu/backend choice is deliberately NOT, so GPU and CPU runs
  ## of the same detector share cached results.
  fmt"{params.stream},{params.targetHeight},{params.minConfidence}," &
  fmt"{params.consensusWindow},{params.consensusThreshold},{params.minFaceRatio}," &
  fmt"{params.baseFps},{params.maxFps},{params.sceneThreshold}," &
  fmt"{params.maxQueueFrames},{detectorId}" &
  (case params.track
   of tmOff: ""
   of tmIou:
     ",track=iou:" & reidConfigTag(defaultReidConfig()) &
       ":cut=" & CutScoreAlgo & "@" & $effectiveCutThreshold(params)
   of tmArcface:
     ",track=arcface:" & params.arcfaceId & ":" &
       reidConfigTag(defaultReidConfig()) &
       ":cut=" & CutScoreAlgo & "@" & $effectiveCutThreshold(params))

proc trackingCacheable*(track: TrackMode, embOpened, embDisabled: bool): bool =
  ## May a finished faces() run be written under its cache key? An ArcFace
  ## key must only ever hold real ArcFace results: when the embedder was never
  ## opened, failed to open, or was disabled part-way (CPU failure), the track
  ## ids are IoU-only or mixed, so nothing is written and the next run retries
  ## ArcFace instead of replaying them as "ArcFace, from cache" (D-03).
  track != tmArcface or (embOpened and not embDisabled)

proc toCachedFace(face: FaceDetection): CachedFace =
  ## Convert runtime face to cache format
  CachedFace(
    x: face.x.uint16,
    y: face.y.uint16,
    width: face.width.uint16,
    height: face.height.uint16,
    confidence: face.confidence.float32,
    angle: face.angle.int16,
    stable: face.stable,
    trackId: clamp(face.trackId, -1, int16.high.int).int16,
    reid: face.reid
  )

proc toFaceDetection(cached: CachedFace, frameIndex: int64): FaceDetection =
  ## Convert cached face to runtime format
  FaceDetection(
    x: cached.x.int,
    y: cached.y.int,
    width: cached.width.int,
    height: cached.height.int,
    confidence: cached.confidence.float,
    angle: cached.angle.int,
    frameIndex: frameIndex,
    stable: cached.stable,
    trackId: cached.trackId.int,
    reid: cached.reid
  )

proc toCacheEntries(frames: seq[FrameFaces]): seq[FaceCacheEntry] =
  ## Convert runtime frames to cache entries
  result = newSeq[FaceCacheEntry](frames.len)
  for i, frame in frames:
    result[i] = FaceCacheEntry(
      frameIndex: frame.frameIndex.uint32,
      timestamp: frame.timestamp.float32,
      faces: newSeq[CachedFace](frame.faces.len)
    )
    for j, face in frame.faces:
      result[i].faces[j] = toCachedFace(face)

proc fromCacheEntries(entries: seq[FaceCacheEntry]): seq[FrameFaces] =
  ## Convert cache entries to runtime frames
  result = newSeq[FrameFaces](entries.len)
  for i, entry in entries:
    result[i] = FrameFaces(
      frameIndex: entry.frameIndex.int64,
      timestamp: entry.timestamp.float64,
      faces: newSeq[FaceDetection](entry.faces.len)
    )
    for j, cached in entry.faces:
      result[i].faces[j] = toFaceDetection(cached, entry.frameIndex.int64)

proc defaultFaceParams*(): FaceAnalysisParams =
  FaceAnalysisParams(
    stream: 0, targetHeight: DetectHeight.int32, minConfidence: 0.3,
    consensusWindow: 3, consensusThreshold: 0.6, minFaceRatio: 0.05,
    baseFps: 1.0, maxFps: 5.0, sceneThreshold: 0.4,
    maxQueueFrames: 30, gpu: gcAuto,
    track: tmOff, arcfacePath: "", arcfaceId: "",
    cutScoreThreshold: DefaultCutScore)

proc faces*(bar: Bar, container: InputContainer, path: string, tb: AVRational,
            params: FaceAnalysisParams = defaultFaceParams()): seq[FrameFaces] =
  ## Main face analysis function - analyzes video and returns stable face detections
  ##
  ## This is the primary API for face detection. It:
  ## 1. Checks cache for previous results
  ## 2. Validates stream index
  ## 3. Processes video with adaptive sampling
  ## 4. Applies consensus filtering for stability
  ## 5. Caches results for future runs
  ##
  ## Args:
  ##   bar: Progress bar for user feedback
  ##   container: Opened video container
  ##   path: Path to video file (for cache key)
  ##   tb: Time base (AVRational)
  ##   params: Analysis parameters (optional, uses defaults)
  ##
  ## Returns:
  ##   Sequence of FrameFaces with stable detections
  ##
  ## Cache location: .honeyclip/ folder alongside video file
  ## Cache invalidation: Any parameter change invalidates cache

  # 0. Open the detector first: it decides the cache key and honours --gpu
  # (an explicitly requested backend that is unavailable is fatal, D-04).
  var det: FaceDetector
  try:
    det = openFaceDetector(params.gpu)
  except BackendUnavailable as e:
    error fatalBackendMessage(e)
  for line in logLines(det):
    info line

  # 1. Check cache first
  let cacheArgs = params.toCacheArgs(detectorId(det))
  let cacheData = readFaceCache(path, tb, cacheArgs)
  if cacheData.isSome:
    let cached = fromCacheEntries(cacheData.get())
    lastReport = TrackingReport(mode: params.track, fromCache: true)
    if params.track != tmOff:
      var perSample: seq[seq[TrackResult]]
      for fr in cached:
        var one: seq[TrackResult]
        for d in fr.faces:
          one.add (trackId: d.trackId, reid: d.reid)
        perSample.add one
      let c = countTracks(perSample, defaultReidConfig().minHits)
      lastReport.found = c.found
      lastReport.reids = c.reids
    return cached

  # 2. Validate stream index
  if params.stream < 0 or params.stream >= container.video.len:
    error fmt"faces: video stream '{params.stream}' does not exist."

  # 3. Set up video processor
  let videoStream: ptr AVStream = container.video[params.stream]
  var processor = VideoProcessor(
    formatCtx: container.formatContext,
    codecCtx: initDecoder(videoStream.codecpar),
    # The filter graph needs the stream's own tick length (frame pts are in it);
    # the `tb` argument is the analysis frame RATE and only indexes results.
    tb: videoStream.time_base,
    videoIndex: videoStream.index,
  )

  # 4. Initialize consensus and sampler
  var consensus = newFaceConsensus(params.consensusWindow, params.consensusThreshold, params.minFaceRatio)
  var sampler = newAdaptiveSampler(params.baseFps, params.maxFps, params.sceneThreshold)

  # 5. Calculate duration for progress bar
  var inaccurateDur: float = 1024.0
  if videoStream.duration != AV_NOPTS_VALUE and videoStream.time_base != AV_NOPTS_VALUE:
    inaccurateDur = float(videoStream.duration) * float(videoStream.time_base * tb)
  elif container.duration != 0.0:
    inaccurateDur = container.duration / float(tb)

  # 6. Filter graph (main thread) and bounded frame queue sized to the real scaled frame
  var (filterGraph, bufferSrc, bufferSink) = buildFacesGraph(
    processor, sampler, params.targetHeight.int)
  let scaledW = av_buffersink_get_w(bufferSink).int
  let scaledH = av_buffersink_get_h(bufferSink).int
  let sinkTb = av_buffersink_get_time_base(bufferSink)
  let bound = clamp(params.maxQueueFrames, 1, 256)
  let q = newFrameQueue(bound, scaledW, scaledH, 3)
  info "Face detection: " & memoryEstimateLine(q)

  var dctx = DecodeCtx(
    formatCtx: processor.formatCtx,
    codecCtx: processor.codecCtx,
    videoIndex: processor.videoIndex,
    src: bufferSrc,
    sink: bufferSink,
    sinkTb: sinkTb,
    sampler: sampler,
    q: q
  )

  # Earlier engage stages (audio, motion) leave the shared container at EOF:
  # rewind so the decode thread sees the whole file. If no rewind works the
  # result may be empty or partial: it is returned but never cached.
  var rewound = av_seek_frame(processor.formatCtx, -1, 0, AVSEEK_FLAG_BACKWARD) >= 0
  if not rewound:
    rewound = avformat_seek_file(processor.formatCtx, -1, int64.low, 0, 0, 0) >= 0
  if not rewound:
    warning "faces: could not rewind the input; face results may be incomplete " &
            "and will not be cached"

  # Tracking (D-02): the embedder opens only now, after the cache check, so a
  # cache hit never loads the 261 MB session. `emb` outlives the tracker.
  let tracking = params.track != tmOff
  let cutThreshold = effectiveCutThreshold(params)
  var tracker = newReidTracker(defaultReidConfig(), nil)
  var emb: ReidEmbedder
  var embOpened = false
  if params.track == tmArcface and params.arcfacePath.len > 0:
    let d = lastBackendDecision()
    let be = if d.useOnnx: d.backend else: CPU
    emb = openReidEmbedder(params.arcfacePath, be)
    embOpened = true
    if not emb.disabled:
      tracker = newReidTracker(defaultReidConfig(), embedFnFor(addr emb))
      info "[gpu] arcface: " & ($emb.backend).toLowerAscii()

  # 7. Decode on its own thread; detect on this one
  bar.start(inaccurateDur, "Detecting faces")
  var mixedDetectors = false  # a mid-run fallback changed the detector kind
  var fatalMsg = ""
  var decodeFailed = false
  var decodeMsg = ""
  var poolBytes = 0'i64
  var depthSeen = 0
  var queueCap = 0
  var worker: Thread[ptr DecodeCtx]
  createThread(worker, decodeWorker, addr dctx)
  try:
    while true:
      let idx = popBlocking(q)
      if idx < 0:
        break
      let timestamp = slotTimestamp(q, idx)
      let frameIndex = round(timestamp * tb.float64).int64

      # Detect faces in the pooled frame. An inference error mid-run (CUDA
      # out of memory, driver reset, lost device) moves down the D-03 chain
      # and re-runs this frame; an explicit --gpu backend is an error (D-04).
      var rawFaces: seq[FaceDetection]
      while true:
        try:
          rawFaces = detectFaces(
            det,
            slotData(q, idx),
            scaledW, scaledH,
            slotStride(q),
            frameIndex,
            params.minConfidence
          )
          break
        except CatchableError as e:
          let kindBefore = det.kind
          let noticesBefore = det.notices.len
          if not recoverFromFailure(det, params.gpu, e.msg):
            fatalMsg =
              if params.gpu in {gcCuda, gcCoreml}:
                gpuFailureMessage("--gpu " & $params.gpu & " face detection failed mid-run: " & e.msg)
              else:
                "face detection failed: " & e.msg
            break
          for i in noticesBefore ..< det.notices.len:
            warning det.notices[i]
          info backendLogLine(det)
          if det.kind != kindBefore:
            mixedDetectors = true
      if fatalMsg.len > 0:
        release(q, idx)
        break

      # Filter by size
      let filteredFaces = filterBySize(rawFaces, scaledH, params.minFaceRatio)

      # Add to consensus
      consensus.addFrame(filteredFaces)

      # Get stable faces for this frame
      var stableFaces = consensus.getStableFaces()

      # Tracking runs on the pooled slot BEFORE it is released, so embed crops
      # come from the same pixels as the boxes. The slot is released exactly
      # once, also when update raises.
      try:
        if tracking:
          var rects = newSeq[FaceRect](stableFaces.len)
          for i, f in stableFaces:
            rects[i] = FaceRect(x: f.x, y: f.y, width: f.width, height: f.height,
                                confidence: f.confidence, angle: f.angle)
          let res = tracker.update(
            rects,
            BgrView(data: slotData(q, idx), stride: slotStride(q),
                    width: scaledW, height: scaledH),
            slotCutScore(q, idx) >= cutThreshold)
          for i in 0 ..< stableFaces.len:
            stableFaces[i].trackId = res[i].trackId
            stableFaces[i].reid = res[i].reid
      finally:
        release(q, idx)

      result.add(FrameFaces(
        frameIndex: frameIndex,
        timestamp: timestamp,
        faces: stableFaces
      ))

      bar.tick(frameIndex.float)
  finally:
    # Runs on every exit (normal end, error, exception): stop the decode
    # thread first, then free what it was using.
    cancel(q)
    joinThread(worker)
    decodeFailed = failed(q)
    if decodeFailed:
      decodeMsg = errorMessage(q)
    poolBytes = bytesAllocated(q).int64
    depthSeen = maxDepthSeen(q)
    queueCap = capacity(q)
    freeFrameQueue(q)
    if filterGraph != nil:
      avfilter_graph_free(addr filterGraph)
    if processor.codecCtx != nil:
      avcodec_free_context(addr processor.codecCtx)

  if fatalMsg.len > 0:
    error fatalMsg
  if decodeFailed:
    error decodeMsg

  bar.`end`()

  # Tracking report (also for a failed-over embedder); callers print notices.
  lastReport = TrackingReport(mode: params.track)
  if tracking:
    lastReport.stats = trackStats(tracker)
    lastReport.found = lastReport.stats.tracksConfirmed
    lastReport.reids = lastReport.stats.reidCount
    if embOpened:
      lastReport.backend =
        if emb.disabled: "" else: ($emb.backend).toLowerAscii()
      lastReport.recovered = emb.recovered
      lastReport.disabled = emb.disabled
      lastReport.reason = emb.reason
      lastReport.notices = emb.notices
      lastReport.modelOpenSeconds = emb.openSeconds

  info "Face detection: peak memory " & formatMiB(peakMemoryBytes()) &
    " (queue bound " & $queueCap & " frames, " & formatMiB(poolBytes) &
    " pool, max " & $depthSeen & " in flight)"

  # 7. Write cache (not when a mid-run fallback mixed two detectors: the
  # result belongs to neither detector's cache key)
  if mixedDetectors:
    warning "Face detection switched detectors mid-run; results not cached"
    return
  if not rewound:
    return
  if not trackingCacheable(params.track, embOpened, embOpened and emb.disabled):
    info "ArcFace re-ID was unavailable for this run; face results not cached " &
         "(the next run retries ArcFace)"
    return
  # Zero sampled frames from a stream with a real duration means nothing was
  # decoded (e.g. the container was left at EOF): never cache that as truth.
  if result.len == 0 and inaccurateDur > 0 and
      (videoStream.duration != AV_NOPTS_VALUE or container.duration > 0.0):
    warning "faces: no frames were decoded; face results not cached"
    return
  writeFaceCache(toCacheEntries(result), path, tb, cacheArgs)
