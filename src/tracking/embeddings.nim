## Face Embedding Extraction
##
## Provides face re-identification via ArcFace ONNX model.
## Extracts 512-dimensional embeddings for persistent identity tracking.

import std/[math, os]
import ../ml/onnx
import ../ml/gpu_runtime
import ../ml/modelcache
import ../ml/facedetect
import ../ml/detector
import types

type
  FaceEmbedder* = object
    ## Face embedding extractor using ArcFace model
    ## The ONNX environment is the process-wide sharedOrtEnv (never freed).
    session: OrtSession
    backend*: GpuBackend   # Backend the session was opened on
    inputSize*: int        # Model input size (112 for standard ArcFace)
    embeddingDim*: int     # Output dimension (512 for ArcFace)

  EmbeddingError* = object of CatchableError
    ## Exception raised when embedding extraction fails

  EmbedSessionFactory* = proc (modelPath: string, backend: GpuBackend): FaceEmbedder
    ## Real implementation: initEmbedder (tests inject fakes)

  EmbedRunFn* = proc (e: FaceEmbedder, view: BgrView, box: FaceRect): seq[float32]
    ## Real implementation: extractEmbedding on the view; raises EmbeddingError

const EmbedMargin* = 0.15
  ## Crop margin per side, as a fraction of max(w, h) (D-09)

const ArcFaceRawInput* = true
  ## Feed raw 0..255 RGB: the pinned onnx/models arcfaceresnet100-8 graph
  ## normalizes internally (_minusscalar0/_mulscalar0). Flip to false only if
  ## the real-model check shows otherwise.

proc initEmbedder*(modelPath: string, backend: GpuBackend = CPU): FaceEmbedder =
  ## Initialize face embedder with an ArcFace ONNX model, loaded through
  ## loadModelWithProviders on the given backend (no silent fallback).
  ##
  ## Raises:
  ##   EmbeddingError: If model file doesn't exist or can't be loaded

  if not fileExists(modelPath):
    raise newException(EmbeddingError,
      "ArcFace model not found at: " & modelPath &
      ". Use --arcface auto to download the pinned onnx/models " &
      "arcfaceresnet100-8 (261 MB, SHA-256 verified), or set HONEYCLIP_ARCFACE_MODEL.")

  try:
    result.session = loadModelWithProviders(sharedOrtEnv()[], modelPath, backend)
    result.backend = backend
    result.inputSize = 112      # ArcFace standard input
    result.embeddingDim = 512   # ArcFace output dimension
  except OrtError as e:
    raise newException(EmbeddingError,
      "Failed to load ArcFace model on " & $backend & ": " & e.msg)

proc resolveArcfaceModel*(arg: string, download: DownloadFn = realModelDownload):
    tuple[path: string, err: string, downloaded: bool] =
  ## "" -> nothing (no network); "auto" -> pinned download via the model cache
  ## (the only place a 261 MB fetch can start, D-20); otherwise a user path.
  if arg == "": return ("", "", false)
  if arg == "auto":
    let r = ensureModel(ArcFaceSpec, allowDownload = true, download)
    if r.ok: return (r.path, "", r.downloaded)
    return ("", r.err, false)
  if fileExists(arg): return (arg, "", false)
  ("", "ArcFace model not found: " & arg, false)

