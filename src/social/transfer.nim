## Protocol-neutral transfer helpers: chunk planning, retry/backoff,
## secret redaction and session-URL allow-listing.
import std/[os, strutils, uri, math, parseutils]
import ../http_client

type
  Chunk* = tuple[first, last: int64]
  SleepFn* = proc(ms: int) {.closure.}

const
  googleChunkSize* = 8 * 1024 * 1024
  tiktokChunkSize* = 16 * 1024 * 1024
  tiktokMinChunk = 5 * 1024 * 1024
  tiktokMaxChunk = 64 * 1024 * 1024
  tiktokMaxChunks = 1000
  maxBackoffMs = 30_000

proc planGoogleChunks*(size, chunkSize: int64): seq[Chunk] =
  if size <= 0: raise newException(ValueError, "cannot plan chunks for an empty file")
  if chunkSize <= 0 or chunkSize mod 262_144 != 0:
    raise newException(ValueError, "Google chunk size must be a multiple of 256 KiB")
  var pos = 0'i64
  while pos < size:
    let last = min(pos + chunkSize, size) - 1
    result.add((pos, last))
    pos = last + 1

proc planTiktokChunks*(size, chunkSize: int64): seq[Chunk] =
  if size <= 0: raise newException(ValueError, "cannot plan chunks for an empty file")
  if chunkSize < tiktokMinChunk or chunkSize > tiktokMaxChunk:
    raise newException(ValueError, "TikTok chunk size must be between 5 and 64 MiB")
  if size < tiktokMinChunk or size <= chunkSize:
    return @[(0'i64, size - 1)]
  let count = clamp(size div chunkSize, 1, tiktokMaxChunks)
  for i in 0 ..< count:
    let first = i * chunkSize
    let last = if i == count - 1: size - 1 else: first + chunkSize - 1
    result.add((first, last))

proc readChunk*(path: string, c: Chunk): string =
  let n = int(c.last - c.first + 1)
  result = newString(n)
  var f: File
  if not open(f, path, fmRead):
    raise newException(IOError, "cannot open " & path)
  try:
    f.setFilePos(c.first)
    let got = f.readBuffer(addr result[0], n)
    if got != n:
      raise newException(IOError, "short read from " & path)
  finally:
    f.close()

proc contentRange*(c: Chunk, total: int64): string =
  "bytes " & $c.first & "-" & $c.last & "/" & $total

proc retryScale*(): float =
  let s = getEnv("HONEYCLIP_RETRY_SCALE")
  if s == "": return 1.0
  var v: float
  if parseFloat(s, v) != s.len: return 1.0
  if v.isNaN or v < 0.0 or v == Inf: return 1.0
  v

proc backoffMs*(attempt, baseMs: int): int =
  let scale = retryScale()
  let raw = min(float(baseMs) * pow(2.0, float(max(attempt, 0))), float(maxBackoffMs))
  int(raw * scale)

proc defaultSleep*(ms: int) =
  let n = int(ms.float * retryScale())
  if n > 0: sleep(n)

proc isRetriableStatus*(code: int): bool =
  code in [429, 500, 502, 503, 504]

proc maskAfter(s, marker: string, stop: set[char]): string =
  ## Replace the value following every occurrence of marker (case-insensitive).
  let low = s.toLowerAscii
  let m = marker.toLowerAscii
  var i = 0
  while i < s.len:
    let j = low.find(m, i)
    if j < 0:
      result.add s[i .. ^1]
      return
    result.add s[i ..< j + m.len]
    var k = j + m.len
    while k < s.len and s[k] notin stop: inc k
    if k > j + m.len: result.add "[redacted]"
    i = k

proc redact*(msg: string, secrets: openArray[string]): string =
  result = msg
  for sec in secrets:
    if sec.len >= 4: result = result.replace(sec, "[redacted]")
  const ws = {' ', '\t', '\r', '\n', '"', '\''}
  const amp = ws + {'&', ','}
  result = maskAfter(result, "Bearer ", ws)
  result = maskAfter(result, "OAuth ", ws)
  for key in ["access_token=", "refresh_token=", "client_secret=", "code="]:
    result = maskAfter(result, key, amp)

proc isAllowedSessionUrl*(url: string, hostSuffixes: openArray[string],
                          baseOverride: string): bool =
  var u: Uri
  try:
    u = parseUri(url)
  except CatchableError:
    return false
  if u.hostname == "" or u.username != "" or u.password != "": return false
  let host = u.hostname.toLowerAscii
  if u.scheme.toLowerAscii == "https":
    for suf in hostSuffixes:
      let s = suf.toLowerAscii
      if host == s or host.endsWith("." & s): return true
  if baseOverride != "" and isAllowedBaseUrl(baseOverride):
    var b: Uri
    try:
      b = parseUri(baseOverride)
    except CatchableError:
      return false
    proc port(x: Uri): string =
      if x.port != "": x.port
      elif x.scheme.toLowerAscii == "https": "443"
      else: "80"
    return u.scheme.toLowerAscii == b.scheme.toLowerAscii and
           host == b.hostname.toLowerAscii and port(u) == port(b)
  false

proc headerValue*(headers: seq[tuple[key, val: string]], name: string): string =
  for (k, v) in headers:
    if k.toLowerAscii == name.toLowerAscii: return v

proc friendlyError*(msg: string): string =
  ## Map SSL runtime problems to one actionable line. Never suggests turning
  ## certificate verification off.
  let low = msg.toLowerAscii()
  var s = msg
  if "could not load" in low and ("libssl" in low or "libcrypto" in low):
    when defined(windows):
      s = "OpenSSL runtime not found: keep libssl-3-x64.dll and " &
          "libcrypto-3-x64.dll beside honeyclip.exe; see README \"Social posting > Requirements\""
    else:
      s = "OpenSSL runtime not found: install OpenSSL 3 (libssl and libcrypto); " &
          "see README \"Social posting > Requirements\""
  elif "no ssl/tls ca certificates found" in low:
    when defined(windows):
      s = "CA certificate bundle not found: put cacert.pem beside honeyclip.exe " &
          "(nimble make copies one); see README \"Social posting > Requirements\""
    else:
      s = "CA certificate bundle not found: install your system's CA certificates " &
          "package; see README \"Social posting > Requirements\""
  elif "ssl support is not available" in low:
    s = "this honeyclip build has no SSL support (built without -d:ssl); rebuild with nimble make"
  s.replace("\r\n", " ").replace('\n', ' ').replace('\r', ' ')
