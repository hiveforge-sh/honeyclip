## Network-free half of OAuth browser login (D-02): per-platform parameters,
## PKCE + state, authorize URL, callback/paste parsing, loopback listener.
## Token exchange lives elsewhere. Request targets and codes are never logged.

import std/[base64, strutils, sysrand, uri, os, net, nativesockets, times]
import checksums/sha2
import ../http_client
import ./types

type
  PlatformAuth* = object
    platform*: Platform
    authorizeUrl*, tokenUrl*, revokeUrl*, clientIdParam*, scope*,
      redirectPath*: string
    pkce*, pkceHex*: bool
    extraParams*: seq[tuple[key, val: string]]

  CallbackKind* = enum
    ckOk, ckWrongPath, ckBadState, ckError, ckMissingCode, ckBadRequest

proc applyOverride(url, envName: string): string =
  ## Replace scheme+host+port of `url` with the validated env override (tests only).
  result = url
  let ov = getEnv(envName).strip(leading = false, chars = {'/'})
  if ov.len == 0: return
  if not isAllowedBaseUrl(ov):
    raise newException(ValueError, envName & " must be https or loopback http")
  let schemeEnd = url.find("://")
  let pathStart = url.find('/', schemeEnd + 3)
  result = ov & (if pathStart >= 0: url[pathStart .. ^1] else: "")

proc authFor*(p: Platform, apiVersion = "v23.0"): PlatformAuth =
  case p
  of pYoutube:
    result = PlatformAuth(platform: p,
      authorizeUrl: "https://accounts.google.com/o/oauth2/v2/auth",
      tokenUrl: "https://oauth2.googleapis.com/token",
      revokeUrl: "https://oauth2.googleapis.com/revoke",
      clientIdParam: "client_id",
      scope: "https://www.googleapis.com/auth/youtube.upload",
      redirectPath: "/", pkce: true, pkceHex: false,
      extraParams: @[("access_type", "offline"), ("prompt", "consent")])
  of pTiktok:
    # ASSUMED A1: token/revoke endpoints (RESEARCH A1)
    result = PlatformAuth(platform: p,
      authorizeUrl: "https://www.tiktok.com/v2/auth/authorize/",
      tokenUrl: "https://open.tiktokapis.com/v2/oauth/token/",
      revokeUrl: "https://open.tiktokapis.com/v2/oauth/revoke/",
      clientIdParam: "client_key", scope: "video.publish",
      redirectPath: "/callback/", pkce: true, pkceHex: true)
  of pInstagram:
    # ASSUMED A2 (token endpoint) and A8 (scopes), see RESEARCH.
    result = PlatformAuth(platform: p,
      authorizeUrl: "https://www.facebook.com/" & apiVersion & "/dialog/oauth",
      tokenUrl: "https://graph.facebook.com/" & apiVersion & "/oauth/access_token",
      revokeUrl: "",
      clientIdParam: "client_id",
      scope: "instagram_basic,instagram_content_publish,pages_show_list,pages_read_engagement",
      redirectPath: "/callback/", pkce: false, pkceHex: false)
  let envName = "HONEYCLIP_" & toUpperAscii($p) & "_AUTH_URL"
  result.authorizeUrl = applyOverride(result.authorizeUrl, envName)
  result.tokenUrl = applyOverride(result.tokenUrl, envName)
  if result.revokeUrl.len > 0:
    result.revokeUrl = applyOverride(result.revokeUrl, envName)

proc b64url(s: openArray[byte]): string =
  base64.encode(s, safe = true).strip(leading = false, chars = {'='})

proc randomToken*(nBytes = 32): string =
  b64url(urandom(nBytes))

proc pkceVerifier*(): string = randomToken(32)

proc challengeS256*(verifier: string, hex: bool): string =
  var st = initSha_256()
  st.update(verifier)
  let d = st.digest()
  if hex: ($d).toLowerAscii()
  else:
    var bs = newSeq[byte](d.len)
    for i in 0 ..< d.len: bs[i] = byte(d[i])
    b64url(bs)

proc constantTimeEq*(a, b: string): bool =
  if a.len != b.len: return false
  var diff = 0
  for i in 0 ..< a.len:
    diff = diff or (ord(a[i]) xor ord(b[i]))
  diff == 0

proc buildAuthorizeUrl*(a: PlatformAuth, clientId, redirectUri, state,
                        challenge: string): string =
  var q: seq[(string, string)] = @[
    ("response_type", "code"), (a.clientIdParam, clientId),
    ("redirect_uri", redirectUri), ("scope", a.scope), ("state", state)]
  if a.pkce and challenge.len > 0:
    q.add ("code_challenge", challenge)
    q.add ("code_challenge_method", "S256")
  for (k, v) in a.extraParams: q.add (k, v)
  a.authorizeUrl & "?" & encodeQuery(q)

