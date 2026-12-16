## The bundled default caption font (Phase 30, D-04): Liberation Sans Bold,
## SIL OFL 1.1, shipped beside the honeyclip binary by `nimble make` and in
## release builds. Pinned by sha256 so a replaced or corrupt file is never fed
## to libass. Provenance: assets/fonts/PROVENANCE.txt.

import std/[os, strutils, tables]
import checksums/sha2

const
  BundledFontName* = "LiberationSans-Bold.ttf"
  BundledFontLicenseName* = "LICENSE-LiberationFonts-OFL.txt"
  BundledFontSha256* = "788abee4c806d660e8aee46689dd8540cd4bb98da03dcc9d171ce3efd99a9173"

var verified = initTable[string, bool]()   # path -> sha256 matched (per process)

proc sha256Of(path: string): string =
  ## Streaming, 1 MiB buffer, lower-hex (same as modelcache.sha256File, which
  ## is not imported here because it pulls in httpclient).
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

proc bundledFontPathIn*(dirs: seq[string]): tuple[path, err: string] =
  ## The bundled font in the first of `dirs` that contains it, after a sha256
  ## check. ("", message) when no dir has it or the first one found differs.
  for d in dirs:
    let p = d / BundledFontName
    if not fileExists(p): continue
    var ok = verified.getOrDefault(p, false)
    if not ok:
      try:
        ok = sha256Of(p) == BundledFontSha256
      except CatchableError:
        ok = false
      if ok: verified[p] = true
    if ok: return (p, "")
    return ("", "caption font " & p & " does not match its pinned sha256 " &
                "(replaced or corrupt); reinstall honeyclip or run nimble make")
  ("", "caption font " & BundledFontName & " not found beside honeyclip (looked in " &
       dirs.join(", ") & "); reinstall honeyclip or run nimble make, or pass --font <file>")

proc bundledFontDirs*(): seq[string] =
  ## Beside the binary first, then `assets/fonts` under the binary's dir, its
  ## parent and its grandparent: the repo-root honeyclip, tests/unit and
  ## tests/batch/* binaries all reach the repo's assets/fonts. Every candidate
  ## is still sha256-checked. A copied app with no such ancestor finds only
  ## the file beside it.
  let app = getAppDir()
  result = @[app]
  var d = app
  for _ in 0 .. 2:
    let cand = d / "assets" / "fonts"
    if cand notin result: result.add cand
    let parent = d.parentDir
    if parent.len == 0 or parent == d: break
    d = parent

proc bundledFontPath*(): tuple[path, err: string] =
  bundledFontPathIn(bundledFontDirs())
