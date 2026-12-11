import std/[unittest, os, strutils]
import ../../src/social/transfer

const MiB = 1024'i64 * 1024

proc checkPlan(p: seq[Chunk], size: int64) =
  check p[0].first == 0
  check p[^1].last == size - 1
  for i in 1 ..< p.len: check p[i].first == p[i-1].last + 1

suite "transfer":
  test "google chunks":
    let p = planGoogleChunks(1_048_576, 262_144)
    check p.len == 4
    check p[0] == (0'i64, 262143'i64)
    check p[3] == (786432'i64, 1048575'i64)
    let q = planGoogleChunks(1_048_577, 262_144)
    check q.len == 5
    check q[4] == (1048576'i64, 1048576'i64)
    expect ValueError: discard planGoogleChunks(1_000_000, 300_000)
    expect ValueError: discard planGoogleChunks(0, 262_144)
  test "tiktok chunks":
    for (size, n) in [(int64(4.9 * 1024 * 1024), 1), (5 * MiB, 1), (16 * MiB, 1),
                      (16 * MiB + 1, 1), (100 * MiB, 6)]:
      let p = planTiktokChunks(size, 16 * MiB)
      check p.len == n
      checkPlan(p, size)
    let p = planTiktokChunks(16 * MiB + 1, 16 * MiB)
    check p[0].last - p[0].first + 1 == 16 * MiB + 1
    let q = planTiktokChunks(100 * MiB, 16 * MiB)
    check q[^1].last - q[^1].first + 1 == 20 * MiB
    expect ValueError: discard planTiktokChunks(100 * MiB, 1 * MiB)
  test "contentRange and readChunk":
    check contentRange((0'i64, 99'i64), 1000) == "bytes 0-99/1000"
    let f = getTempDir() / "honeyclip_t_transfer.bin"
    var s = ""
    for i in 0 ..< 100: s.add char(i)
    writeFile(f, s)
    check readChunk(f, (10'i64, 19'i64)) == s[10 .. 19]
    removeFile(f)
  test "backoff":
    putEnv("HONEYCLIP_RETRY_SCALE", "1")
    check backoffMs(0, 500) == 500
    check backoffMs(1, 500) == 1000
    check backoffMs(20, 500) == 30000
    putEnv("HONEYCLIP_RETRY_SCALE", "0")
    check backoffMs(3, 500) == 0
    putEnv("HONEYCLIP_RETRY_SCALE", "junk")
    check retryScale() == 1.0
    putEnv("HONEYCLIP_RETRY_SCALE", "-2")
    check retryScale() == 1.0
    delEnv("HONEYCLIP_RETRY_SCALE")
  test "retriable":
    for c in [429, 500, 502, 503, 504]: check isRetriableStatus(c)
    for c in [400, 401, 403, 404, 308]: check not isRetriableStatus(c)
  test "redact":
    let r = redact("bad token abc123secret in Bearer xyz.789 and access_token=qq11&x=1 abc", ["abc123secret", "abc"])
    for bad in ["abc123secret", "xyz.789", "qq11"]: check bad notin r
    check "[redacted]" in r
    check "x=1" in r
    check "abc" in r  # short secret (<4) ignored
  test "session url":
    let g = ["googleapis.com"]
    check isAllowedSessionUrl("https://www.googleapis.com/upload/x", g, "")
    check not isAllowedSessionUrl("https://evilgoogleapis.com/x", g, "")
    check not isAllowedSessionUrl("http://www.googleapis.com/x", g, "")
    check isAllowedSessionUrl("http://127.0.0.1:5000/up?id=1", g, "http://127.0.0.1:5000")
    check not isAllowedSessionUrl("http://127.0.0.1:5000/up", g, "http://127.0.0.1:6000")
    check not isAllowedSessionUrl("http://127.0.0.1:5000/x", g, "")
  test "headerValue":
    check headerValue(@[("Location", "u")], "location") == "u"
    check headerValue(@[("Location", "u")], "x") == ""
