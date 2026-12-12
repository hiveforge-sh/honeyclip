import std/[unittest, strutils, os, times]
import social/[types, schedule, store, filelock, runner, queuerun]

const secret = "SECRET-Q"
const nowUnix = 1_700_000_000'i64

var publishCalls, readCalls: int
var echoed: seq[string]
var failPublish: bool

proc tmpDir(name: string): string =
  result = getTempDir() / name
  removeDir(result)
  createDir(result)

proc mkDeps(dir: string): RunnerDeps =
  publishCalls = 0; readCalls = 0; echoed = @[]; failPublish = false
  result.facts = proc(path: string): ClipFacts = ClipFacts(path: path)
  result.token = proc(p: Platform, account: string): TokenResult =
    (true, secret, "main", TokenRecord(accessToken: secret), "")
  result.accountName = proc(p: Platform, account: string): tuple[name: string, loggedIn: bool] =
    ("main", true)
  result.publish = proc(p: Platform, tok: TokenResult, path: string,
      payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
    inc publishCalls
    if failPublish:
      return UploadOutcome(ok: false, err: "boom " & secret)
    UploadOutcome(ok: true, postId: "id-" & $p, link: "https://x/" & $p)
  result.dataDir = dir
  result.now = proc(): Time = fromUnix(nowUnix)
  result.isTty = false
  result.readLineFn = proc(): string =
    inc readCalls
    "y"
  result.echoFn = proc(s: string) = echoed.add s

proc mkClip(dir, name, body: string): tuple[path, hash: string] =
  let p = dir / name
  writeFile(p, body)
  (p, sha256File(p))

proc entry(path, hash: string, dueOffset: int64, p = pTiktok,
           state = "queued", id = ""): QueueEntry =
  QueueEntry(id: id, path: absolutePath(path), fileHash: hash, account: "main",
    dueAt: toRfc3339Utc(fromUnix(nowUnix + dueOffset)), state: state,
    platform: p, payload: PostPayload(platform: p, caption: "c"))

proc joined(): string = echoed.join("\n")

suite "runQueue":
  test "posts only the due entry, reports late":
    let dir = tmpDir("qr1")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -3 * 3600, id = "due1"))
    discard enqueuePost(dir, entry(c.path, c.hash, 3600, pInstagram, id = "fut1"))
    discard enqueuePost(dir, entry(c.path, c.hash, -3600, pInstagram, "cancelled", "can1"))
    let d = mkDeps(dir)
    check runQueue(d) == 0
    check publishCalls == 1
    check "late" in joined() and "3h 0m" in joined()
    let q = loadQueue(dir)
    check q[0].state == "posted" and q[0].postId == "id-tiktok" and q[0].link == "https://x/tiktok"
    check q[1].state == "queued"
    check q[2].state == "cancelled"
    check readCalls == 0
    check not dirExists(queueLockPath(dir))
  test "hash mismatch and missing file fail without upload":
    let dir = tmpDir("qr2")
    let c = mkClip(dir, "a.mp4", "aaa")
    let m = mkClip(dir, "m.mp4", "mmm")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "chg1"))
    discard enqueuePost(dir, entry(m.path, m.hash, -10, id = "mis1"))
    writeFile(c.path, "changed")
    removeFile(m.path)
    let d = mkDeps(dir)
    check runQueue(d) == 1
    check publishCalls == 0
    let q = loadQueue(dir)
    check q[0].state == "failed" and "changed" in q[0].lastError
    check q[1].state == "failed" and "missing" in q[1].lastError
  test "publisher failure is redacted, others continue":
    let dir = tmpDir("qr3")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "f1"))
    discard enqueuePost(dir, entry(c.path, c.hash, -10, pInstagram, id = "f2"))
    let d = mkDeps(dir)
    failPublish = true
    check runQueue(d) == 1
    check publishCalls == 2
    let q = loadQueue(dir)
    check q[0].state == "failed" and q[0].attempts == 1
    check secret notin q[0].lastError
    check secret notin joined()
  test "already in post log is not re-uploaded":
    let dir = tmpDir("qr4")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "d1"))
    recordPosted(dir, LogEntry(fileHash: c.hash, path: c.path, account: "main",
      postId: "old", link: "https://old", state: "posted", platform: pTiktok))
    let d = mkDeps(dir)
    check runQueue(d) == 0
    check publishCalls == 0
    let q = loadQueue(dir)
    check q[0].state == "posted" and q[0].link == "https://old"
  test "stale uploading becomes failed":
    let dir = tmpDir("qr5")
    let c = mkClip(dir, "a.mp4", "aaa")
    var e = entry(c.path, c.hash, -10, state = "uploading", id = "u1")
    e.startedAt = toRfc3339Utc(fromUnix(nowUnix - 7 * 3600))
    discard enqueuePost(dir, e)
    let d = mkDeps(dir)
    check runQueue(d) == 0
    check loadQueue(dir)[0].state == "failed"
    check publishCalls == 0
  test "lock held: exit 0, queue untouched":
    let dir = tmpDir("qr6")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "l1"))
    check acquireLock(queueLockPath(dir), 21600, 0)
    let d = mkDeps(dir)
    check runQueue(d) == 0
    check "another queue run is in progress" in joined()
    check publishCalls == 0
    check loadQueue(dir)[0].state == "queued"
    releaseLock(queueLockPath(dir))
  test "lock released after exception":
    let dir = tmpDir("qr7")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "x1"))
    var d = mkDeps(dir)
    d.facts = proc(path: string): ClipFacts = raise newException(ValueError, "facts boom")
    check runQueue(d) == 1
    check not dirExists(queueLockPath(dir))
  test "empty queue":
    let d = mkDeps(tmpDir("qr8"))
    check runQueue(d) == 0
    check "no posts are due" in joined()

