import std/[unittest, os, strutils, uri, net, times]
import ../../src/http_client
import ../../src/social/[auth, oauth, types, tokens]

const
  Sec = "CLIENT-SECRET-XYZ"
  Code = "AUTHCODE-123"
  At = "ACCESS-TOKEN-AAA"
  Rt = "REFRESH-TOKEN-RRR"

proc tmpStore(name: string): string =
  result = getTempDir() / ("honeyclip_t_auth_" & name) / "social-tokens.json"
  removeDir(parentDir(result))
  createDir(parentDir(result))

proc noLeak(m: MockHttpClient, extra: seq[string] = @[]) =
  for c in m.calls:
    check not c.url.contains(Sec)
    check not c.url.contains(At)
    check not c.url.contains(Rt)
    check not c.url.contains(Code)
    for x in extra: check not c.url.contains(x)

proc setCreds() =
  putEnv("HONEYCLIP_YOUTUBE_CLIENT_ID", "yt-id")
  putEnv("HONEYCLIP_YOUTUBE_CLIENT_SECRET", Sec)
  putEnv("HONEYCLIP_TIKTOK_CLIENT_KEY", "tt-key")
  putEnv("HONEYCLIP_TIKTOK_CLIENT_SECRET", Sec)
  putEnv("HONEYCLIP_INSTAGRAM_APP_ID", "ig-id")
  putEnv("HONEYCLIP_INSTAGRAM_APP_SECRET", Sec)
  for p in ["YOUTUBE", "TIKTOK", "INSTAGRAM"]:
    delEnv("HONEYCLIP_" & p & "_TOKEN")
  delEnv("HONEYCLIP_NO_BROWSER")

proc formField(body, key: string): string =
  for (k, v) in decodeQuery(body):
    if k == key: return v

