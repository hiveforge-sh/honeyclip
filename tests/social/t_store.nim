import std/[unittest, os, strutils, times]
import checksums/sha2
import ../../src/social/types
import ../../src/social/store
import ../../src/social/schedule

let tdir = getTempDir() / "hc_store_test"

proc mk(due: string, id = "", hash = "h"): QueueEntry =
  QueueEntry(id: id, path: tdir / "c.mp4", fileHash: hash, platform: pTiktok,
    account: "main", dueAt: due, state: "queued",
    payload: PostPayload(platform: pTiktok, title: "T", caption: "C",
      tags: @["a", "b"], privacy: prPrivate))

suite "post log":
  setup:
    removeDir(tdir); createDir(tdir)
  teardown:
    removeDir(tdir)

  test "sha256 vector and streaming":
    writeFile(tdir / "a", "abc")
    check sha256File(tdir / "a") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    let big = repeat("xyz0123456789", 3 * 1024 * 1024 div 13 + 1)
    writeFile(tdir / "b", big)
    var c = initSha_256()
    c.update(big)
    check sha256File(tdir / "b") == toLowerAscii($c.digest())

  test "record, find, upsert":
    let e = LogEntry(fileHash: "h", platform: pYoutube, account: "main",
      postId: "p1", state: "pending")
    recordPosted(tdir, e)
    var e2 = e
    e2.state = "posted"; e2.link = "http://x"
    recordPosted(tdir, e2)
    let log = loadPostLog(tdir)
    check log.len == 1
    let r = findPosted(log, "h", pYoutube, "main")
    check r.found and r.entry.link == "http://x" and r.entry.postId == "p1"
    check not findPosted(log, "h", pYoutube, "other").found
    check not findPosted(log, "h", pTiktok, "main").found

  test "corrupt log":
    writeFile(tdir / "post-log.json", "{{secret-content")
    try:
      discard loadPostLog(tdir)
      check false
    except ValueError as e:
      check "post-log.json" in e.msg
      check "secret" notin e.msg

suite "queue":
  setup:
    removeDir(tdir); createDir(tdir)
  teardown:
    removeDir(tdir)

  test "enqueue assigns id and round-trips":
    let id = enqueuePost(tdir, mk("2026-01-01T00:00:00Z"))
    check id.len == 8
    let q = loadQueue(tdir)
    check q.len == 1 and q[0].id == id and q[0].state == "queued"
    check q[0].payload.title == "T" and q[0].payload.caption == "C"
    check q[0].payload.tags == @["a", "b"] and q[0].payload.privacy == prPrivate

  test "relative path rejected":
    var e = mk("2026-01-01T00:00:00Z")
    e.path = "rel/c.mp4"
    expect ValueError: discard enqueuePost(tdir, e)

  test "due entries":
    let now = parseRfc3339("2026-06-01T12:00:00Z")
    var q = @[mk("2026-06-01T12:00:00Z", "aaaa0001"), mk("2026-06-01T09:00:00Z", "aaaa0002"),
              mk("2026-06-01T13:00:00Z", "bbbb0003"), mk("2026-06-01T09:00:00Z", "cccc0004")]
    q[3].state = "cancelled"
    check dueEntries(q, now) == @[0, 1]

  test "cancel":
    discard enqueuePost(tdir, mk("2026-01-01T00:00:00Z", "abcd0001"))
    discard enqueuePost(tdir, mk("2026-01-01T00:00:00Z", "abce0002", "h2"))
    check not cancelQueued(tdir, "abc").ok      # too short / ambiguous
    check not cancelQueued(tdir, "abc").ok
    check not cancelQueued(tdir, "zzzz").ok
    check cancelQueued(tdir, "abcd").ok
    check loadQueue(tdir)[0].state == "cancelled"
    check not cancelQueued(tdir, "abcd0001").ok  # not queued anymore

  test "ambiguous prefix":
    discard enqueuePost(tdir, mk("2026-01-01T00:00:00Z", "abcd0001"))
    discard enqueuePost(tdir, mk("2026-01-01T00:00:00Z", "abcd0002", "h2"))
    check not cancelQueued(tdir, "abcd").ok

  test "stale uploading":
    let now = parseRfc3339("2026-06-01T12:00:00Z")
    var q = @[mk("x", "aaaa0001"), mk("x", "aaaa0002")]
    q[0].state = "uploading"; q[0].startedAt = "2026-06-01T00:00:00Z"
    q[1].state = "uploading"; q[1].startedAt = "2026-06-01T11:00:00Z"
    check resetStaleUploading(q, now) == 1
    check q[0].state == "failed" and "check the platform" in q[0].lastError
    check q[1].state == "uploading"

  test "lock path":
    check queueLockPath(tdir) == tdir / "queue-run.lock.d"

suite "dedupe helpers (WR-01, WR-02)":
  setup:
    removeDir(tdir); createDir(tdir)
  teardown:
    removeDir(tdir)

  test "findPosted prefers posted over an older pending entry":
    recordPosted(tdir, LogEntry(fileHash: "h", account: "main", postId: "p-old",
      state: "pending", platform: pTiktok))
    recordPosted(tdir, LogEntry(fileHash: "h", account: "main", postId: "p-new",
      link: "https://new", state: "posted", platform: pTiktok))
    let f = findPosted(loadPostLog(tdir), "h", pTiktok, "main")
    check f.found and f.entry.postId == "p-new" and f.entry.state == "posted"
    let only = findPosted(@[LogEntry(fileHash: "h", account: "main",
      postId: "x", state: "pending", platform: pTiktok)], "h", pTiktok, "main")
    check only.found and only.entry.state == "pending"

  test "enqueue refuses a duplicate queued entry unless forced":
    discard enqueuePost(tdir, mk("2099-01-01T00:00:00Z", "dup1"))
    expect ValueError:
      discard enqueuePost(tdir, mk("2099-02-01T00:00:00Z", "dup2"))
    var forced = mk("2099-02-01T00:00:00Z", "dup3")
    forced.force = true
    discard enqueuePost(tdir, forced)
    let q = loadQueue(tdir)
    check q.len == 2 and q[1].id == "dup3" and q[1].force

  test "cancelled or finished entries do not block a new one":
    var c = mk("2099-01-01T00:00:00Z", "old1")
    c.state = "cancelled"
    discard enqueuePost(tdir, c)
    discard enqueuePost(tdir, mk("2099-01-01T00:00:00Z", "new1"))
    check loadQueue(tdir).len == 2