suite "listPosts / cancelQueue":
  test "list shows both sections without secrets or full hashes":
    let dir = tmpDir("ql1")
    let c = mkClip(dir, "a.mp4", "aaa")
    recordPosted(dir, LogEntry(fileHash: c.hash, path: c.path, account: "main",
      postId: "p1", link: "https://x/1", state: "posted", platform: pYoutube,
      postedAt: "2026-01-01T00:00:00Z"))
    var e = entry(c.path, c.hash, 3600, id = "qq11")
    discard enqueuePost(dir, e)
    var f = entry(c.path, c.hash, -10, pInstagram, "failed", "qq22")
    f.lastError = "nope"
    discard enqueuePost(dir, f)
    let d = mkDeps(dir)
    check listPosts(d) == 0
    let o = joined()
    check "Posted" in o and "Queue" in o
    check "https://x/1" in o and "qq11" in o and "nope" in o
    check c.hash notin o and c.hash[0 ..< 8] in o
    check secret notin o
  test "empty sections print (none)":
    let d = mkDeps(tmpDir("ql2"))
    check listPosts(d) == 0
    check joined().count("(none)") == 2
  test "cancel queued, unknown, and non-queued":
    let dir = tmpDir("ql3")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, 3600, id = "cc11"))
    discard enqueuePost(dir, entry(c.path, c.hash, -10, state = "posted", id = "cc22"))
    let d = mkDeps(dir)
    check cancelQueue(d, "cc11") == 0
    check "Cancelled cc11" in joined()
    check cancelQueue(d, "zzzz") == 1
    check cancelQueue(d, "cc22") == 1
    check "Error!" in joined()

