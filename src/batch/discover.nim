import std/[os, strutils, algorithm]
import ../exportkinds

const VideoExtensions* = [".mp4", ".mov", ".avi", ".mkv", ".webm", ".flv", ".wmv", ".m4v", ".ts"]

proc findVideoFiles*(inputPath: string): seq[string] =
  ## Find all video files - if path is a file, return it; if directory, scan recursively
  if not fileExists(inputPath) and not dirExists(inputPath):
    raise newException(IOError, "Path does not exist: " & inputPath)

  # If it's a file, return it directly
  if fileExists(inputPath):
    return @[inputPath]

  # It's a directory - walk recursively
  result = @[]
  for file in walkDirRec(inputPath, yieldFilter = {pcFile}):
    let ext = splitFile(file).ext.toLowerAscii()
    if ext in VideoExtensions:
      result.add(file)

  # Sort for deterministic ordering
  result.sort()

proc generateOutputPath*(inputPath: string, inputRoot: string, outputDir: string, suffix: string, ext: string): string =
  ## Generate output path preserving directory structure
  ## - inputPath: full path to input file
  ## - inputRoot: root directory of input (for preserving structure)
  ## - outputDir: output directory (empty = same as input)
  ## - suffix: suffix to append before extension (e.g., "_edited")
  ## - ext: new extension (empty = keep original)

  let (dir, name, origExt) = splitFile(inputPath)

  # Determine the final extension
  let finalExt = if ext != "": ext else: origExt

  # Determine the base output directory
  if outputDir == "":
    # Output goes next to input file
    result = dir / (name & suffix & finalExt)
  else:
    # Recreate relative path from inputRoot under outputDir
    var relativePath = ""
    if inputRoot != "" and inputPath.startsWith(inputRoot):
      # Extract the relative portion
      relativePath = inputPath[inputRoot.len .. ^1]
      # Remove leading path separator if present
      if relativePath.startsWith($DirSep) or relativePath.startsWith("/"):
        relativePath = relativePath[1 .. ^1]
    else:
      # No common root - just use filename
      relativePath = extractFilename(inputPath)

    # Build output path preserving directory structure
    let (relDir, relName, _) = splitFile(relativePath)
    let outDir = if relDir != "": outputDir / relDir else: outputDir
    result = outDir / (relName & suffix & finalExt)

proc plannedOutput*(input, inputRoot, outputDir, suffix, outputFormat: string): string =
  ## The single source of truth for where an input's output goes.
  generateOutputPath(input, inputRoot, outputDir, suffix, outputExtFor(outputFormat))

proc normKey(p: string): string =
  result = normalizedPath(absolutePath(p))
  when defined(windows):
    result = result.toLowerAscii()

proc isBrandTempName(path: string): bool =
  ## Matches `<stem>.brand<digits><ext>` and `<stem>.brandbak<ext>`.
  let name = splitFile(path).name
  let i = name.rfind(".brand")
  if i < 0: return false
  let rest = name[i + 6 .. ^1]
  if rest == "bak": return true
  if rest.len == 0: return false
  for c in rest:
    if c notin Digits: return false
  true

proc filterBatchInputs*(files: seq[string], inputRoot, outputDir, suffix,
    outputFormat: string): seq[string] =
  ## Drop outputs of other inputs (in-place runs, --resume) and crash-left
  ## brand temp files so a run never rediscovers its own products.
  var planned: seq[(string, string)] = @[]
  for f in files:
    planned.add((normKey(f), normKey(plannedOutput(f, inputRoot, outputDir, suffix, outputFormat))))
  result = @[]
  for f in files:
    if isBrandTempName(f): continue
    let k = normKey(f)
    var isOutput = false
    for (src, outp) in planned:
      if src != k and outp == k:
        isOutput = true
        break
    if not isOutput: result.add(f)