suite "exchange/refresh/revoke":
  setup: setCreds()

  test "youtube exchange":
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token",
      200, """{"access_token":"ACCESS-TOKEN-AAA","refresh_token":"REFRESH-TOKEN-RRR","expires_in":3599,"scope":"s"}""")
    let r = exchangeCode(m, authFor(pYoutube), "yt-id", Sec, Code, "VERIF",
                         "http://127.0.0.1:1/", 1000)
    check r.ok
    check r.rec.accessToken == At
    check r.rec.refreshToken == Rt
    check r.rec.expiresAt == 4599
    check r.rec.obtainedAt == 1000
    let b = m.calls[0].body
    check formField(b, "grant_type") == "authorization_code"
    check formField(b, "code") == Code
    check formField(b, "code_verifier") == "VERIF"
    check formField(b, "client_id") == "yt-id"
    check formField(b, "client_secret") == Sec
    noLeak(m)

  test "tiktok exchange uses client_key and stores open_id":
    let m = newMockHttpClient()
    m.register("POST", "open.tiktokapis.com/v2/oauth/token",
      200, """{"access_token":"a","refresh_token":"r","expires_in":86400,"refresh_expires_in":31536000,"open_id":"oid","scope":"video.publish"}""")
    let r = exchangeCode(m, authFor(pTiktok), "tt-key", Sec, Code, "V",
                         "http://127.0.0.1:8976/callback/", 1000)
    check r.ok
    check r.rec.openId == "oid"
    check r.rec.refreshExpiresAt == 1000 + 31536000
    check formField(m.calls[0].body, "client_key") == "tt-key"
    check formField(m.calls[0].body, "client_id") == ""

  test "instagram exchange then long-lived in body":
    let m = newMockHttpClient()
    m.register("POST", "graph.facebook.com",
      200, """{"access_token":"ACCESS-TOKEN-AAA","expires_in":5000}""")
    let r = exchangeCode(m, authFor(pInstagram), "ig-id", Sec, Code, "",
                         "http://127.0.0.1:8976/callback/", 1000)
    check r.ok
    check r.rec.accessToken == At
    check r.rec.expiresAt == 6000
    check m.calls.len == 2
    check formField(m.calls[1].body, "grant_type") == "fb_exchange_token"
    check formField(m.calls[1].body, "fb_exchange_token") == At
    check formField(m.calls[1].body, "client_secret") == Sec
    noLeak(m)

  test "instagram default 60 day life":
    let m = newMockHttpClient()
    m.register("POST", "graph.facebook.com", 200, """{"access_token":"x1234"}""")
    let r = exchangeCode(m, authFor(pInstagram), "ig-id", Sec, Code, "", "u", 1000)
    check r.ok
    check r.rec.expiresAt == 1000 + 60 * 24 * 3600

  test "youtube refresh keeps old refresh token":
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token",
      200, """{"access_token":"new-at","expires_in":3600}""")
    let old = TokenRecord(accessToken: "o", refreshToken: Rt, expiresAt: 1)
    let r = refreshAccessToken(m, authFor(pYoutube), "yt-id", Sec, old, 2000)
    check r.ok
    check r.rec.accessToken == "new-at"
    check r.rec.refreshToken == Rt
    check r.rec.expiresAt == 5600
    check formField(m.calls[0].body, "grant_type") == "refresh_token"

  test "tiktok refresh rotates":
    let m = newMockHttpClient()
    m.register("POST", "open.tiktokapis.com",
      200, """{"access_token":"new-at","refresh_token":"new-rt","expires_in":3600}""")
    let old = TokenRecord(accessToken: "o", refreshToken: Rt, expiresAt: 1)
    let r = refreshAccessToken(m, authFor(pTiktok), "tt-key", Sec, old, 2000)
    check r.ok
    check r.rec.refreshToken == "new-rt"

  test "instagram refresh window and expiry":
    let m = newMockHttpClient()
    m.register("POST", "graph.facebook.com",
      200, """{"access_token":"renewed1","expires_in":5184000}""")
    let far = TokenRecord(accessToken: At, expiresAt: 1000 + 30 * 86400)
    let r1 = refreshAccessToken(m, authFor(pInstagram), "ig-id", Sec, far, 1000)
    check r1.ok
    check r1.rec.accessToken == At
    check m.calls.len == 0
    let near = TokenRecord(accessToken: At, expiresAt: 1000 + 2 * 86400)
    let r2 = refreshAccessToken(m, authFor(pInstagram), "ig-id", Sec, near, 1000)
    check r2.ok
    check r2.rec.accessToken == "renewed1"
    let dead = TokenRecord(accessToken: At, expiresAt: 500)
    let r3 = refreshAccessToken(m, authFor(pInstagram), "ig-id", Sec, dead, 1000)
    check not r3.ok
    check "run honeyclip post login instagram" in r3.err or
          "run `honeyclip post login instagram`" in r3.err

  test "invalid_grant gives relogin hint without secrets":
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token", 400,
      """{"error":"invalid_grant","error_description":"REFRESH-TOKEN-RRR bad"}""")
    let old = TokenRecord(accessToken: "o", refreshToken: Rt, expiresAt: 1)
    let r = refreshAccessToken(m, authFor(pYoutube), "yt-id", Sec, old, 2000)
    check not r.ok
    check "run `honeyclip post login youtube`" in r.err
    check not r.err.contains(Rt)
    check not r.err.contains(Sec)

  test "revoke":
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/revoke", 200, "{}")
    check revokeToken(m, authFor(pYoutube), At)
    check formField(m.calls[0].body, "token") == At
    check not m.calls[0].url.contains(At)
    let m2 = newMockHttpClient()
    check revokeToken(m2, authFor(pInstagram), At)
    check m2.calls.len == 0
    let m3 = newMockHttpClient()   # no response registered -> raises -> false
    check not revokeToken(m3, authFor(pYoutube), At)

