## bundledFfmpegBin (Phase 30 D-02): brand steps and `caption burn` use the
## curated ffmpeg-hc only, never PATH or HONEYCLIP_FFMPEG, and ffmpegBin()
## never picks ffmpeg-hc up.
import std/[unittest, os, strutils]
import util/exe

const HcName = when defined(windows): "ffmpeg-hc.exe" else: "ffmpeg-hc"
const OtherHcName = when defined(windows): "ffmpeg-hc" else: "ffmpeg-hc.exe"
const FfName = when defined(windows): "ffmpeg.exe" else: "ffmpeg"

let appDir = getAppDir()
let besidePath = appDir / HcName
let buildBinDir = appDir / "build" / "bin"
let buildBinPath = buildBinDir / HcName
let pathDir = getTempDir() / "honeyclip t_brandffmpeg path"

var savedBrand, savedFf, savedPath: string

# IN-06: this test writes fakes beside its own binary. Built anywhere but
# tests/batch (say -o: into the repo root) it would sit beside the real
# ffmpeg-hc and the FFmpeg build tree, so refuse to run there.
if appDir.lastPathPart != "batch" or appDir.parentDir.lastPathPart != "tests":
  quit "t_brandffmpeg must be built into tests/batch (it is in " & appDir & ")", 1

proc isEmptyDir(d: string): bool =
  for _ in walkDir(d): return false
  true

proc removeFakes() =
  ## Deletes only the files this test creates, then build/bin and build only
  ## when they are left empty, never a whole tree.
  for p in [besidePath, buildBinPath, appDir / OtherHcName, buildBinDir / OtherHcName]:
    if fileExists(p): removeFile(p)
  for d in [buildBinDir, appDir / "build"]:
    if dirExists(d) and isEmptyDir(d): removeDir(d)

suite "bundledFfmpegBin (D-02)":
  setup:
    savedBrand = getEnv("HONEYCLIP_BRAND_FFMPEG")
    savedFf = getEnv("HONEYCLIP_FFMPEG")
    savedPath = getEnv("PATH")
    delEnv("HONEYCLIP_BRAND_FFMPEG")
    delEnv("HONEYCLIP_FFMPEG")
    removeFakes()
  teardown:
    removeFakes()
    if savedBrand != "": putEnv("HONEYCLIP_BRAND_FFMPEG", savedBrand)
    else: delEnv("HONEYCLIP_BRAND_FFMPEG")
    if savedFf != "": putEnv("HONEYCLIP_FFMPEG", savedFf)
    else: delEnv("HONEYCLIP_FFMPEG")
    putEnv("PATH", savedPath)

  test "HONEYCLIP_BRAND_FFMPEG is returned as is":
    putEnv("HONEYCLIP_BRAND_FFMPEG", "C:/ref/ffmpeg full.exe")
    check bundledFfmpegBin() == "C:/ref/ffmpeg full.exe"
    writeFile(besidePath, "x")
    check bundledFfmpegBin() == "C:/ref/ffmpeg full.exe"

  test "ffmpeg-hc beside the binary":
    writeFile(besidePath, "x")
    check bundledFfmpegBin() == besidePath

  test "ffmpeg-hc under build/bin":
    createDir(buildBinDir)
    writeFile(buildBinPath, "x")
    check bundledFfmpegBin() == buildBinPath

  test "beside the binary wins over build/bin (DLLs live beside the exe)":
    createDir(buildBinDir)
    writeFile(buildBinPath, "x")
    writeFile(besidePath, "x")
    check bundledFfmpegBin() == besidePath

  test "only this OS's file name (WR-02)":
    check BrandFfmpegName == HcName
    # The other OS's binary (a cross-built .exe on Linux, an extensionless
    # file on Windows) is never returned, beside the binary or in build/bin.
    writeFile(appDir / OtherHcName, "x")
    createDir(buildBinDir)
    writeFile(buildBinDir / OtherHcName, "x")
    check bundledFfmpegBin() == ""
    writeFile(buildBinPath, "x")
    check bundledFfmpegBin() == buildBinPath
    writeFile(besidePath, "x")
    check bundledFfmpegBin() == besidePath

  test "never PATH, never HONEYCLIP_FFMPEG":
    createDir(pathDir)
    writeFile(pathDir / FfName, "x")
    writeFile(pathDir / HcName, "x")
    putEnv("PATH", pathDir & $PathSep & savedPath)
    putEnv("HONEYCLIP_FFMPEG", pathDir / FfName)
    check bundledFfmpegBin() == ""
    removeDir(pathDir)

  test "ffmpegBin() never returns ffmpeg-hc":
    writeFile(besidePath, "x")
    createDir(buildBinDir)
    writeFile(buildBinPath, "x")
    let ff = ffmpegBin()
    check "ffmpeg-hc" notin ff.extractFilename
    putEnv("HONEYCLIP_BRAND_FFMPEG", "C:/ref/ffmpeg.exe")
    check ffmpegBin() == ff   # the brand override does not leak into ffmpegBin
