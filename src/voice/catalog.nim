## Piper voice catalog: parse voices.json, list, and download on request (Phase 23).
##
## Nothing downloads automatically (D-13). Files are fetched to `.part`, md5
## verified against the catalog, then moved into place.
import std/[json, os, strutils, strformat, algorithm, httpclient]
import checksums/md5
import ../http_client
import ./paths

type
  CatalogFile* = object
    path*: string
    sizeBytes*: int64
    md5*: string
  CatalogVoice* = object
    key*, langCode*, langFamily*, quality*: string
    numSpeakers*: int
    aliases*: seq[string]
    files*: seq[CatalogFile]
  DownloadFn* = proc(url, dest: string): bool

const defaultVoicesBase = "https://huggingface.co/rhasspy/piper-voices/resolve/main"

proc voicesBaseUrl*(): string =
  let o = getEnv("HONEYCLIP_VOICES_URL")
  if o == "": return defaultVoicesBase
  let u = o.strip(leading = false, chars = {'/'})
  if not isAllowedBaseUrl(u):
    raise newException(ValueError,
      "HONEYCLIP_VOICES_URL must be https (or localhost for tests)")
  u

proc parseVoicesJson*(content: string): seq[CatalogVoice] =
  var root: JsonNode
  try:
    root = parseJson(content)
  except CatchableError as e:
    raise newException(ValueError, "invalid voices.json: " & e.msg)
  if root.kind != JObject:
    raise newException(ValueError, "invalid voices.json: expected an object")
  for k, v in root.pairs:
    if v.kind != JObject: continue
    let key = v{"key"}.getStr(k)
    if not isSafeVoiceName(key): continue
    var cv = CatalogVoice(key: key,
      langCode: v{"language"}{"code"}.getStr(""),
      langFamily: v{"language"}{"family"}.getStr(""),
      quality: v{"quality"}.getStr(""),
      numSpeakers: v{"num_speakers"}.getInt(1))
    if v{"aliases"} != nil and v{"aliases"}.kind == JArray:
      for a in v{"aliases"}: cv.aliases.add a.getStr
    if v{"files"} != nil and v{"files"}.kind == JObject:
      for p, f in v{"files"}.pairs:
        if p.endsWith(".onnx") or p.endsWith(".onnx.json"):
          cv.files.add CatalogFile(path: p, sizeBytes: f{"size_bytes"}.getBiggestInt(0),
                                   md5: f{"md5_digest"}.getStr(""))
    result.add cv
  result.sort(proc(a, b: CatalogVoice): int = cmp(a.key, b.key))

proc findCatalogVoice*(voices: seq[CatalogVoice]; name: string): int =
  if not isSafeVoiceName(name): return -1
  for i, v in voices:
    if v.key == name: return i
  for i, v in voices:
    if name in v.aliases: return i
  -1

proc voiceDownloadSize*(v: CatalogVoice): int64 =
  for f in v.files: result += f.sizeBytes

proc formatSize*(bytes: int64): string =
  const units = ["B", "KiB", "MiB", "GiB"]
  var x = float(bytes)
  var i = 0
  while x >= 1024.0 and i < units.high:
    x /= 1024.0
    inc i
  if i == 0: $bytes & " B" else: formatFloat(x, ffDecimal, 1) & " " & units[i]

proc fetchCatalog*(http: HttpClientLike): tuple[ok: bool, voices: seq[CatalogVoice], err: string] =
  try:
    let url = voicesBaseUrl() & "/voices.json"
    let (code, body) = http.get(url)
    if code notin 200 .. 299:
      return (false, @[], "voice catalog returned HTTP " & $code)
    return (true, parseVoicesJson(body), "")
  except CatchableError as e:
    return (false, @[], e.msg)

proc md5File*(path: string): string =
  $toMD5(readFile(path))

var lastDownloadError* = ""  ## reason for the most recent realDownload failure (WR-06)

proc realDownload*(url, dest: string): bool =
  ## Streams to disk; the 60+ MB model never goes through HttpClientLike.
  lastDownloadError = ""
  let c = newHttpClient(timeout = 600_000)
  try:
    c.downloadFile(url, dest)
    return true
  except CatchableError as e:
    lastDownloadError = e.msg
    return false
  finally:
    c.close()

proc downloadVoice*(v: CatalogVoice; dir: string; download: DownloadFn): tuple[ok: bool, err: string] =
  var jsonFiles, onnxFiles: seq[CatalogFile]
  for f in v.files:
    if f.path.endsWith(".onnx.json"): jsonFiles.add f
    elif f.path.endsWith(".onnx"): onnxFiles.add f
  if jsonFiles.len == 0 or onnxFiles.len == 0:
    return (false, "catalog entry for " & v.key & " has no model files")
  let ordered = jsonFiles & onnxFiles  # json first, onnx last
  for f in ordered:
    if '?' in f.path or '#' in f.path:
      return (false, "catalog path is not allowed: " & extractFilename(f.path))
    let base = extractFilename(f.path)
    if not isSafeVoiceName(base):
      return (false, "catalog file name is not allowed: " & base)
    # WR-06: every URL path segment must be a plain name (no "..", "%2e", "\\").
    for seg in f.path.split('/'):
      if not isSafeVoiceName(seg):
        return (false, "catalog path is not allowed: " & base)
    if f.md5 == "":
      return (false, "catalog has no checksum for " & base & "; refusing to install an unverified download")
  try:
    createDir(dir)
    for f in ordered:
      let base = extractFilename(f.path)
      let dest = dir / base
      let part = dest & ".part"
      if fileExists(part): removeFile(part)
      if not download(voicesBaseUrl() & "/" & f.path, part):
        if fileExists(part): removeFile(part)
        let why = if lastDownloadError != "": ": " & lastDownloadError else: ""
        return (false, "download failed for " & base & why)
      if not fileExists(part) or md5File(part) != f.md5.toLowerAscii:
        if fileExists(part): removeFile(part)
        return (false, "checksum mismatch for " & base & "; the download was discarded")
      moveFile(part, dest)
  except CatchableError as e:
    return (false, e.msg)
  (true, "")

proc formatVoiceList*(voices: seq[CatalogVoice]; installed: seq[string]; langPrefix: string): string =
  result = "Piper voices (installed voices are marked; download with --download-voice NAME):\n"
  var seen: seq[string]
  for v in voices:
    if langPrefix != "all" and not v.langCode.startsWith(langPrefix): continue
    seen.add v.key
    var line = &"  {v.key}  {v.quality}  {formatSize(voiceDownloadSize(v))}"
    if v.key in installed: line &= "  [installed]"
    if v.numSpeakers > 1: line &= &"  ({v.numSpeakers} speakers, speaker 0 used)"
    result &= line & "\n"
  for name in installed:
    if name notin seen:
      var inCatalog = false
      for v in voices:
        if v.key == name: inCatalog = true
      if not inCatalog: result &= &"  {name}  [installed]\n"