suite "ensureAccessToken":
  setup: setCreds()

  test "env override wins, no http":
    putEnv("HONEYCLIP_TIKTOK_TOKEN", "envtok")
    defer: delEnv("HONEYCLIP_TIKTOK_TOKEN")
    let m = newMockHttpClient()
    let r = ensureAccessToken(m, pTiktok, "", 1000, tmpStore("env") & "-missing")
    check r.ok
    check r.token == "envtok"
    check r.account == "env"
    check m.calls.len == 0

  test "fresh token returned as-is":
    let path = tmpStore("fresh")
    var s = loadTokenStore(path)
    putAccount(s, pYoutube, "main", TokenRecord(accessToken: At, expiresAt: 5000))
    saveTokenStore(s)
    let m = newMockHttpClient()
    let r = ensureAccessToken(m, pYoutube, "", 1000, path)
    check r.ok
    check r.token == At
    check r.account == "main"
    check m.calls.len == 0

  test "tiktok refresh persists rotation before returning":
    let path = tmpStore("rotate")
    var s = loadTokenStore(path)
    putAccount(s, pTiktok, "default",
      TokenRecord(accessToken: "old-at", refreshToken: "old-rt-1234", expiresAt: 1030))
    saveTokenStore(s)
    let m = newMockHttpClient()
    m.register("POST", "open.tiktokapis.com",
      200, """{"access_token":"new-at-1","refresh_token":"new-rt-1234","expires_in":3600}""")
    let r = ensureAccessToken(m, pTiktok, "", 1000, path)
    check r.ok
    check r.token == "new-at-1"
    let s2 = loadTokenStore(path)
    check getAccount(s2, pTiktok).rec.refreshToken == "new-rt-1234"
    check not fileExists(path & ".bak")          # no copy of the old token (WR-06)
    check not dirExists(path & ".lock.d")

  test "lock contention":
    let path = tmpStore("lock")
    var s = loadTokenStore(path)
    putAccount(s, pTiktok, "default",
      TokenRecord(accessToken: "o", refreshToken: "old-rt-1234", expiresAt: 1010))
    saveTokenStore(s)
    createDir(path & ".lock.d")
    writeFile(path & ".lock.d" / "owner", $(getTime().toUnix) & " " & $getCurrentProcessId() & " other")
    let m = newMockHttpClient()
    let r = ensureAccessToken(m, pTiktok, "", 1000, path, proc(ms: int) = discard)
    check not r.ok
    check r.err == "another honeyclip process is refreshing tokens; try again"
    check m.calls.len == 0
    removeDir(path & ".lock.d")

  test "unknown account and none":
    let path = tmpStore("none")
    let m = newMockHttpClient()
    let r1 = ensureAccessToken(m, pYoutube, "", 1000, path)
    check not r1.ok
    check "run honeyclip post login youtube" in r1.err
    var s = loadTokenStore(path)
    putAccount(s, pYoutube, "a", TokenRecord(accessToken: At, expiresAt: 9999))
    saveTokenStore(s)
    let r2 = ensureAccessToken(m, pYoutube, "zzz", 1000, path)
    check not r2.ok
    check "no YouTube account 'zzz'; run honeyclip post login youtube" == r2.err

  test "refresh failure leaves record unchanged":
    let path = tmpStore("fail")
    var s = loadTokenStore(path)
    putAccount(s, pYoutube, "default",
      TokenRecord(accessToken: "o", refreshToken: Rt, expiresAt: 1010))
    saveTokenStore(s)
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com", 400, """{"error":"invalid_grant"}""")
    let r = ensureAccessToken(m, pYoutube, "", 1000, path)
    check not r.ok
    check "run `honeyclip post login youtube`" in r.err
    check getAccount(loadTokenStore(path), pYoutube).rec.refreshToken == Rt
    check not dirExists(path & ".lock.d")

suite "runLogin":
  setup: setCreds()

  proc stateFrom(echoed: seq[string]): string =
    for l in echoed:
      if l.startsWith("https://") and l.contains("state="):
        for (k, v) in decodeQuery(l.split('?', 1)[1]):
          if k == "state": return v

  test "missing client id":
    delEnv("HONEYCLIP_YOUTUBE_CLIENT_ID")
    let m = newMockHttpClient()
    var out0: seq[string]
    let r = runLogin(m, LoginOptions(platform: pYoutube), 1000,
      (proc(s: string) = out0.add s), nil, nil, nil, tmpStore("noid"))
    check not r.ok
    check "HONEYCLIP_YOUTUBE_CLIENT_ID" in r.err
    check "[youtube]" in r.err or "under [youtube]" in r.err
    check "README" in r.err
    check not r.err.contains(Sec)

  test "paste mode with state":
    let path = tmpStore("paste")
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","refresh_token":"REFRESH-TOKEN-RRR","expires_in":3600}""")
    var echoed: seq[string]
    let r = runLogin(m, LoginOptions(platform: pYoutube, paste: true), 1000,
      (proc(s: string) = echoed.add s),
      proc(): string =
        "http://127.0.0.1:8976/callback/?code=" & Code & "&state=" & stateFrom(echoed),
      (proc(u: string) = doAssert false), nil, path)
    check r.ok
    let acc = getAccount(loadTokenStore(path), pYoutube)
    check acc.found
    check acc.name == "default"
    check acc.rec.accessToken == At
    let all = echoed.join("\n")
    check "Logged in to YouTube as account 'default'" in all
    for s in [Sec, Code, At, Rt]: check not all.contains(s)

  test "login saves under the token lock (WR-04)":
    let path = tmpStore("loginlock")
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","expires_in":3600}""")
    createDir(tokenLockPath(path))
    writeFile(tokenLockPath(path) / "owner",
              $(getTime().toUnix) & " " & $getCurrentProcessId() & " other")
    putEnv("HONEYCLIP_RETRY_SCALE", "0")   # the 30 s wait sleeps for 0 ms
    let r = runLogin(m, LoginOptions(platform: pYoutube, paste: true), 1000,
      (proc(s: string) = discard), (proc(): string = Code), nil, nil, path)
    delEnv("HONEYCLIP_RETRY_SCALE")
    removeDir(tokenLockPath(path))
    check not r.ok
    check "updating tokens" in r.err
    check not fileExists(path)
    check tokenLockStaleSec > httpTimeoutSec

  test "paste bare code is flagged unverified":
    let path = tmpStore("bare")
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","expires_in":3600}""")
    var echoed: seq[string]
    let r = runLogin(m, LoginOptions(platform: pYoutube, paste: true,
                                     account: "alt"), 1000,
      (proc(s: string) = echoed.add s), (proc(): string = Code), nil, nil, path)
    check r.ok
    check "could not be verified" in echoed.join("\n")
    check getAccount(loadTokenStore(path), pYoutube, "alt").found

  test "loopback noBrowser with injected waitFn":
    let path = tmpStore("loop")
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","expires_in":3600}""")
    var echoed: seq[string]
    var gotPath, gotState = ""
    var opened = 0
    let r = runLogin(m, LoginOptions(platform: pYoutube, noBrowser: true), 1000,
      (proc(s: string) = echoed.add s), nil,
      (proc(u: string) = inc opened),
      proc(srv: Socket, ep, es: string, t: int): tuple[ok: bool, code, err: string] =
        gotPath = ep
        gotState = es
        (true, "C2", ""),
      path)
    check r.ok
    check opened == 0
    check gotPath == "/"
    check gotState == stateFrom(echoed)
    check gotState.len > 0

  test "loopback opens browser once":
    let path = tmpStore("browser")
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","expires_in":3600}""")
    var opened: seq[string]
    var echoed: seq[string]
    let r = runLogin(m, LoginOptions(platform: pYoutube), 1000,
      (proc(s: string) = echoed.add s), nil,
      (proc(u: string) = opened.add u),
      proc(srv: Socket, ep, es: string, t: int): tuple[ok: bool, code, err: string] =
        (true, "C3", ""),
      path)
    check r.ok
    check opened.len == 1
    check opened[0].startsWith("https://accounts.google.com")

  test "instagram stores igUserId; discovery failure saves nothing":
    let path = tmpStore("ig")
    let m = newMockHttpClient()
    m.register("POST", "graph.facebook.com", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","expires_in":5000}""")
    m.register("GET", "/me/accounts", 200,
      """{"data":[{"instagram_business_account":{"id":"1784"}}]}""")
    var echoed: seq[string]
    proc ok3(srv: Socket, ep, es: string, t: int): tuple[ok: bool, code, err: string] =
      (true, "C4", "")
    let r = runLogin(m, LoginOptions(platform: pInstagram, noBrowser: true), 1000,
      (proc(s: string) = echoed.add s), nil, nil, ok3, path)
    check r.ok
    check getAccount(loadTokenStore(path), pInstagram).rec.igUserId == "1784"
    let path2 = tmpStore("ig2")
    let m2 = newMockHttpClient()
    m2.register("POST", "graph.facebook.com", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","expires_in":5000}""")
    m2.register("GET", "/me/accounts", 200, """{"data":[]}""")
    let r2 = runLogin(m2, LoginOptions(platform: pInstagram, noBrowser: true), 1000,
      (proc(s: string) = discard), nil, nil, ok3, path2)
    check not r2.ok
    check "professional" in r2.err
    check not fileExists(path2)

  test "relogin replaces account; bad name rejected first":
    let path = tmpStore("replace")
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","expires_in":3600}""")
    proc ok5(srv: Socket, ep, es: string, t: int): tuple[ok: bool, code, err: string] =
      (true, "C5", "")
    for i in 1 .. 2:
      let r = runLogin(m, LoginOptions(platform: pYoutube, noBrowser: true), 1000,
        (proc(s: string) = discard), nil, nil, ok5, path)
      check r.ok
    check listAccounts(loadTokenStore(path)).len == 1
    let calls0 = m.calls.len
    let bad = runLogin(m, LoginOptions(platform: pYoutube, account: "../x"), 1000,
      (proc(s: string) = discard), nil, nil, ok5, path)
    check not bad.ok
    check m.calls.len == calls0

  test "non-loopback redirect forces paste":
    # exercised through finishLogin path elsewhere; here: HONEYCLIP_NO_BROWSER
    putEnv("HONEYCLIP_NO_BROWSER", "1")
    defer: delEnv("HONEYCLIP_NO_BROWSER")
    let path = tmpStore("nobr")
    let m = newMockHttpClient()
    m.register("POST", "oauth2.googleapis.com/token", 200,
      """{"access_token":"ACCESS-TOKEN-AAA","expires_in":3600}""")
    var opened = 0
    let r = runLogin(m, LoginOptions(platform: pYoutube), 1000,
      (proc(s: string) = discard), nil, (proc(u: string) = inc opened),
      proc(srv: Socket, ep, es: string, t: int): tuple[ok: bool, code, err: string] =
        (true, "C6", ""),
      path)
    check r.ok
    check opened == 0

