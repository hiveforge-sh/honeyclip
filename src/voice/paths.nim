## Voice name validation and installed-voice lookup (Phase 23).
import std/[os, strutils, algorithm]
import ../config

const defaultPiperVoice* = "en_US-lessac-medium"

proc isSafeVoiceName*(name: string): bool =
  ## Allowlist ^[A-Za-z0-9_.-]+$, no leading dot, no "..". (T-23-05)
  if name.len == 0 or name[0] == '.' or ".." in name: return false
  for ch in name:
    if ch notin {'A'..'Z', 'a'..'z', '0'..'9', '_', '.', '-'}: return false
  true

proc voiceFiles*(dir, name: string): tuple[onnx, json: string] =
  if not isSafeVoiceName(name):
    raise newException(ValueError, "Invalid voice name: " & name)
  (dir / name & ".onnx", dir / name & ".onnx.json")

proc isVoiceInstalled*(dir, name: string): bool =
  if not isSafeVoiceName(name): return false
  let f = voiceFiles(dir, name)
  fileExists(f.onnx) and fileExists(f.json)

proc installedVoices*(dir: string): seq[string] =
  if not dirExists(dir): return @[]
  for kind, path in walkDir(dir):
    if kind notin {pcFile, pcLinkToFile}: continue
    let fn = path.extractFilename
    if fn.endsWith(".onnx"):
      let name = fn[0 ..< fn.len - 5]
      if fileExists(path & ".json"): result.add name
  result.sort()

proc resolvePiperVoice*(cliVoice: string; pathOverride = ""): string =
  if cliVoice != "": return cliVoice
  let v = resolveVoiceoverVoice(pathOverride)
  if v != "": v else: defaultPiperVoice
