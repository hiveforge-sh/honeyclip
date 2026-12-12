## Cross-platform exclusive lock: an atomically created directory with an
## `owner` file holding "<unix time> <pid> <nonce>" (no secrets).
##
## A lock is stale when the process that holds it is gone, or (as a backstop)
## when it is older than `staleSec`. A stale lock is broken by renaming it to a
## unique name first and checking that the renamed lock is the one judged
## stale, so two processes breaking it at once cannot both win. `releaseLock`
## only removes a lock whose owner nonce is still this process's.

import std/[os, times, strutils, sysrand, tables]
import transfer
when defined(windows):
  import std/winlean
else:
  import std/posix

type
  LockOwner* = object
    time*: int64     ## unix time the lock was taken (dir mtime if unknown)
    pid*: int        ## 0 when unknown
    nonce*: string
    raw*: string

var held: Table[string, string]   ## lockPath -> nonce of locks this process holds

proc newNonce(): string =
  for c in urandom(8): result.add toHex(int(c), 2).toLowerAscii()

proc readOwner*(lockPath: string): LockOwner =
  try:
    result.raw = readFile(lockPath / "owner")
    let parts = result.raw.strip().splitWhitespace()
    if parts.len > 0: result.time = parseBiggestInt(parts[0])
    if parts.len > 1: result.pid = parseInt(parts[1])
    if parts.len > 2: result.nonce = parts[2]
  except CatchableError:
    discard
  if result.time == 0:
    try:
      result.time = getLastModificationTime(lockPath).toUnix
    except CatchableError:
      result.time = 0

proc pidAlive*(pid: int): bool =
  ## True when the process may still be running (unknown counts as alive).
  if pid <= 0: return true
  if pid == getCurrentProcessId(): return true
  when defined(windows):
    const processQueryLimitedInformation = 0x1000'i32
    let h = openProcess(processQueryLimitedInformation, 0, DWORD(pid))
    if h == 0:
      return getLastError() == ERROR_ACCESS_DENIED
    var code: int32
    let ok = getExitCodeProcess(h, code) != 0
    discard closeHandle(h)
    result = (not ok) or code == STILL_ACTIVE
  else:
    if kill(Pid(pid), 0) == 0: return true
    result = errno == EPERM

proc isStale*(o: LockOwner, now: int64, staleSec: int): bool =
  if o.pid > 0 and not pidAlive(o.pid): return true
  now - o.time > staleSec

proc lockAgeSec*(lockPath: string, now: int64 = getTime().toUnix): int64 =
  ## Seconds since the lock was taken; -1 when there is no lock.
  if not dirExists(lockPath): return -1
  now - readOwner(lockPath).time

proc tryCreate(lockPath: string, clock: proc(): int64): bool =
  if existsOrCreateDir(lockPath): return false
  let nonce = newNonce()
  try:
    writeFile(lockPath / "owner",
              $clock() & " " & $getCurrentProcessId() & " " & nonce)
  except CatchableError:
    # An owner-less lock could never be released safely; give it up.
    try: removeDir(lockPath) except CatchableError: discard
    return false
  held[lockPath] = nonce
  true

proc breakStale(lockPath: string, seen: LockOwner) =
  ## Rename-then-verify, so only one breaker removes a given stale lock.
  let grave = lockPath & ".stale-" & newNonce()
  try:
    moveDir(lockPath, grave)
  except CatchableError:
    return                           # someone else moved or released it
  if readOwner(grave).raw != seen.raw:
    # The lock was re-taken between our check and the rename: put it back.
    try:
      moveDir(grave, lockPath)
      return
    except CatchableError:
      discard
  try: removeDir(grave) except CatchableError: discard

proc acquireLock*(lockPath: string, staleSec: int, waitMs: int = 0,
                  sleepFn: SleepFn = defaultSleep,
                  nowFn: proc(): int64 = nil): bool =
  let clock = if nowFn == nil: (proc(): int64 = getTime().toUnix) else: nowFn
  var waited = 0
  while true:
    if tryCreate(lockPath, clock): return true
    if dirExists(lockPath):
      let o = readOwner(lockPath)
      if isStale(o, clock(), staleSec):
        breakStale(lockPath, o)
        if tryCreate(lockPath, clock): return true
    if waited >= waitMs: return false
    sleepFn(100)
    waited += 100

proc releaseLock*(lockPath: string) =
  ## Removes the lock only if this process still owns it.
  let mine = held.getOrDefault(lockPath, "")
  held.del(lockPath)
  if mine == "": return
  if readOwner(lockPath).nonce != mine: return   # broken and re-taken
  try:
    removeDir(lockPath)
  except CatchableError:
    discard