suite "no redirects on token requests (WR-11)":
  setup: setCreds()

  test "exchange: a 307 is an error and the body is sent only once":
    let m = newMockHttpClient()
    m.registerEx("POST", "oauth2.googleapis.com/token", 307, "",
                 @[("Location", "http://evil.example/steal")])
    let r = exchangeCode(m, authFor(pYoutube), "yt-id", Sec, Code, "VERIF",
                         "http://127.0.0.1:1/", 1000)
    check not r.ok
    check "HTTP 307" in r.err
    check not r.err.contains(Sec)
    check m.requests.len == 1
    check m.requests[0].meth == "POST"
    check m.requests[0].url.startsWith("https://oauth2.googleapis.com/")
    var ct = ""
    for (k, v) in m.requests[0].headers:
      if k == "Content-Type": ct = v
    check ct == "application/x-www-form-urlencoded"
    check m.callCount("POST", "evil.example") == 0

  test "refresh: a 308 is an error, the record is unchanged":
    let m = newMockHttpClient()
    m.registerEx("POST", "open.tiktokapis.com", 308, "",
                 @[("Location", "https://evil.example/")])
    let rec = TokenRecord(accessToken: "o", refreshToken: Rt, expiresAt: 10)
    let r = refreshAccessToken(m, authFor(pTiktok), "tt-key", Sec, rec, 1000)
    check not r.ok
    check r.rec.refreshToken == Rt
    check m.requests.len == 1
    check not r.err.contains(Rt)

  test "revoke: a redirect counts as failure":
    let m = newMockHttpClient()
    m.registerEx("POST", "oauth2.googleapis.com/revoke", 302, "",
                 @[("Location", "https://evil.example/")])
    check not revokeToken(m, authFor(pYoutube), "TOK")
    check m.requests.len == 1