proc redirectUriFor*(p: Platform, port: int, configuredUri: string): string =
  if configuredUri.len > 0: return configuredUri
  "http://127.0.0.1:" & $port & authFor(p).redirectPath

proc queryValue(query, key: string): (bool, string) =
  for (k, v) in decodeQuery(query):
    if k == key: return (true, v)
  (false, "")

proc parseCallbackTarget*(target, expectedPath, expectedState: string
                         ): tuple[kind: CallbackKind, code, err: string] =
  var u: Uri
  try:
    u = parseUri(target)
  except CatchableError:
    return (ckBadRequest, "", "")
  if u.path != expectedPath:
    return (ckWrongPath, "", "")
  let (hasState, state) = queryValue(u.query, "state")
  if not hasState or not constantTimeEq(state, expectedState):
    return (ckBadState, "", "")
  let (hasErr, err) = queryValue(u.query, "error")
  if hasErr: return (ckError, "", err)
  let (hasCode, code) = queryValue(u.query, "code")
  if not hasCode or code.len == 0: return (ckMissingCode, "", "")
  (ckOk, code, "")

proc parsePasted*(input, expectedState: string
                 ): tuple[ok: bool, code, err: string, stateVerified: bool] =
  let s = input.strip()
  if s.len == 0 or s.len > 4096:
    return (false, "", "pasted input empty or too long", false)
  if s.startsWith("http://") or s.startsWith("https://"):
    var u: Uri
    try:
      u = parseUri(s)
    except CatchableError:
      return (false, "", "could not parse pasted URL", false)
    let (hasState, state) = queryValue(u.query, "state")
    if not hasState or not constantTimeEq(state, expectedState):
      return (false, "", "state mismatch in pasted URL", false)
    let (hasErr, err) = queryValue(u.query, "error")
    if hasErr: return (false, "", err, true)
    let (hasCode, code) = queryValue(u.query, "code")
    if not hasCode or code.len == 0:
      return (false, "", "no code in pasted URL", true)
    return (true, code, "", true)
  for c in s:
    if c in Whitespace:
      return (false, "", "pasted code contains whitespace", false)
  (true, s, "", false)

proc openLoopback*(port: int): tuple[sock: Socket, port: int] =
  let srv = newSocket()
  srv.setSockOpt(OptReuseAddr, true)
  srv.bindAddr(Port(port), "127.0.0.1")
  srv.listen(8)
  let (_, p) = srv.getLocalAddr()
  (srv, int(p))

const
  maxLine = 8192
  maxHeaders = 8192

proc reply(client: Socket, status, text: string) =
  let body = "<html><body>" & text & "</body></html>"
  try:
    client.send("HTTP/1.1 " & status & "\r\nContent-Type: text/html; charset=utf-8\r\n" &
                "Content-Length: " & $body.len & "\r\nConnection: close\r\n\r\n" & body)
  except CatchableError:
    discard

proc waitForCode*(srv: Socket, expectedPath, expectedState: string,
                  timeoutSec = 300, readTimeoutMs = 5000
                 ): tuple[ok: bool, code, err: string] =
  let deadline = epochTime() + timeoutSec.float
  result = (false, "", "timed out waiting for the browser login")
  try:
    while epochTime() < deadline:
      var fds = @[srv.getFd]
      if selectRead(fds, 1000) <= 0: continue
      var client: Socket
      try:
        srv.accept(client)
      except CatchableError:
        continue
      try:
        var line = ""
        try:
          client.readLine(line, timeout = readTimeoutMs, maxLength = maxLine)
        except CatchableError:
          continue
        if line.len >= maxLine:
          reply(client, "400 Bad Request", "Bad request.")
          continue
        # drain headers, capped
        var total = 0
        try:
          while total < maxHeaders:
            var h = ""
            client.readLine(h, timeout = readTimeoutMs, maxLength = maxLine)
            if h.len == 0 or h == "\r\L": break
            total += h.len
        except CatchableError:
          discard
        let parts = line.splitWhitespace()
        if parts.len < 2 or parts[0] != "GET":
          reply(client, "400 Bad Request", "Bad request.")
          continue
        let r = parseCallbackTarget(parts[1], expectedPath, expectedState)
        case r.kind
        of ckOk:
          reply(client, "200 OK", "Login complete. You can close this tab.")
          return (true, r.code, "")
        of ckError:
          reply(client, "200 OK", "Login was not completed. You can close this tab.")
          return (false, "", r.err)
        of ckWrongPath:
          reply(client, "404 Not Found", "Not found.")
        of ckBadState, ckMissingCode, ckBadRequest:
          reply(client, "400 Bad Request", "Bad request.")
      finally:
        client.close()
  finally:
    srv.close()
