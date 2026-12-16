## libfacedetection FFI wrapper
##
## Provides type-safe interface to libfacedetection CNN-based face detection.
## Uses buffer-based API with automatic cleanup.

type
  FaceRect* = object
    ## Detected face rectangle with confidence score
    x*, y*: int
    width*, height*: int
    confidence*: float  # 0.0-1.0
    angle*: int  # Rotation angle in degrees

const DetectHeight* = 480
  ## Height of the face-detection frame: faces() scales the source with
  ## `scale=-1:DetectHeight` (defaultFaceParams.targetHeight), so every
  ## FaceDetection box is in that frame; reframe converts from it. Single
  ## source for both sides.

# Stub implementation for builds without libfacedetection (no -d:enable_ml).
# Windows links the MinGW-built libfacedetection since Phase 26.
when not defined(enable_ml):
  proc facedetect_cnn(result_buffer: ptr cint, rgb_image_data: ptr uint8,
                      width, height, step: cint): ptr cint =
    # Return 0 faces detected: libfacedetection is not linked in this build
    if result_buffer != nil:
      result_buffer[] = 0
    return result_buffer
else:
  # Import using mangled C++ name (library was built without extern "C")
  # Mangled name: _Z14facedetect_cnnPhS_iii
  # The C function returns a pointer to the buffer (int count, then packed
  # int16 records), not a face count.
  proc facedetect_cnn(result_buffer: ptr cint, rgb_image_data: ptr uint8,
                      width, height, step: cint): ptr cint
      {.importc: "_Z14facedetect_cnnPhS_iii", cdecl.}

const
  DETECT_BUFFER_SIZE = 0x20000  # libfacedetection requires exactly 0x20000 bytes

proc parseResults(buffer: ptr cint): seq[FaceRect] =
  ## Parse the raw detection buffer into FaceRect sequence.
  ## Layout (libfacedetection v3.0): int32 count, then per face 142 int16:
  ## [score*score*100, x, y, w, h, 10 landmark values, ...]
  result = @[]

  if buffer == nil:
    return

  let count = min(buffer[].int, 256)
  if count <= 0:
    return

  let faces = cast[ptr UncheckedArray[int16]](cast[uint](buffer) + 4)
  for i in 0 ..< count:
    let o = i * 142
    let confidence = min(max(faces[o].float / 100.0, 0.0), 1.0)
    result.add(FaceRect(
      x: faces[o + 1].int, y: faces[o + 2].int,
      width: faces[o + 3].int, height: faces[o + 4].int,
      confidence: confidence,
      angle: 0
    ))

proc detect*(image: ptr uint8, width, height, step: int): seq[FaceRect] =
  ## Detect faces in BGR image data
  ## Returns sequence of detected face rectangles with confidence scores
  ##
  ## Args:
  ##   image: Pointer to BGR image data (not RGB!)
  ##   width: Image width in pixels
  ##   height: Image height in pixels
  ##   step: Row stride in bytes (usually width * 3 for BGR)
  ##
  ## Returns:
  ##   Sequence of FaceRect objects, sorted by confidence (highest first)

  # Allocate detection result buffer
  let buffer = cast[ptr cint](alloc(DETECT_BUFFER_SIZE))
  defer: dealloc(buffer)

  # Run CNN detection
  let res = facedetect_cnn(buffer, image, width.cint, height.cint, step.cint)

  if res == nil or res[].int <= 0:
    return @[]

  # Parse results from buffer
  result = parseResults(buffer)

proc detect*(image: seq[uint8], width, height: int, channels: int = 3): seq[FaceRect] =
  ## Convenience wrapper for seq[uint8] image data
  ##
  ## Args:
  ##   image: BGR image data as sequence
  ##   width: Image width in pixels
  ##   height: Image height in pixels
  ##   channels: Number of channels (default 3 for BGR)
  ##
  ## Returns:
  ##   Sequence of FaceRect objects

  if image.len != width * height * channels:
    raise newException(ValueError,
      "Image buffer size mismatch: expected " & $(width * height * channels) &
      " bytes, got " & $image.len)

  # Get pointer to sequence data and call pointer-based detect
  let imagePtr = cast[ptr uint8](unsafeAddr image[0])
  return detect(imagePtr, width, height, width * channels)
