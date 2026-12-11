import std/[unittest, os, strutils, json]
import ../../src/http_client
import ../../src/social/[youtube, types, transfer]

const
  Tok = "ya29.SECRET-TOKEN"
  Sess = "https://upload.googleapis.com/upload/sess1"

proc payload(): PostPayload =
  PostPayload(title: "T", description: "D", tags: @["a"], privacy: prUnlisted)

proc mkFile(n: int): string =
  result = getTempDir() / "honeyclip_t_youtube.bin"
  writeFile(result, 'x'.repeat(n))

proc hdr(h: seq[tuple[key, val: string]], k: string): string = headerValue(h, k)

proc initOk(m: MockHttpClient) =
  m.enqueue("POST", "uploadType=resumable", 200, "", @[("location", Sess)])

proc noSleep(log: ref seq[int]): SleepFn =
  result = proc(ms: int) = log[].add ms

suite "youtube":
  test "base url":
    delEnv("HONEYCLIP_YOUTUBE_URL")
    check youtubeBaseUrl() == "https://www.googleapis.com"
    putEnv("HONEYCLIP_YOUTUBE_URL", "http://127.0.0.1:9")
    check youtubeBaseUrl() == "http://127.0.0.1:9"
    putEnv("HONEYCLIP_YOUTUBE_URL", "http://evil.example")
    expect ValueError: discard youtubeBaseUrl()
    delEnv("HONEYCLIP_YOUTUBE_URL")

  test "video resource":
    check buildVideoResource(payload(), "22") == %*{
      "snippet": {"title": "T", "description": "D", "tags": ["a"], "categoryId": "22"},
      "status": {"privacyStatus": "unlisted", "selfDeclaredMadeForKids": false}}
    var p = payload()
    p.publishAt = "2027-01-01T00:00:00Z"
    let r = buildVideoResource(p, "22")
    check r["status"]["privacyStatus"].getStr == "private"
    check r["status"]["publishAt"].getStr == "2027-01-01T00:00:00Z"

  test "initiate request shape and failures":
    let f = mkFile(262144)
    let m = newMockHttpClient()
    m.initOk()
    m.enqueue("PUT", "sess1", 201, """{"id":"v1","status":{"privacyStatus":"unlisted"}}""")
    let o = uploadYoutube(m, Tok, f, payload())
    check o.ok
    let r = m.requests[0]
    check r.meth == "POST"
    check "/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status" in r.url
    check hdr(r.headers, "Authorization") == "Bearer " & Tok
    check hdr(r.headers, "X-Upload-Content-Length") == "262144"
    check hdr(r.headers, "X-Upload-Content-Type") == "video/mp4"
    check parseJson(r.body)["snippet"]["title"].getStr == "T"

    let m2 = newMockHttpClient()
    m2.enqueue("POST", "uploadType", 200, "")
    check "no upload session" in uploadYoutube(m2, Tok, f, payload()).err

    let m3 = newMockHttpClient()
    m3.enqueue("POST", "uploadType", 200, "", @[("Location", "https://evil.example/x")])
    let o3 = uploadYoutube(m3, Tok, f, payload())
    check "unexpected upload URL" in o3.err
    check m3.requests.len == 1

    let m4 = newMockHttpClient()
    m4.enqueue("POST", "uploadType", 401, "{}")
    let o4 = uploadYoutube(m4, Tok, f, payload())
    check "honeyclip post login youtube" in o4.err
    check Tok notin o4.err

    for reason in ["quotaExceeded", "uploadLimitExceeded"]:
      let m5 = newMockHttpClient()
      m5.enqueue("POST", "uploadType", 403,
        """{"error":{"errors":[{"reason":"""" & reason & """"}]}}""")
      let o5 = uploadYoutube(m5, Tok, f, payload())
      check "quota" in o5.err
      check m5.requests.len == 1
    removeFile(f)

  test "three chunks with 308":
    let f = mkFile(614400)
    let m = newMockHttpClient()
    m.initOk()
    m.enqueue("PUT", "sess1", 308, "", @[("range", "bytes=0-262143")])
    m.enqueue("PUT", "sess1", 308, "", @[("range", "bytes=0-524287")])
    m.enqueue("PUT", "sess1", 201, """{"id":"vid123","status":{"privacyStatus":"unlisted"}}""")
    var ids: seq[string]
    let o = uploadYoutube(m, Tok, f, payload(),
      onPostId = (proc(id: string) = ids.add(id)), chunkSize = 262144)
    check o.ok
    check o.postId == "vid123"
    check o.link == "https://youtu.be/vid123"
    check ids == @["vid123"]
    check hdr(m.requests[1].headers, "Content-Range") == "bytes 0-262143/614400"
    check hdr(m.requests[2].headers, "Content-Range") == "bytes 262144-524287/614400"
    check hdr(m.requests[3].headers, "Content-Range") == "bytes 524288-614399/614400"
    removeFile(f)

  test "server keeps less":
    let f = mkFile(614400)
    let m = newMockHttpClient()
    m.initOk()
    m.enqueue("PUT", "sess1", 308, "", @[("range", "bytes=0-131071")])
    m.enqueue("PUT", "sess1", 201, """{"id":"v"}""")
    discard uploadYoutube(m, Tok, f, payload(), chunkSize = 262144)
    check hdr(m.requests[2].headers, "Content-Range").startsWith("bytes 131072-")
    removeFile(f)

  test "503 triggers status query and resume":
    let f = mkFile(614400)
    let m = newMockHttpClient()
    m.initOk()
    m.enqueue("PUT", "sess1", 308, "", @[("range", "bytes=0-262143")])
    m.enqueue("PUT", "sess1", 503, "")
    m.enqueue("PUT", "sess1", 308, "", @[("range", "bytes=0-262143")])
    m.enqueue("PUT", "sess1", 201, """{"id":"v"}""")
    let log = new(seq[int])
    let o = uploadYoutube(m, Tok, f, payload(), sleepFn = noSleep(log), chunkSize = 262144)
    check o.ok
    check log[].len == 1
    check hdr(m.requests[3].headers, "Content-Range") == "bytes */614400"
    check m.requests[3].body == ""
    check hdr(m.requests[4].headers, "Content-Range").startsWith("bytes 262144-")
    removeFile(f)

  test "retries exhausted":
    let f = mkFile(262144)
    let m = newMockHttpClient()
    m.initOk()
    m.registerEx("PUT", "sess1", 503, "")
    let log = new(seq[int])
    let o = uploadYoutube(m, Tok, f, payload(), sleepFn = noSleep(log), maxRetries = 3)
    check not o.ok
    check o.err == "YouTube upload failed after 3 retries (HTTP 503)"
    removeFile(f)

  test "404 restarts once, then fails":
    let f = mkFile(262144)
    let m = newMockHttpClient()
    m.initOk()
    m.initOk()
    m.enqueue("PUT", "sess1", 404, "")
    m.enqueue("PUT", "sess1", 201, """{"id":"v"}""")
    check uploadYoutube(m, Tok, f, payload()).ok
    let m2 = newMockHttpClient()
    m2.initOk()
    m2.initOk()
    m2.registerEx("PUT", "sess1", 404, "")
    check not uploadYoutube(m2, Tok, f, payload()).ok
    removeFile(f)

  test "400 is permanent":
    let f = mkFile(262144)
    let m = newMockHttpClient()
    m.initOk()
    m.enqueue("PUT", "sess1", 400, "")
    let o = uploadYoutube(m, Tok, f, payload())
    check not o.ok
    check m.requests.len == 2
    removeFile(f)

  test "forced private note":
    let f = mkFile(262144)
    let m = newMockHttpClient()
    m.initOk()
    m.enqueue("PUT", "sess1", 200, """{"id":"v","status":{"privacyStatus":"private"}}""")
    var p = payload()
    p.privacy = prPublic
    let o = uploadYoutube(m, Tok, f, p)
    check o.ok
    check o.forcedPrivate
    check "YouTube kept this video private" in o.notes.join(" ")
    removeFile(f)
