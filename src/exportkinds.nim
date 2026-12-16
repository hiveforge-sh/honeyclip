## Shared table of export kinds and their output extensions.
## Used by the editor (setOutput) and by batch so they cannot drift.
import std/strutils

const NleKinds* = [("premiere", ".xml"), ("resolve-fcp7", ".xml"),
    ("final-cut-pro", ".fcpxml"), ("resolve", ".fcpxml"), ("shotcut", ".mlt"),
    ("kdenlive", ".kdenlive"), ("v1", ".v1"), ("v2", ".v2"), ("v3", ".v3")]

const VideoContainers* = ["mp4", "mov", "mkv", "avi", "m4v", "webm", "ts"]

const MultiFileKinds* = ["clip-sequence"]

proc nleKindOf*(fmt: string): string =
  ## Lowercased kind with any ":name=..." suffix removed.
  let s = fmt.strip().toLowerAscii()
  let i = s.find(':')
  if i >= 0: s[0 ..< i] else: s

proc nleExt*(kind: string): string =
  ## Extension for an NLE kind, "" if not an NLE kind.
  let k = nleKindOf(kind)
  for (name, ext) in NleKinds:
    if name == k:
      return ext
  return ""

proc isNleKind*(fmt: string): bool =
  nleExt(fmt) != ""

proc normContainer*(fmt: string): string =
  ## Lowercased container name with any leading dots removed (".webm" -> "webm").
  fmt.strip().toLowerAscii().strip(chars = {'.'}, trailing = false)

proc isVideoContainer*(fmt: string): bool =
  normContainer(fmt) in VideoContainers

proc isMultiFileKind*(fmt: string): bool =
  nleKindOf(fmt) in MultiFileKinds

proc outputExtFor*(fmt: string): string =
  ## Unknown values give "" (rejected later by batch validation).
  if isNleKind(fmt):
    return nleExt(fmt)
  if isVideoContainer(fmt):
    return "." & normContainer(fmt)
  return ""
