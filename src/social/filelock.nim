## Cross-platform exclusive lock: an atomically created directory with an
## `owner` file holding unix time and pid (no secrets). Stale locks are broken.
import std/[os, times, strutils]
import transfer

proc ownerTime(lockPath: string): int64 =
  try:
    let parts = readFile(lockPath / "owner").strip().splitWhitespace()
    if parts.len > 0: return parseBiggestInt(parts[0])
  except CatchableError:
    discard
  try:
    return getLastModificationTime(lockPath).toUnix
  except CatchableError:
    return 0

proc acquireLock*(lockPath: string, staleSec: int, waitMs: int = 0,
                  sleepFn: SleepFn = defaultSleep,
                  nowFn: proc(): int64 = nil): bool =
  let clock = if nowFn == nil: (proc(): int64 = getTime().toUnix) else: nowFn
  var waited = 0
  while true:
    if not existsOrCreateDir(lockPath):
      try:
        writeFile(lockPath / "owner", $clock() & " " & $getCurrentProcessId())
      except CatchableError:
        discard
      return true
    if clock() - ownerTime(lockPath) > staleSec:
      try:
        removeDir(lockPath)
      except CatchableError:
        discard
      if not existsOrCreateDir(lockPath):
        try:
          writeFile(lockPath / "owner", $clock() & " " & $getCurrentProcessId())
        except CatchableError:
          discard
        return true
    if waited >= waitMs: return false
    sleepFn(100)
    waited += 100

proc releaseLock*(lockPath: string) =
  try:
    removeDir(lockPath)
  except CatchableError:
    discard