proc preprocessFace*(imageData: ptr uint8, x, y, w, h, stride, imgW, imgH: int): seq[float32] =
  ## Preprocess face region for ArcFace inference (D-09)
  ##
  ## The crop is a square of side max(w, h) * (1 + 2 * EmbedMargin) centred on
  ## the box, sampled bilinearly to 112x112. Samples outside the image are 0.
  ## There is no landmark alignment (deferred, D-09).
  ##
  ## Args:
  ##   imageData: Pointer to image data (BGR format)
  ##   x, y, w, h: Face bounding box
  ##   stride: Row stride in bytes
  ##   imgW, imgH: Full image dimensions
  ##
  ## Returns:
  ##   Flattened float32 array [1, 3, 112, 112] = 37632 elements
  ##   Raw 0..255 RGB when ArcFaceRawInput, else normalized to [-1, 1]

  const targetSize = 112
  const plane = targetSize * targetSize

  result = newSeq[float32](3 * plane)

  if w <= 0 or h <= 0 or imgW <= 0 or imgH <= 0 or imageData == nil:
    return result

  let side = max(w, h).float * (1.0 + 2.0 * EmbedMargin)
  let left = (x.float + w.float / 2.0) - side / 2.0
  let top = (y.float + h.float / 2.0) - side / 2.0
  let step = side / targetSize.float
  let img = cast[ptr UncheckedArray[uint8]](imageData)

  template px(ix, iy, ch: int): float32 =
    if ix < 0 or iy < 0 or ix >= imgW or iy >= imgH: 0.0f
    else: img[iy * stride + ix * 3 + ch].float32

  for outY in 0 ..< targetSize:
    let sy = top + (outY.float + 0.5) * step - 0.5
    let fy0 = floor(sy)
    let iy0 = fy0.int
    let wy = (sy - fy0).float32
    for outX in 0 ..< targetSize:
      let sx = left + (outX.float + 0.5) * step - 0.5
      let fx0 = floor(sx)
      let ix0 = fx0.int
      let wx = (sx - fx0).float32
      var rgb: array[3, float32]  # indexed by BGR channel
      for ch in 0 .. 2:
        let top2 = px(ix0, iy0, ch) * (1 - wx) + px(ix0 + 1, iy0, ch) * wx
        let bot = px(ix0, iy0 + 1, ch) * (1 - wx) + px(ix0 + 1, iy0 + 1, ch) * wx
        rgb[ch] = top2 * (1 - wy) + bot * wy
      let outIdx = outY * targetSize + outX
      # BGR -> RGB, CHW; the pinned graph normalizes internally
      for c in 0 .. 2:
        let v = min(255.0f, max(0.0f, rgb[2 - c]))  # guard float rounding
        result[c * plane + outIdx] =
          if ArcFaceRawInput: v else: (v - 127.5f) / 128.0f

proc extractEmbedding*(embedder: FaceEmbedder, imageData: ptr uint8,
                       x, y, w, h, stride, imgW, imgH: int): seq[float32] =
  ## Extract 512-dim face embedding from image region
  ##
  ## Returns:
  ##   Normalized 512-dim embedding vector (L2 norm = 1.0)
  ##
  ## Raises:
  ##   EmbeddingError: when ONNX Runtime fails (never a silent @[]); other
  ##   exceptions and Defects propagate.

  let inputData = preprocessFace(imageData, x, y, w, h, stride, imgW, imgH)
  try:
    # Create input tensor [1, 3, 112, 112]
    let inputTensor = createTensor(
      cast[ptr float32](unsafeAddr inputData[0]),
      [1'i64, 3'i64, 112'i64, 112'i64]
    )

    # Model input: "data" shape [1, 3, 112, 112]; output: "fc1" shape [1, 512]
    let outputs = embedder.session.run(
      [inputTensor],
      ["data"],
      ["fc1"]
    )

    if outputs.len != 1:
      raise newException(OrtError, "expected 1 output, got " & $outputs.len)

    result = newSeq[float32](embedder.embeddingDim)
    let outputData = getTensorData[float32](outputs[0])
    for i in 0 ..< embedder.embeddingDim:
      result[i] = outputData[i]

    # L2 normalization (ensure unit length)
    var norm: float32 = 0.0f
    for val in result:
      norm += val * val
    norm = sqrt(norm)

    if norm > 1e-6:  # Avoid division by zero
      for i in 0 ..< result.len:
        result[i] = result[i] / norm
  except OrtError as e:
    raise newException(EmbeddingError,
      "ArcFace inference failed on " & $embedder.backend & ": " & e.msg)

proc realEmbedSession*(modelPath: string, backend: GpuBackend): FaceEmbedder =
  ## EmbedSessionFactory used in production
  initEmbedder(modelPath, backend)

proc realEmbedRun*(e: FaceEmbedder, view: BgrView, box: FaceRect): seq[float32] =
  ## EmbedRunFn used in production; raises EmbeddingError on ORT errors
  if view.data == nil: return @[]
  extractEmbedding(e, view.data, box.x, box.y, box.width, box.height,
                   view.stride, view.width, view.height)

proc cosineSimilarity*(a, b: seq[float32]): float =
  ## Compute cosine similarity between two embeddings
  ##
  ## Args:
  ##   a, b: Normalized embedding vectors (L2 norm = 1.0)
  ##
  ## Returns:
  ##   Similarity in range [-1, 1]
  ##   1.0 = identical, 0.0 = orthogonal, -1.0 = opposite
  ##   Per research: similarity > 0.7 indicates same person

  if a.len == 0 or b.len == 0 or a.len != b.len:
    return 0.0

  # Dot product of normalized vectors = cosine similarity
  var dotProduct: float = 0.0
  for i in 0 ..< a.len:
    dotProduct += a[i].float * b[i].float

  # Clamp to [-1, 1] range (handle floating point errors)
  result = max(-1.0, min(1.0, dotProduct))
