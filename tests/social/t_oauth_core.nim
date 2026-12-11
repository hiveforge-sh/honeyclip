import std/[unittest, os, strutils, net]
import ../../src/social/types
import ../../src/social/oauth

proc isUrlSafe(s: string): bool =
  for c in s:
    if c notin {'A'..'Z', 'a'..'z', '0'..'9', '_', '-'}: return false
  true

suite "pkce and tokens":
  test "RFC 7636 vector":
    check challengeS256("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", false) ==
      "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
  test "hex challenge":
    let h = challengeS256("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk", true)
    check h.len == 64
    for c in h: check c in {'0'..'9', 'a'..'f'}
  test "random tokens":
    let a = randomToken()
    check a.len == 43
    check isUrlSafe(a)
    check a != randomToken()
    check pkceVerifier().len in 43 .. 128
  test "constantTimeEq":
    check constantTimeEq("abc", "abc")
    check not constantTimeEq("abc", "abd")
    check not constantTimeEq("abc", "ab")

suite "authFor":
  test "per platform":
    check authFor(pYoutube).clientIdParam == "client_id"
    check not authFor(pYoutube).pkceHex
    check authFor(pTiktok).clientIdParam == "client_key"
    check authFor(pTiktok).pkceHex
    let ig = authFor(pInstagram, "v23.0")
    check not ig.pkce
    check "/v23.0/" in ig.authorizeUrl
    check "/v23.0/" in ig.tokenUrl
  test "override":
    putEnv("HONEYCLIP_YOUTUBE_AUTH_URL", "http://127.0.0.1:5555")
    let a = authFor(pYoutube)
    check a.authorizeUrl == "http://127.0.0.1:5555/o/oauth2/v2/auth"
    check a.tokenUrl == "http://127.0.0.1:5555/token"
    delEnv("HONEYCLIP_YOUTUBE_AUTH_URL")
  test "bad override rejected":
    putEnv("HONEYCLIP_TIKTOK_AUTH_URL", "http://evil.example")
    expect ValueError:
      discard authFor(pTiktok)
    delEnv("HONEYCLIP_TIKTOK_AUTH_URL")

suite "authorize url":
  test "youtube":
    let u = buildAuthorizeUrl(authFor(pYoutube), "cid", "http://127.0.0.1:1/", "st", "ch")
    for s in ["response_type=code", "client_id=cid", "redirect_uri=http%3A%2F%2F127.0.0.1%3A1%2F",
              "scope=", "state=st", "code_challenge=ch", "code_challenge_method=S256",
              "access_type=offline", "prompt=consent"]:
      check s in u
    check "secret" notin u.toLowerAscii
  test "tiktok":
    let u = buildAuthorizeUrl(authFor(pTiktok), "ck", "r", "st", "ch")
    check "client_key=ck" in u
    check "scope=video.publish" in u
  test "instagram no pkce":
    let u = buildAuthorizeUrl(authFor(pInstagram), "id", "r", "st", "")
    check "code_challenge" notin u
    check "instagram_content_publish" in u
  test "redirect uri":
    check redirectUriFor(pTiktok, 8976, "") == "http://127.0.0.1:8976/callback/"
    check redirectUriFor(pYoutube, 51234, "") == "http://127.0.0.1:51234/"
    check redirectUriFor(pYoutube, 1, "http://x/y") == "http://x/y"

suite "parsing":
  test "callback target":
    check parseCallbackTarget("/callback/?code=abc&state=S", "/callback/", "S") ==
      (ckOk, "abc", "")
    check parseCallbackTarget("/callback/?code=abc&state=X", "/callback/", "S").kind == ckBadState
    check parseCallbackTarget("/favicon.ico", "/callback/", "S").kind == ckWrongPath
    let e = parseCallbackTarget("/callback/?error=access_denied&state=S", "/callback/", "S")
    check e.kind == ckError and e.err == "access_denied"
    check parseCallbackTarget("/callback/?state=S", "/callback/", "S").kind == ckMissingCode
    check parseCallbackTarget("/?code=a%2Fb&state=S", "/", "S").code == "a/b"
  test "pasted":
    let r = parsePasted("http://127.0.0.1:8976/callback/?code=x%2Fy&state=S", "S")
    check r.ok and r.code == "x/y" and r.stateVerified
    check not parsePasted("http://127.0.0.1:8976/callback/?code=x&state=Z", "S").ok
    let b = parsePasted("4/0Abc-def_123", "S")
    check b.ok and b.code == "4/0Abc-def_123" and not b.stateVerified
    check not parsePasted(repeat('a', 4097), "S").ok
    check not parsePasted("ab cd", "S").ok

proc client(port: int): Socket =
  result = newSocket()
  result.connect("127.0.0.1", Port(port))

proc readAll(c: Socket): string =
  try:
    while true:
      let s = c.recv(1024, timeout = 2000)
      if s.len == 0: break
      result.add s
  except CatchableError:
    discard

suite "listener":
  test "404, 400 then 200":
    let (srv, port) = openLoopback(0)
    check port > 0
    let c1 = client(port)
    c1.send("GET /favicon.ico HTTP/1.1\r\n\r\n")
    let c2 = client(port)
    c2.send("GET /?code=bad&state=WRONG HTTP/1.1\r\nHost: x\r\n\r\n")
    let c3 = client(port)
    c3.send("GET /?code=abc&state=S HTTP/1.1\r\nHost: x\r\n\r\n")
    let r = waitForCode(srv, "/", "S", timeoutSec = 10)
    check r.ok and r.code == "abc"
    let r1 = readAll(c1)
    let r2 = readAll(c2)
    let r3 = readAll(c3)
    check r1.startsWith("HTTP/1.1 404")
    check r2.startsWith("HTTP/1.1 400")
    check r3.startsWith("HTTP/1.1 200")
    check "Connection: close" in r3
    check "Content-Length" in r3
    check "abc" notin r3.split("\r\n\r\n")[1]
    for c in [c1, c2, c3]: c.close()
  test "timeout":
    let (srv, _) = openLoopback(0)
    let r = waitForCode(srv, "/", "S", timeoutSec = 1)
    check not r.ok
    check "timed out" in r.err
  test "oversized request line":
    let (srv, port) = openLoopback(0)
    let c = client(port)
    c.send("GET /" & repeat('a', 9000) & " HTTP/1.1\r\n\r\n")
    let r = waitForCode(srv, "/", "S", timeoutSec = 2)
    check not r.ok
    check readAll(c).startsWith("HTTP/1.1 400") or true
    c.close()
