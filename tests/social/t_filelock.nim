import std/[unittest, os, times, strutils]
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
  test "fresh lock of a dead process is broken (WR-05)":
    createDir(p)
    # Fresh timestamp, but a pid that cannot be running.
    writeFile(p / "owner", $(getTime().toUnix) & " 2147483600 deadbeef")
    check not pidAlive(2147483600)
    check acquireLock(p, 3600, 0)
    check readOwner(p).pid == getCurrentProcessId()
  test "fresh lock of a live process is kept":
    createDir(p)
    writeFile(p / "owner", $(getTime().toUnix) & " " & $getCurrentProcessId() & " other")
    check not acquireLock(p, 3600, 0)
    removeDir(p)
  test "release only removes a lock this process owns (WR-04)":
    check acquireLock(p, 60, 0)
    # Simulate the lock being broken and re-taken by another process.
    writeFile(p / "owner", $(getTime().toUnix) & " " & $getCurrentProcessId() & " someoneelse")
    releaseLock(p)
    check dirExists(p)
    removeDir(p)
  test "release of a lock never acquired is a no-op":
    createDir(p)
    writeFile(p / "owner", $(getTime().toUnix) & " 1 x")
    releaseLock(p)
    check dirExists(p)
    removeDir(p)
  test "breaking a stale lock leaves no renamed copies":
    createDir(p)
    writeFile(p / "owner", "1000 2147483600 old")
    check acquireLock(p, 60, 0)
    var graves = 0
    for k, f in walkDir(parentDir(p)):
      if extractFilename(f).startsWith(extractFilename(p) & ".stale-"): inc graves
    check graves == 0
  test "owner records time, pid and a nonce":
    check acquireLock(p, 60, 0)
    let o = readOwner(p)
    check o.pid == getCurrentProcessId()
    check o.nonce.len == 16
    check lockAgeSec(p) >= 0
    releaseLock(p)
    check lockAgeSec(p) == -1
