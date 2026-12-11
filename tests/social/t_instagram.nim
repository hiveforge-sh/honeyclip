import std/[unittest, os, strutils, json]
import ../../src/http_client
import ../../src/social/[instagram, types, transfer]

const
  Tok = "IGTOKEN-SECRET-1234"
  V = "v23.0"
  Id = "1784"
  Up = "https://rupload.facebook.com/ig-api-upload/v23.0/c1"

proc payload(): PostPayload =
  PostPayload(caption: "hi #a", privacy: prPublic)

proc mkFile(n: int): string =
  result = getTempDir() / "honeyclip_t_instagram.bin"
  writeFile(result, 'x'.repeat(n))

proc noSleep(log: ref seq[int]): SleepFn =
  result = proc(ms: int) = log[].add ms

proc statusBody(code: string, bytes = -1, text = ""): string =
  var s = """{"id":"c1","status_code":"""" & code & """","status":"""" & text & """""""
  if bytes >= 0:
    s &= ""","video_status":{"uploading_phase":{"bytes_transferred":""" & $bytes & "}}"
  s & "}"

const LimOk = """{"data":[{"quota_usage":3,"config":{"quota_total":100}}]}"""

proc setup(m: MockHttpClient, uri = Up) =
  m.enqueue("GET", "content_publishing_limit", 200, LimOk)
  m.enqueue("POST", "/1784/media", 200, """{"id":"c1","uri":"""" & uri & """"}""")

proc hdr(h: seq[tuple[key, val: string]], k: string): string = headerValue(h, k)

suite "instagram setup":
  test "base urls":
    delEnv("HONEYCLIP_INSTAGRAM_URL")
    delEnv("HONEYCLIP_INSTAGRAM_UPLOAD_URL")
    check instagramBaseUrl() == "https://graph.facebook.com"
    check instagramUploadUrl() == "https://rupload.facebook.com"
    putEnv("HONEYCLIP_INSTAGRAM_URL", "http://127.0.0.1:9")
    check instagramBaseUrl() == "http://127.0.0.1:9"
    putEnv("HONEYCLIP_INSTAGRAM_URL", "http://evil.example")
    expect ValueError: discard instagramBaseUrl()
    delEnv("HONEYCLIP_INSTAGRAM_URL")
    putEnv("HONEYCLIP_INSTAGRAM_UPLOAD_URL", "http://evil.example")
    expect ValueError: discard instagramUploadUrl()
    delEnv("HONEYCLIP_INSTAGRAM_UPLOAD_URL")

  test "discover ig user id":
    let m = newMockHttpClient()
    m.enqueue("GET", "me/accounts", 200,
      """{"data":[{"name":"P0"},{"name":"Page","instagram_business_account":{"id":"1784"}}]}""")
    let r = discoverIgUserId(m, Tok, V)
    check r.ok and r.igUserId == "1784"
    check hdr(m.requests[0].headers, "Authorization") == "Bearer " & Tok

    let m2 = newMockHttpClient()
    m2.enqueue("GET", "me/accounts", 200, """{"data":[{"name":"Page"}]}""")
    let r2 = discoverIgUserId(m2, Tok, V)
    check not r2.ok
    check "professional" in r2.err and "Facebook Page" in r2.err

  test "publishing limit":
    let m = newMockHttpClient()
    m.enqueue("GET", "content_publishing_limit", 200, LimOk)
    let r = checkPublishingLimit(m, Tok, V, Id)
    check r.ok and r.used == 3 and r.total == 100

  test "create container":
    let m = newMockHttpClient()
    m.enqueue("POST", "/1784/media", 200, """{"id":"c1","uri":"https://rupload.facebook.com/x"}""")
    let r = createReelContainer(m, Tok, V, Id, "cap #t")
    check r.ok and r.id == "c1" and r.uri == "https://rupload.facebook.com/x"
    check m.requests[0].url.endsWith("/v23.0/1784/media")
    let j = parseJson(m.requests[0].body)
    check j["media_type"].getStr == "REELS"
    check j["upload_type"].getStr == "resumable"
    check j["caption"].getStr == "cap #t"
    check j["share_to_feed"].getBool
    check hdr(m.requests[0].headers, "Authorization") == "Bearer " & Tok
    for rq in m.requests:
      check "access_token=" notin rq.url
      check Tok notin rq.url

  test "graph error 190 and redaction":
    let m = newMockHttpClient()
    m.enqueue("POST", "/1784/media", 400,
      """{"error":{"message":"bad","code":190}}""")
    let r = createReelContainer(m, Tok, V, Id, "c")
    check not r.ok and "honeyclip post login instagram" in r.err
    let m2 = newMockHttpClient()
    m2.enqueue("POST", "/1784/media", 500,
      """{"error":{"message":"oops Bearer """ & Tok & """ end","code":2}}""")
    let r2 = createReelContainer(m2, Tok, V, Id, "c")
    check not r2.ok and Tok notin r2.err and "HTTP 500" in r2.err

