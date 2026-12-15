## YuNet face detector on ONNX Runtime. One session, one reusable input
## buffer. Never logs: callers report backend decisions.

import ./onnx
import ./gpu_runtime
import ./facedetect
import ./yunet_decode

type
  YuNetDetector* = object
    session: OrtSession
    input: seq[float32]   ## reused across frames (tensor references it)
    backend*: GpuBackend

proc newYuNetDetector*(env: OrtEnv, modelPath: string,
                       backend: GpuBackend): YuNetDetector =
  ## Raises OrtProviderError when the requested accelerator cannot be appended.
  result.session = loadModelWithProviders(env, modelPath, backend)
  result.backend = backend

proc inputBufferAddr*(d: YuNetDetector): pointer =
  ## Test-only: address of the reused input buffer (nil before first detect).
  if d.input.len == 0: nil else: unsafeAddr d.input[0]

proc detect*(d: var YuNetDetector, image: ptr uint8,
             width, height, stride: int): seq[FaceRect] =
  if width <= 0 or height <= 0 or image == nil: return @[]
  let (padW, padH) = preprocessBgr(image, width, height, stride, d.input)
  let t = createTensor(addr d.input[0], [1'i64, 3, int64(padH), int64(padW)])
  let outs = run(d.session, [t], [YuNetInputName], YuNetOutputNames)
  var counts = newSeq[int](min(outs.len, 9))
  for i in 0 ..< counts.len: counts[i] = tensorElementCount(outs[i])
  let bad = yunetCountMismatch(counts, padW, padH)
  if bad.len > 0:
    raise newException(OrtError, bad)  # caller falls back (never reads OOB)
  var cls, obj, bbox: array[3, ptr UncheckedArray[float32]]
  for i in 0 .. 2:
    cls[i] = getTensorData[float32](outs[i])
    obj[i] = getTensorData[float32](outs[3 + i])
    bbox[i] = getTensorData[float32](outs[6 + i])
  result = decodeYuNet(cls, obj, bbox, padW, padH, width, height)
