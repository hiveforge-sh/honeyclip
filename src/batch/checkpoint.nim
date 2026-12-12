import std/[json, os, times, sets, strformat, strutils]

type
  FileResult* = object
    path*: string
    error*: string      ## Empty if successful

  CheckpointState* = object
    templatePath*: string
    inputPath*: string
    totalFiles*: int
    completed*: seq[string]
    failed*: seq[FileResult]
    startTime*: float64
    lastUpdate*: float64

proc canonPath*(p: string): string =
  ## The form paths are stored in: absolute and normalised, so `vids`,
  ## `.\vids\` and `C:\...\vids` all name the same files (WR-08).
  if p.len == 0: return ""
  normalizedPath(absolutePath(p))

proc pathKey*(p: string): string =
  ## Comparison key for stored paths (case-insensitive on Windows).
  result = canonPath(p)
  when defined(windows):
    result = result.toLowerAscii()

proc samePathKey*(a, b: string): bool = pathKey(a) == pathKey(b)

proc checkpointPath*(inputPath: string): string =
  ## A directory run keeps `.honeyclip-batch.json` inside the directory. A
  ## single-file run keeps `.honeyclip-batch.<file name>.json` beside the
  ## file, so it never overwrites the directory run's checkpoint (WR-08).
  if fileExists(inputPath):
    result = parentDir(inputPath) / (".honeyclip-batch." & extractFilename(inputPath) & ".json")
  else:
    result = inputPath / ".honeyclip-batch.json"

proc newCheckpoint*(templatePath, inputPath: string, totalFiles: int): CheckpointState =
  ## Creates new checkpoint with current epochTime() as startTime
  result = CheckpointState(
    templatePath: canonPath(templatePath),
    inputPath: canonPath(inputPath),
    totalFiles: totalFiles,
    completed: @[],
    failed: @[],
    startTime: epochTime(),
    lastUpdate: epochTime()
  )

proc saveCheckpoint*(state: CheckpointState, path: string) =
  ## Atomic save: write to temp file, then rename
  let tempPath = path & ".tmp"
  let jsonData = pretty(%state)
  writeFile(tempPath, jsonData)

  # Windows may fail on atomic rename if target exists
  # Try moveFile, if it fails, remove target and retry
  try:
    moveFile(tempPath, path)
  except OSError:
    # Remove existing file and retry
    if fileExists(path):
      removeFile(path)
    moveFile(tempPath, path)

proc loadCheckpoint*(path: string): CheckpointState =
  ## Parse JSON file into CheckpointState
  if not fileExists(path):
    raise newException(IOError, &"Checkpoint file not found: {path}")

  let jsonData = readFile(path)
  result = to(parseJson(jsonData), CheckpointState)

proc hasCheckpoint*(inputPath: string): bool =
  ## Returns true if checkpoint file exists at expected location
  let cpPath = checkpointPath(inputPath)
  result = fileExists(cpPath)

proc tryLoadCheckpoint*(path: string, state: var CheckpointState): bool =
  ## Safe load: false when missing or corrupt (state is left untouched).
  if not fileExists(path):
    return false
  try:
    state = loadCheckpoint(path)
    result = true
  except CatchableError:
    result = false

proc clearFailure*(state: var CheckpointState, filePath: string) =
  ## Remove all failure entries for filePath (compared by pathKey).
  let k = pathKey(filePath)
  var kept: seq[FileResult] = @[]
  for fr in state.failed:
    if pathKey(fr.path) != k:
      kept.add(fr)
  state.failed = kept

proc dropCompleted(state: var CheckpointState, filePath: string) =
  let k = pathKey(filePath)
  var kept: seq[string] = @[]
  for c in state.completed:
    if pathKey(c) != k: kept.add(c)
  state.completed = kept

proc isCompleted*(state: CheckpointState, filePath: string): bool =
  let k = pathKey(filePath)
  for c in state.completed:
    if pathKey(c) == k: return true

proc isFailed*(state: CheckpointState, filePath: string): bool =
  let k = pathKey(filePath)
  for fr in state.failed:
    if pathKey(fr.path) == k: return true

proc markCompleted*(state: var CheckpointState, filePath: string) =
  ## Add to completed list (once, as canonPath), drop any earlier failure.
  state.clearFailure(filePath)
  if not state.isCompleted(filePath):
    state.completed.add(canonPath(filePath))
  state.lastUpdate = epochTime()

proc markFailed*(state: var CheckpointState, filePath: string, error: string) =
  ## Record a single failure for filePath, update lastUpdate
  state.clearFailure(filePath)
  state.dropCompleted(filePath)
  state.failed.add(FileResult(path: canonPath(filePath), error: error))
  state.lastUpdate = epochTime()

proc checkpointMismatch*(state: CheckpointState, templatePath, inputPath: string): string =
  ## Why a loaded checkpoint does not belong to this run, or "" when it does.
  ## A different template would keep outputs made by the old one (WR-08).
  if templatePath.len > 0 and state.templatePath.len > 0 and
      not samePathKey(state.templatePath, templatePath):
    return &"it was made with template {state.templatePath}, not {canonPath(templatePath)}"
  if inputPath.len > 0 and state.inputPath.len > 0 and
      not samePathKey(state.inputPath, inputPath):
    return &"it was made for input {state.inputPath}, not {canonPath(inputPath)}"
  ""

proc pendingFiles*(state: CheckpointState, allFiles: seq[string],
                   isDone: proc (path: string): bool {.closure.} = nil): seq[string] =
  ## Files still to process: everything not completed, plus completed files
  ## whose output is gone (isDone false). Failed files are retried (D-17).
  ## Paths are compared by pathKey, so `vids` and `.\vids\` match (WR-08).
  var done = initHashSet[string]()
  for f in state.completed:
    done.incl(pathKey(f))

  result = @[]
  for f in allFiles:
    if pathKey(f) in done and (isDone == nil or isDone(f)):
      continue
    result.add(f)

proc printSummary*(state: CheckpointState) =
  ## Print batch summary: total, completed, failed counts, elapsed time
  let elapsed = state.lastUpdate - state.startTime
  let elapsedMin = elapsed / 60.0

  echo ""
  echo &"[batch] Processing complete:"
  echo &"  Total files: {state.totalFiles}"
  echo &"  Completed: {state.completed.len}"
  echo &"  Failed: {state.failed.len}"
  echo &"  Elapsed time: {elapsedMin:.1f} minutes"

  if state.failed.len > 0:
    echo ""
    echo "[batch] Failed files:"
    for fr in state.failed:
      echo &"  - {fr.path}"
      echo &"    Error: {fr.error}"
