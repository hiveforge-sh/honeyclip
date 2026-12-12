import std/[unittest, os, strutils, json]
import ../../src/http_client
import ../../src/social/[tiktok, types, transfer]

const
  Tok = "act.SECRET-TOKEN"
  MiB = 1024 * 1024
  UpUrl = "https://open-upload.tiktokapis.com/u?x=1"

proc payload(priv = prPublic): PostPayload =
  PostPayload(caption: "hi #a", privacy: priv)

proc mkFile(n: int): string =
  result = getTempDir() / "honeyclip_t_tiktok.bin"
  writeFile(result, 'x'.repeat(n))

proc hdr(h: seq[tuple[key, val: string]], k: string): string = headerValue(h, k)

const CiOk = """{"data":{"privacy_level_options":["PUBLIC_TO_EVERYONE","SELF_ONLY"],"max_video_post_duration_sec":600,"comment_disabled":false,"duet_disabled":true,"stitch_disabled":false},"error":{"code":"ok"}}"""
const CiPriv = """{"data":{"privacy_level_options":["SELF_ONLY"],"max_video_post_duration_sec":600},"error":{"code":"ok"}}"""
const InitOk = """{"data":{"publish_id":"p1","upload_url":"https://open-upload.tiktokapis.com/u?x=1"},"error":{"code":"ok"}}"""

proc status(s: string, extra = ""): string =
  """{"data":{"status":"""" & s & """"""" & extra & """},"error":{"code":"ok"}}"""

proc setup(m: MockHttpClient, ci = CiOk) =
  m.enqueue("POST", "creator_info", 200, ci)
  m.enqueue("POST", "video/init", 200, InitOk)

proc noSleep(log: ref seq[int]): SleepFn =
  result = proc(ms: int) = log[].add ms

suite "tiktok setup":
  test "base url":
    delEnv("HONEYCLIP_TIKTOK_URL")
    check tiktokBaseUrl() == "https://open.tiktokapis.com"
    putEnv("HONEYCLIP_TIKTOK_URL", "http://127.0.0.1:9")
    check tiktokBaseUrl() == "http://127.0.0.1:9"
    putEnv("HONEYCLIP_TIKTOK_URL", "http://evil.example")
    expect ValueError: discard tiktokBaseUrl()
    delEnv("HONEYCLIP_TIKTOK_URL")

  test "creator info":
    let m = newMockHttpClient()
    m.enqueue("POST", "creator_info", 200, CiOk)
    let r = queryCreatorInfo(m, Tok)
    check r.ok
    check r.privacyOptions == @["PUBLIC_TO_EVERYONE", "SELF_ONLY"]
    check r.maxDurationSec == 600
    check r.duetDisabled and not r.commentDisabled and not r.stitchDisabled
    check hdr(m.requests[0].headers, "Authorization") == "Bearer " & Tok

    let m2 = newMockHttpClient()
    m2.enqueue("POST", "creator_info", 200, """{"error":{"code":"access_token_invalid"}}""")
    let r2 = queryCreatorInfo(m2, Tok)
    check not r2.ok
    check "honeyclip post login tiktok" in r2.err

  test "privacy choice":
    check choosePrivacyLevel(prPrivate, @["SELF_ONLY"]) == ("SELF_ONLY", false, "")
    let f = choosePrivacyLevel(prPublic, @["SELF_ONLY"])
    check f.level == "SELF_ONLY" and f.forced
    check "not audited" in f.note and "SELF_ONLY" in f.note
    check choosePrivacyLevel(prPublic, @["PUBLIC_TO_EVERYONE", "SELF_ONLY"]).level ==
      "PUBLIC_TO_EVERYONE"
    check choosePrivacyLevel(prUnlisted, @["MUTUAL_FOLLOW_FRIENDS", "SELF_ONLY"]).level ==
      "MUTUAL_FOLLOW_FRIENDS"
    let u = choosePrivacyLevel(prUnlisted, @["SELF_ONLY"])
    check u.level == "SELF_ONLY" and u.forced

  test "init body":
    let b = buildInitBody("hi #a", "SELF_ONLY", 20 * MiB, 16 * MiB, false, true, false)
    check b["post_info"]["title"].getStr == "hi #a"
    check b["post_info"]["privacy_level"].getStr == "SELF_ONLY"
    check b["post_info"]["disable_duet"].getBool
    check b["source_info"]["source"].getStr == "FILE_UPLOAD"
    check b["source_info"]["video_size"].getInt == 20971520
    check b["source_info"]["chunk_size"].getInt == 16777216
    check b["source_info"]["total_chunk_count"].getInt == 1
    let s = buildInitBody("x", "SELF_ONLY", 3 * MiB, 16 * MiB, false, false, false)
    check s["source_info"]["chunk_size"].getInt == 3 * MiB
    check s["source_info"]["total_chunk_count"].getInt == 1

  test "error messages":
    check "private" in tiktokErrorMessage("unaudited_client_can_only_post_to_private_accounts")
    check "unaudited" in tiktokErrorMessage("unaudited_client_can_only_post_to_private_accounts")
    check "limit" in tiktokErrorMessage("spam_risk_too_many_posts")
    check "cap" in tiktokErrorMessage("reached_active_user_cap")
    check "login" in tiktokErrorMessage("access_token_invalid")
    check "login" in tiktokErrorMessage("scope_not_authorized")
    check tiktokErrorMessage("weird") == "TikTok error weird"