suite "instagram upload":
  test "happy path":
    let p = mkFile(204800)
    let m = newMockHttpClient()
    setup(m)
    m.enqueue("POST", "ig-api-upload", 200, """{"success":true}""")
    m.enqueue("GET", "/c1?fields", 200, statusBody("IN_PROGRESS"))
    m.enqueue("GET", "/c1?fields", 200, statusBody("FINISHED"))
    m.enqueue("POST", "/1784/media_publish", 200, """{"id":"m9"}""")
    m.enqueue("GET", "/m9?fields", 200, """{"permalink":"https://www.instagram.com/reel/X/"}""")
    var seen = ""
    let log = new (seq[int])
    let o = uploadInstagram(m, Tok, V, Id, p, payload(),
      onPostId = proc(id: string) = seen = id, sleepFn = noSleep(log))
    check o.ok and o.postId == "m9"
    check o.link == "https://www.instagram.com/reel/X/"
    check seen == "m9"
    check o.notes.join(" ").contains("always public")
    var up = -1
    for i, r in m.requests:
      if "ig-api-upload" in r.url: up = i
      check "access_token=" notin r.url
    check up >= 0
    let r = m.requests[up]
    check r.url == Up
    check hdr(r.headers, "Authorization") == "OAuth " & Tok
    check hdr(r.headers, "offset") == "0"
    check hdr(r.headers, "file_size") == "204800"
    check r.body.len == 204800
    check log[].len == 1
    removeFile(p)

  test "skipReason never uploads":
    let m = newMockHttpClient()
    var pl = payload()
    pl.skipReason = "Instagram skipped: not public"
    let o = uploadInstagram(m, Tok, V, Id, "nofile", pl)
    check not o.ok and o.err == pl.skipReason
    check m.requests.len == 0

  test "publishing limit reached":
    let m = newMockHttpClient()
    m.enqueue("GET", "content_publishing_limit", 200,
      """{"data":[{"quota_usage":100,"config":{"quota_total":100}}]}""")
    let o = uploadInstagram(m, Tok, V, Id, "nofile", payload())
    check not o.ok and "24-hour" in o.err
    check m.requests.len == 1

  test "foreign container uri is not used":
    let p = mkFile(1000)
    let m = newMockHttpClient()
    setup(m, "https://evil.example/x")
    m.enqueue("POST", "ig-api-upload", 200, """{"success":true}""")
    m.registerEx("GET", "/c1?fields", 200, statusBody("FINISHED"))
    m.registerEx("POST", "/1784/media_publish", 200, """{"id":"m9"}""")
    m.registerEx("GET", "/m9?fields", 200, """{"permalink":"https://i/"}""")
    let log = new (seq[int])
    let o = uploadInstagram(m, Tok, V, Id, p, payload(), sleepFn = noSleep(log))
    check o.ok
    for r in m.requests:
      check "evil.example" notin r.url
    check "https://rupload.facebook.com/ig-api-upload/v23.0/c1" in
      (block:
        var s = ""
        for r in m.requests: s &= r.url & "\n"
        s)
    removeFile(p)

  test "resume from bytes_transferred":
    let p = mkFile(204800)
    let m = newMockHttpClient()
    setup(m)
    m.enqueue("POST", "ig-api-upload", 503, "")
    m.enqueue("POST", "ig-api-upload", 200, """{"success":true}""")
    m.enqueue("GET", "/c1?fields", 200, statusBody("IN_PROGRESS", 102400))
    m.registerEx("GET", "/c1?fields", 200, statusBody("FINISHED"))
    m.registerEx("POST", "/1784/media_publish", 200, """{"id":"m9"}""")
    m.registerEx("GET", "/m9?fields", 200, """{"permalink":"https://i/"}""")
    let log = new (seq[int])
    let o = uploadInstagram(m, Tok, V, Id, p, payload(), sleepFn = noSleep(log))
    check o.ok
    var ups: seq[int] = @[]
    for i, r in m.requests:
      if "ig-api-upload" in r.url: ups.add i
    check ups.len == 2
    let second = m.requests[ups[1]]
    check hdr(second.headers, "offset") == "102400"
    check hdr(second.headers, "file_size") == "204800"
    check second.body.len == 102400
    removeFile(p)

  test "container error, expired and timeout":
    let p = mkFile(1000)
    for (code, want) in [("ERROR", "failed to process"), ("EXPIRED", "expired")]:
      let m = newMockHttpClient()
      setup(m)
      m.enqueue("POST", "ig-api-upload", 200, """{"success":true}""")
      m.enqueue("GET", "/c1?fields", 200, statusBody(code, -1, "2207026"))
      let log = new (seq[int])
      let o = uploadInstagram(m, Tok, V, Id, p, payload(), sleepFn = noSleep(log))
      check not o.ok and want in o.err
    let m = newMockHttpClient()
    setup(m)
    m.enqueue("POST", "ig-api-upload", 200, """{"success":true}""")
    m.registerEx("GET", "/c1?fields", 200, statusBody("IN_PROGRESS"))
    let log = new (seq[int])
    let o = uploadInstagram(m, Tok, V, Id, p, payload(), sleepFn = noSleep(log),
                            pollIntervalMs = 1000, pollTimeoutSec = 5)
    check not o.ok and o.err == "Instagram is still processing the video"
    check log[].len == 5
    removeFile(p)

  test "permalink failure keeps ok":
    let p = mkFile(1000)
    let m = newMockHttpClient()
    setup(m)
    m.enqueue("POST", "ig-api-upload", 200, """{"success":true}""")
    m.registerEx("GET", "/c1?fields", 200, statusBody("FINISHED"))
    m.registerEx("POST", "/1784/media_publish", 200, """{"id":"m9"}""")
    m.registerEx("GET", "/m9?fields", 500, "{}")
    let log = new (seq[int])
    let o = uploadInstagram(m, Tok, V, Id, p, payload(), sleepFn = noSleep(log))
    check o.ok and o.link == "" and o.pendingLink
    removeFile(p)
