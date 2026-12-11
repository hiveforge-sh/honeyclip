import std/[unittest, os]
import ../../src/social/filelock
import ../../src/social/transfer

let p = getTempDir() / "honeyclip_t_filelock.lock"

suite "filelock":
  setup: releaseLock(p)
  teardown: releaseLock(p)
  test "exclusive":
    check acquireLock(p, 60, 0)
    check not acquireLock(p, 60, 0)
    releaseLock(p)
    check acquireLock(p, 60, 0)
  test "stale lock broken":
    createDir(p)
    writeFile(p / "owner", "1000 1")
    check acquireLock(p, 60, 0)
  test "wait uses injected sleep":
    check acquireLock(p, 3600, 0)
    var calls = 0
    let sl: SleepFn = proc(ms: int) = inc calls
    check not acquireLock(p, 3600, 300, sl)
    check calls == 3
  test "release missing":
    releaseLock(p)
    releaseLock(p)
