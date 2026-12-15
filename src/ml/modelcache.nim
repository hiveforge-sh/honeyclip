## Model cache: pinned URL + SHA-256 download-on-first-use (D-05, D-06, D-20).
##
## YuNet is fetched on first use. ArcFace (261 MB) is NEVER downloaded unless
## the caller passes allowDownload=true in response to an explicit user request.
## This module never logs or quits; errors are returned so the caller can fall
## back and say why. File names come only from ModelSpec consts.
import std/[os, strutils, httpclient, sysrand, times]
import checksums/sha2
import ../http_client

type
  ModelSpec* = object
    name*: string
    url*: string
    sha256*: string   ## lower-hex
    size*: int64
    envOverride*: string

  DownloadFn* = proc(url, dest: string): bool

  EnsureResult* = tuple[ok: bool, path: string, err: string, downloaded: bool]

const
  YuNetSpec* = ModelSpec(
    name: "face_detection_yunet_2026may.onnx",
    size: 229738,
    url: "https://github.com/opencv/opencv_zoo/raw/48b10fa505aeb51fbd127fc60a5c660040e823b7/models/face_detection_yunet/face_detection_yunet_2026may.onnx",
    sha256: "ebafce4e3c118d6554634be5c27ab333b4c047a9a8c3faf1d7cf93101c22f0f0",
    envOverride: "HONEYCLIP_FACE_MODEL")
  ArcFaceSpec* = ModelSpec(
    name: "arcfaceresnet100-8.onnx",
    size: 261036388,
    url: "https://github.com/onnx/models/raw/c5cae0f1942c8d7727372c7b1f6b485aa39e4421/validated/vision/body_analysis/arcface/model/arcfaceresnet100-8.onnx",
    sha256: "f3a6bc281e72f88862f5748b53be3d76b3b48f8f1ab1f4a537941bdc4e1b01da",
    envOverride: "HONEYCLIP_ARCFACE_MODEL")

var lastModelDownloadError*: string

proc realModelDownload*(url, dest: string): bool =
  ## Streams to disk; large models never go through memory.
  lastModelDownloadError = ""
  let c = newHttpClient(timeout = 600_000)
  try:
    c.downloadFile(url, dest)
    return true
  except CatchableError as e:
    lastModelDownloadError = e.msg
    return false
  finally:
    c.close()

proc modelsDir*(): string =
  result = getEnv("HONEYCLIP_MODELS_DIR")
  if result != "": return
  when defined(windows):
    let base = getEnv("LOCALAPPDATA")
    result = (if base != "": base else: getHomeDir() / "AppData" / "Local") / "honeyclip" / "models"
  else:
    let xdg = getEnv("XDG_DATA_HOME")
    let base = if xdg != "": xdg else: getHomeDir() / ".local" / "share"
    result = base / "honeyclip" / "models"

proc modelUrl*(spec: ModelSpec): string =
  let o = getEnv("HONEYCLIP_MODELS_URL")
  if o == "": return spec.url
  if not isAllowedBaseUrl(o):
    raise newException(ValueError, "HONEYCLIP_MODELS_URL is not allowed (https, or http to loopback only): " & o)
  var base = o
  while base.endsWith("/"): base.setLen(base.len - 1)
  base & "/" & spec.name

proc sha256File*(path: string): string =
  ## Streaming, 1 MiB buffer, lower-hex.
  var ctx = initSha_256()
  var f: File
  if not open(f, path, fmRead):
    raise newException(IOError, "cannot open " & path)
  try:
    var buf = newSeq[char](1 shl 20)
    while true:
      let n = f.readBuffer(addr buf[0], buf.len)
      if n <= 0: break
      ctx.update(buf.toOpenArray(0, n - 1))
  finally:
    close(f)
  ($ctx.digest()).toLowerAscii

proc uniqueTag(): string =
  ## 16 hex chars from the OS RNG (falls back to the clock).
  var b: array[8, byte]
  if urandom(b):
    for x in b: result.add toHex(x.int, 2).toLowerAscii
  else:
    result = toHex(getTime().toUnixFloat.int64 xor int64(getCurrentProcessId()))

proc matches(path: string, spec: ModelSpec): bool =
  try:
    getFileSize(path) == spec.size and sha256File(path) == spec.sha256
  except CatchableError:
    false

proc ensureModel*(spec: ModelSpec, allowDownload: bool = true,
                  download: DownloadFn = realModelDownload): EnsureResult =
  # 1. explicit file override: trusted, no hash check by design
  if spec.envOverride != "":
    let p = getEnv(spec.envOverride)
    if p != "":
      if fileExists(p): return (true, absolutePath(p), "", false)
      return (false, "", spec.envOverride & " points to a missing file: " & p, false)
  let dir = modelsDir()
  let dest = dir / spec.name
  # Unique per process and attempt: concurrent first-use runs must never
  # delete or overwrite each other's partial download.
  let part = dest & "." & $getCurrentProcessId() & "." & uniqueTag() & ".part"
  # 2. cache hit
  if fileExists(dest):
    if matches(dest, spec): return (true, dest, "", false)
    try: removeFile(dest) except CatchableError: discard
  # 3.
  if not allowDownload:
    return (false, "", spec.name & " is not in the model cache (" & dir &
            "); download it or set " & spec.envOverride, false)
  try:
    createDir(dir)
    lastModelDownloadError = ""
    if not download(modelUrl(spec), part):
      if fileExists(part): removeFile(part)
      let why = if lastModelDownloadError != "": ": " & lastModelDownloadError else: ""
      return (false, "", "download failed for " & spec.name & why, false)
    if not fileExists(part) or not matches(part, spec):
      if fileExists(part): removeFile(part)
      return (false, "", "checksum mismatch for " & spec.name & "; the download was discarded", false)
    try:
      moveFile(part, dest)  # replaces dest atomically on the same volume
    except CatchableError:
      # Another process installed it meanwhile (and may hold it open):
      # use theirs when it verifies, else report the original error.
      if fileExists(dest) and matches(dest, spec):
        try: removeFile(part) except CatchableError: discard
      else:
        raise
  except CatchableError as e:
    try:
      if fileExists(part): removeFile(part)
    except CatchableError: discard
    return (false, "", e.msg, false)
  (true, dest, "", true)