suite "tiktok upload":
  test "happy path with two chunks":
    let f = mkFile(11 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 206, "")
    m.enqueue("PUT", "open-upload", 201, "")
    m.enqueue("POST", "status/fetch", 200, status("PROCESSING_UPLOAD"))
    m.enqueue("POST", "status/fetch", 200,
      status("PUBLISH_COMPLETE", ""","publicaly_available_post_id":["7300"]"""))
    var ids: seq[string]
    var putsAtCallback = -1
    let cb: OnPostId = proc(id: string) =
      ids.add id
      putsAtCallback = m.callCount("PUT", "open-upload")
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, cb, noSleep(log),
                         chunkSize = 5 * MiB)
    check o.ok
    check o.postId == "p1"
    check "7300" in o.link
    check ids == @["p1"]
    check putsAtCallback == 2
    var puts: seq[int]
    for i, r in m.requests:
      if r.meth == "PUT": puts.add i
    check puts.len == 2
    let r0 = m.requests[puts[0]]
    let r1 = m.requests[puts[1]]
    check hdr(r0.headers, "Content-Type") == "video/mp4"
    check hdr(r0.headers, "Content-Range") == "bytes 0-5242879/11534336"
    check hdr(r1.headers, "Content-Range") == "bytes 5242880-11534335/11534336"
    check r1.body.len == 6 * MiB
    check log[].len == 1
    removeFile(f)

  test "complete without post id":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 201, "")
    m.enqueue("POST", "status/fetch", 200, status("PUBLISH_COMPLETE"))
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, nil, noSleep(log))
    check o.ok and o.pendingLink
    check "review" in o.notes.join(" ")
    removeFile(f)

  test "failed status":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 201, "")
    m.enqueue("POST", "status/fetch", 200,
      status("FAILED", ""","fail_reason":"frame_rate_check_failed""""))
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, nil, noSleep(log))
    check not o.ok
    check "frame_rate_check_failed" in o.err
    removeFile(f)

  test "poll timeout":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 201, "")
    m.registerEx("POST", "status/fetch", 200, status("PROCESSING_UPLOAD"))
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, nil, noSleep(log),
                         pollIntervalMs = 5000, pollTimeoutSec = 20)
    check o.ok and o.pendingLink
    check "still processing; check the TikTok app" in o.notes.join(" ")
    check log[].len == 4
    removeFile(f)

  test "evil upload url":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.enqueue("POST", "creator_info", 200, CiOk)
    m.enqueue("POST", "video/init", 200,
      """{"data":{"publish_id":"p1","upload_url":"https://evil.example/u"},"error":{"code":"ok"}}""")
    let o = uploadTiktok(m, Tok, f, payload(), 30.0)
    check not o.ok
    check m.callCount("PUT", "") == 0
    removeFile(f)

  test "chunk retry and fatal codes":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 503, "")
    m.enqueue("PUT", "open-upload", 201, "")
    m.enqueue("POST", "status/fetch", 200, status("PUBLISH_COMPLETE"))
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, nil, noSleep(log))
    check o.ok
    check m.callCount("PUT", "open-upload") == 2
    check log[].len == 1

    for code in [416, 403]:
      let m2 = newMockHttpClient()
      m2.setup()
      m2.enqueue("PUT", "open-upload", code, "")
      var called = false
      let cb: OnPostId = proc(id: string) = called = true
      let o2 = uploadTiktok(m2, Tok, f, payload(), 30.0, cb)
      check not o2.ok
      check $code in o2.err
      check not called
    removeFile(f)

  test "duration over creator limit":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.enqueue("POST", "creator_info", 200, CiOk)
    let o = uploadTiktok(m, Tok, f, payload(), 700.0)
    check not o.ok
    check "600" in o.err
    check m.callCount("POST", "video/init") == 0
    removeFile(f)

  test "forced private":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup(CiPriv)
    m.enqueue("PUT", "open-upload", 201, "")
    m.enqueue("POST", "status/fetch", 200, status("PUBLISH_COMPLETE"))
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(prPublic), 30.0, nil, noSleep(log))
    check o.ok and o.forcedPrivate
    check "not audited" in o.notes.join(" ")
    check parseJson(m.requests[1].body)["post_info"]["privacy_level"].getStr == "SELF_ONLY"
    removeFile(f)

  test "init error in 200 body":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.enqueue("POST", "creator_info", 200, CiOk)
    m.enqueue("POST", "video/init", 200,
      """{"error":{"code":"unaudited_client_can_only_post_to_private_accounts"}}""")
    let o = uploadTiktok(m, Tok, f, payload(), 30.0)
    check not o.ok and "unaudited" in o.err
    removeFile(f)

