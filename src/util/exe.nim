## Locating the external FFmpeg tools without ever running a binary from the
## current directory. On Windows both std/os.findExe and a bare command name
## given to cmd.exe or CreateProcess look in the CWD first, so running
## honeyclip inside a downloaded folder could execute a planted ffmpeg.exe.

import std/[os, strutils]

proc findExeOnPath*(exe: string): string =
  ## Like std/os.findExe, but never looks in the current directory and skips
  ## relative PATH entries such as "." or "". Returns the absolute path, or
  ## "" when not found.
  if exe.len == 0: return ""
  for entry in getEnv("PATH").split(PathSep):
    var dir = entry.strip
    when defined(windows):
      if dir.len >= 2 and dir[0] == '"' and dir[^1] == '"':
        dir = dir[1 .. ^2]
    if dir.len == 0 or not dir.isAbsolute: continue
    when defined(windows):
      for ext in ExeExts:
        let cand = dir / addFileExt(exe, ext)
        if fileExists(cand): return cand
    else:
      let cand = dir / exe
      if fileExists(cand): return cand
  return ""

proc besideApp(exe: string): string =
  ## exe in the honeyclip binary's own directory or its build/ tree.
  let appDir = getAppDir()
  for dir in [appDir, appDir / "build", appDir / "build" / "bin"]:
    for name in [exe & ".exe", exe]:
      if fileExists(dir / name): return dir / name
  ""

proc ffmpegBin*(): string =
  ## HONEYCLIP_FFMPEG override, then the in-tree build next to the honeyclip
  ## binary, then absolute PATH entries. "" when no ffmpeg can be found.
  let envBin = getEnv("HONEYCLIP_FFMPEG")
  if envBin != "": return envBin
  result = besideApp("ffmpeg")
  if result == "": result = findExeOnPath("ffmpeg")

const NoBrandFfmpegMsg* = "brand steps need ffmpeg-hc beside honeyclip " &
  "(run nimble make) or HONEYCLIP_BRAND_FFMPEG"
  ## Batch brand steps fail with this when bundledFfmpegBin() is "".

const NoCaptionBurnFfmpegMsg* = "caption burn needs ffmpeg-hc beside honeyclip " &
  "(run nimble make) or HONEYCLIP_BRAND_FFMPEG"
  ## `caption burn` fails with this when bundledFfmpegBin() is "" (IN-07).

const BrandFfmpegName* = when defined(windows): "ffmpeg-hc.exe" else: "ffmpeg-hc"
  ## The curated brand ffmpeg's file name on this OS.

proc bundledFfmpegBin*(): string =
  ## The ffmpeg for brand steps and `caption burn` only (Phase 30, D-02):
  ## HONEYCLIP_BRAND_FFMPEG, then the curated ffmpeg-hc beside the honeyclip
  ## binary, then under its build/bin. Beside the binary comes first because
  ## the MinGW DLLs ffmpeg-hc needs live there. There is no PATH fallback, so
  ## brand output never depends on whatever ffmpeg happens to be installed,
  ## and HONEYCLIP_FFMPEG is deliberately not honoured: it stays the override
  ## for every other command. "" when no ffmpeg-hc can be found.
  ## Only this OS's file name is accepted (WR-02): a cross-built
  ## ffmpeg-hc.exe beside a Linux honeyclip, or an extensionless ffmpeg-hc
  ## on Windows, is never picked.
  let envBin = getEnv("HONEYCLIP_BRAND_FFMPEG")
  if envBin != "": return envBin
  let appDir = getAppDir()
  for dir in [appDir, appDir / "build" / "bin"]:
    if fileExists(dir / BrandFfmpegName): return dir / BrandFfmpegName
  ""

proc ffprobeBin*(): string =
  ## The ffprobe that belongs to ffmpegBin() when one sits beside it, then
  ## the same lookup order as ffmpegBin. "" when none can be found.
  let ff = ffmpegBin()
  if ff != "":
    let (dir, _, ext) = ff.splitFile
    if fileExists(dir / ("ffprobe" & ext)): return dir / ("ffprobe" & ext)
  result = besideApp("ffprobe")
  if result == "": result = findExeOnPath("ffprobe")

proc ffmpegCmd*(): string =
  ## ffmpegBin() quoted for the start of a shell command string. When no
  ## ffmpeg exists the command fails cleanly instead of falling back to a
  ## bare `ffmpeg`, which the shell would resolve from the CWD.
  quoteShell(ffmpegBin())

proc ffprobeCmd*(): string =
  quoteShell(ffprobeBin())