suite "queue writes during a run (CR-02)":
  test "a cancel during the run stops that entry from posting":
    let dir = tmpDir("qc1")
    let c = mkClip(dir, "a.mp4", "aaa")
    let b = mkClip(dir, "b.mp4", "bbb")
    discard enqueuePost(dir, entry(c.path, c.hash, -20, id = "first1"))
    discard enqueuePost(dir, entry(b.path, b.hash, -10, pInstagram, id = "second2"))
    var d = mkDeps(dir)
    var cancelled = false
    d.publish = proc(p: Platform, tok: TokenResult, path: string,
        payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
      inc publishCalls
      if not cancelled:
        # The user cancels the second post while the first is uploading.
        check cancelQueued(dir, "second2").ok
        cancelled = true
      UploadOutcome(ok: true, postId: "id-" & $p, link: "https://x/" & $p)
    check runQueue(d) == 0
    check publishCalls == 1
    let q = loadQueue(dir)
    check q[0].state == "posted"
    check q[1].state == "cancelled"
    check "skipping" in joined()
  test "a post --at during the run is not lost":
    let dir = tmpDir("qc2")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "run1"))
    var d = mkDeps(dir)
    d.publish = proc(p: Platform, tok: TokenResult, path: string,
        payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
      inc publishCalls
      discard enqueuePost(dir, entry(c.path, c.hash, 3600, pInstagram, id = "new1"))
      UploadOutcome(ok: true, postId: "id-" & $p, link: "https://x/" & $p)
    check runQueue(d) == 0
    let q = loadQueue(dir)
    check q.len == 2
    check q[0].id == "run1" and q[0].state == "posted"
    check q[1].id == "new1" and q[1].state == "queued"
  test "enqueue and cancel refuse to write while the queue file is busy":
    let dir = tmpDir("qc3")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, 3600, id = "busy1"))
    createDir(queueFileLockPath(dir))
    writeFile(queueFileLockPath(dir) / "owner",
              $(getTime().toUnix) & " " & $getCurrentProcessId() & " other")
    let saved = fileLockWaitMs
    fileLockWaitMs = 0
    expect IOError:
      discard enqueuePost(dir, entry(c.path, c.hash, 7200, id = "busy2"))
    expect IOError:
      discard cancelQueued(dir, "busy1")
    fileLockWaitMs = saved
    removeDir(queueFileLockPath(dir))
    let q = loadQueue(dir)
    check q.len == 1 and q[0].state == "queued"
  test "no temp files or file locks are left behind":
    let dir = tmpDir("qc4")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "tmp1"))
    check runQueue(mkDeps(dir)) == 0
    for k, f in walkDir(dir):
      check not f.endsWith(".tmp")
      check not f.endsWith(".lock.d")

suite "queue dedupe (WR-01, WR-02)":
  test "a pending log entry is treated as in flight, not re-uploaded":
    let dir = tmpDir("qd1")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "pend1"))
    recordPosted(dir, LogEntry(fileHash: c.hash, path: c.path, account: "main",
      postId: "pub-123", state: "pending", platform: pTiktok))
    let d = mkDeps(dir)
    check runQueue(d) == 0
    check publishCalls == 0
    let q = loadQueue(dir)
    check q[0].state == "skipped"
    check "pub-123" in q[0].lastError and "--force" in q[0].lastError
    check listPosts(d) == 0
    check "unconfirmed" in joined()
  test "a forced entry posts even though the log has the clip":
    let dir = tmpDir("qd2")
    let c = mkClip(dir, "a.mp4", "aaa")
    var e = entry(c.path, c.hash, -10, id = "forc1")
    e.force = true
    discard enqueuePost(dir, e)
    recordPosted(dir, LogEntry(fileHash: c.hash, path: c.path, account: "main",
      postId: "old", link: "https://old", state: "posted", platform: pTiktok))
    let d = mkDeps(dir)
    check runQueue(d) == 0
    check publishCalls == 1
    let q = loadQueue(dir)
    check q[0].state == "posted" and q[0].link == "https://x/tiktok"

suite "queue run lock (WR-05)":
  test "a lock left by a crashed run (dead pid) does not block the queue":
    let dir = tmpDir("qw1")
    let c = mkClip(dir, "a.mp4", "aaa")
    discard enqueuePost(dir, entry(c.path, c.hash, -10, id = "crash1"))
    createDir(queueLockPath(dir))
    writeFile(queueLockPath(dir) / "owner",
              $(getTime().toUnix - 60) & " 2147483600 crashed")
    let d = mkDeps(dir)
    check runQueue(d) == 0
    check publishCalls == 1
    check loadQueue(dir)[0].state == "posted"
    check not dirExists(queueLockPath(dir))
  test "a live run holding the lock for over an hour is an error":
    let dir = tmpDir("qw2")
    createDir(queueLockPath(dir))
    writeFile(queueLockPath(dir) / "owner",
              $(getTime().toUnix - 2 * 3600) & " " & $getCurrentProcessId() & " other")
    let d = mkDeps(dir)
    check runQueue(d) == 1
    check "Error!" in joined() and "over 60 minutes" in joined()
    check publishCalls == 0
    removeDir(queueLockPath(dir))
  test "a recent live run is reported with its pid, exit 0":
    let dir = tmpDir("qw3")
    createDir(queueLockPath(dir))
    writeFile(queueLockPath(dir) / "owner",
              $(getTime().toUnix) & " " & $getCurrentProcessId() & " other")
    let d = mkDeps(dir)
    check runQueue(d) == 0
    check ("pid " & $getCurrentProcessId()) in joined()
    removeDir(queueLockPath(dir))