suite "tiktok status polling after upload (WR-03)":
  test "a transient 503 is retried and the post completes":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 201, "")
    m.enqueue("POST", "status/fetch", 503, "")
    m.enqueue("POST", "status/fetch", 200,
      status("PUBLISH_COMPLETE", ""","publicaly_available_post_id":["7301"]"""))
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, nil, noSleep(log))
    check o.ok
    check "7301" in o.link
    check log[].len == 1
    removeFile(f)

  test "status errors until the timeout end as accepted, status unknown":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 201, "")
    m.registerEx("POST", "status/fetch", 500, "")
    var ids: seq[string]
    let cb: OnPostId = proc(id: string) = ids.add id
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, cb, noSleep(log),
                         pollIntervalMs = 5000, pollTimeoutSec = 20)
    check o.ok and o.pendingLink
    check o.postId == "p1"
    check ids == @["p1"]
    check "status unknown" in o.notes.join(" ")
    check Tok notin o.notes.join(" ")
    removeFile(f)

  test "a non-retriable status error does not report failure":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 201, "")
    m.enqueue("POST", "status/fetch", 200, """{"error":{"code":"access_token_invalid"}}""")
    let log = new(seq[int])
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, nil, noSleep(log))
    check o.ok and o.pendingLink and o.postId == "p1"
    check "status unknown" in o.notes.join(" ")
    check log[].len == 0
    removeFile(f)

  test "a network exception while polling is retried":
    let f = mkFile(3 * MiB)
    let m = newMockHttpClient()
    m.setup()
    m.enqueue("PUT", "open-upload", 201, "")
    # No status/fetch response registered for the first call -> the mock
    # raises; then a completed status arrives.
    var calls = 0
    let log = new(seq[int])
    let sl: SleepFn = proc(ms: int) =
      log[].add ms
      inc calls
      if calls == 1:
        m.enqueue("POST", "status/fetch", 200, status("PUBLISH_COMPLETE"))
    let o = uploadTiktok(m, Tok, f, payload(), 30.0, nil, sl)
    check o.ok and o.postId == "p1"
    check log[].len == 1
    removeFile(f)
