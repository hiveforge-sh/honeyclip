## OAuth token lifecycle for social posting (D-02, D-03, D-04): code exchange,
## refresh with rotation safety, revoke, ensureAccessToken and runLogin.
## Secrets travel only in POST bodies; printed text and errors are redacted.

import std/[json, uri, os, net, browsers]
import ../http_client
import ../config
import ./[types, oauth, tokens, filelock, transfer, instagram]

const
  formType = "application/x-www-form-urlencoded"
  igDefaultLifeSec = 60'i64 * 24 * 3600
  igRefreshWindowSec = 7'i64 * 24 * 3600
  httpTimeoutSec* = 300
    ## Timeout of the client `honeyclip post` builds (timeoutMs = 300_000).
  tokenLockStaleSec* = 2 * httpTimeoutSec + 30
    ## Above the worst case of a refresh (up to two requests), so a slow but
    ## live refresh is never treated as stale and broken by another process.
  tokenLockWaitMs* = 30_000

type
  LoginOptions* = object
    platform*: Platform
    account*: string
    noBrowser*, paste*: bool
    timeoutSec*: int

proc reloginHint(p: Platform): string =
  "run `honeyclip post login " & $p & "`"

proc formBody(fields: openArray[(string, string)]): string =
  var q: seq[(string, string)]
  for (k, v) in fields:
    if v.len > 0 or k in ["code", "grant_type"]: q.add (k, v)
  encodeQuery(q)

proc tokenError(p: Platform, status: int, j: JsonNode, secrets: seq[string]): string =
  ## HTTP code + OAuth error code only; never the response body.
  var code = ""
  var fbCode = 0
  if j != nil and j.kind == JObject and j.hasKey("error"):
    let e = j["error"]
    if e.kind == JString: code = e.getStr
    elif e.kind == JObject:
      code = e{"type"}.getStr
      fbCode = e{"code"}.getInt
  if code == "invalid_grant" or fbCode == 190 or status == 401:
    return "login expired or revoked for " & platformLabel(p) & ": " &
      reloginHint(p)
  var msg = platformLabel(p) & " token request failed (HTTP " & $status
  if code.len > 0: msg &= ", " & code
  msg &= ")"
  redact(msg, secrets)

proc secretsOf(clientSecret, a, b, c: string): seq[string] =
  @[clientSecret, a, b, c]

proc postForm(http: HttpClientLike, url: string, fields: openArray[(string, string)]
             ): tuple[status: int, j: JsonNode] =
  ## request() never follows redirects, so a 3xx from the token endpoint comes
  ## back as an error status and the body (client_secret, refresh_token, code,
  ## code_verifier) is never re-sent to the Location host (WR-11).
  let r = http.request("POST", url, formBody(fields),
                       @[(key: "Content-Type", val: formType)])
  if r.statusCode in 300 .. 399:
    return (r.statusCode, nil)
  var j: JsonNode = nil
  try:
    j = parseJson(r.body)
  except CatchableError:
    discard
  (r.statusCode, j)

proc recFromResponse(j: JsonNode, nowUnix: int64, old: TokenRecord,
                     p: Platform): TokenRecord =
  result = old
  result.accessToken = j{"access_token"}.getStr
  let rt = j{"refresh_token"}.getStr
  if rt.len > 0: result.refreshToken = rt
  result.obtainedAt = nowUnix
  let ex = j{"expires_in"}.getBiggestInt
  if ex > 0: result.expiresAt = nowUnix + ex
  elif p == pInstagram: result.expiresAt = nowUnix + igDefaultLifeSec
  let rex = j{"refresh_expires_in"}.getBiggestInt
  if rex > 0: result.refreshExpiresAt = nowUnix + rex
  if j{"scope"}.getStr.len > 0: result.scope = j{"scope"}.getStr
  if j{"open_id"}.getStr.len > 0: result.openId = j{"open_id"}.getStr

proc igLongLived(http: HttpClientLike, a: PlatformAuth, clientId, clientSecret,
                 shortToken: string, nowUnix: int64, old: TokenRecord
                ): tuple[ok: bool, rec: TokenRecord, err: string] =
  ## [ASSUMED A2] Meta fb_exchange_token, posted in the BODY (never in a URL).
  let (st, j) = postForm(http, a.tokenUrl, [
    ("grant_type", "fb_exchange_token"), ("client_id", clientId),
    ("client_secret", clientSecret), ("fb_exchange_token", shortToken)])
  if st notin 200 .. 299 or j == nil or j{"access_token"}.getStr.len == 0 or
     j.hasKey("error"):
    return (false, old, tokenError(pInstagram, st, j,
      secretsOf(clientSecret, shortToken, "", "")))
  (true, recFromResponse(j, nowUnix, old, pInstagram), "")

proc exchangeCode*(http: HttpClientLike, a: PlatformAuth, clientId, clientSecret,
                   code, verifier, redirectUri: string, nowUnix: int64
                  ): tuple[ok: bool, rec: TokenRecord, err: string] =
  let secrets = secretsOf(clientSecret, code, verifier, "")
  try:
    var fields: seq[(string, string)] = @[("grant_type", "authorization_code"),
      ("code", code), ("redirect_uri", redirectUri),
      (a.clientIdParam, clientId)]
    if clientSecret.len > 0: fields.add ("client_secret", clientSecret)
    if a.pkce and verifier.len > 0: fields.add ("code_verifier", verifier)
    let (st, j) = postForm(http, a.tokenUrl, fields)
    if st notin 200 .. 299 or j == nil or j.kind != JObject or
       j{"access_token"}.getStr.len == 0 or j.hasKey("error"):
      return (false, TokenRecord(), tokenError(a.platform, st, j, secrets))
    let rec = recFromResponse(j, nowUnix, TokenRecord(), a.platform)
    if a.platform == pInstagram:
      return igLongLived(http, a, clientId, clientSecret, rec.accessToken,
                         nowUnix, rec)
    (true, rec, "")
  except CatchableError as e:
    (false, TokenRecord(), redact("token request failed: " & e.msg, secrets))

proc refreshAccessToken*(http: HttpClientLike, a: PlatformAuth, clientId,
                         clientSecret: string, rec: TokenRecord, nowUnix: int64
                        ): tuple[ok: bool, rec: TokenRecord, err: string] =
  let secrets = secretsOf(clientSecret, rec.accessToken, rec.refreshToken, "")
  try:
    if a.platform == pInstagram:
      if rec.expiresAt > 0 and rec.expiresAt <= nowUnix:
        return (false, rec, "Instagram token expired: " & reloginHint(pInstagram))
      if rec.expiresAt > 0 and rec.expiresAt - nowUnix >= igRefreshWindowSec:
        return (true, rec, "")
      return igLongLived(http, a, clientId, clientSecret, rec.accessToken,
                         nowUnix, rec)
    if rec.refreshToken.len == 0:
      return (false, rec, "no refresh token stored: " & reloginHint(a.platform))
    var fields: seq[(string, string)] = @[("grant_type", "refresh_token"),
      ("refresh_token", rec.refreshToken), (a.clientIdParam, clientId)]
    if clientSecret.len > 0: fields.add ("client_secret", clientSecret)
    let (st, j) = postForm(http, a.tokenUrl, fields)
    if st notin 200 .. 299 or j == nil or j.kind != JObject or
       j{"access_token"}.getStr.len == 0 or j.hasKey("error"):
      return (false, rec, tokenError(a.platform, st, j, secrets))
    # YouTube omits refresh_token (old kept); TikTok rotates (new replaces).
    (true, recFromResponse(j, nowUnix, rec, a.platform), "")
  except CatchableError as e:
    (false, rec, redact("token refresh failed: " & e.msg, secrets))

proc revokeToken*(http: HttpClientLike, a: PlatformAuth, token: string): bool =
  ## Best effort; the caller ignores failure. Instagram has no revoke endpoint.
  if a.revokeUrl.len == 0 or token.len == 0: return true
  try:
    # No redirects: a 3xx is a failure and the token is not re-sent (WR-11).
    let r = http.request("POST", a.revokeUrl, encodeQuery([("token", token)]),
                         @[(key: "Content-Type", val: formType)])
    r.statusCode in 200 .. 299
  except CatchableError:
    false

# ------------------------------------------------------------ token-store lock

proc tokenLockPath*(storePath: string): string = storePath & ".lock.d"

proc withTokenLock*(storePath: string, body: proc() {.closure.},
                    sleepFn: SleepFn = defaultSleep) =
  ## Serialise a load-modify-save of the token file (login, logout, refresh),
  ## so a concurrent refresh's rotated token is never overwritten.
  let lock = tokenLockPath(storePath)
  let dir = parentDir(storePath)
  if dir.len > 0: createDir(dir)
  if not acquireLock(lock, tokenLockStaleSec, tokenLockWaitMs, sleepFn):
    raise newException(IOError,
      "another honeyclip process is updating tokens; try again")
  try:
    body()
  finally:
    releaseLock(lock)

# ------------------------------------------------------------ ensureAccessToken

proc ensureAccessToken*(http: HttpClientLike, p: Platform, account: string,
                        nowUnix: int64, storePath = "",
                        sleepFn: SleepFn = defaultSleep): TokenResult =
  let envTok = resolveTokenOverride($p)
  if envTok.len > 0:
    return (true, envTok, "env", TokenRecord(accessToken: envTok), "")
  let path = if storePath.len == 0: socialTokensPath() else: storePath
  if path.len == 0:
    result.err = "cannot locate the token file; " & reloginHint(p)
    return
  let noAcct = "no " & platformLabel(p) & " account" &
    (if account.len > 0: " '" & account & "'" else: "") & "; run honeyclip post login " & $p
  var store: TokenStore
  try:
    store = loadTokenStore(path)
  except CatchableError as e:
    result.err = e.msg
    return
  var got = getAccount(store, p, account)
  if not got.found:
    result.err = noAcct
    return
  proc fresh(r: TokenRecord): bool = r.expiresAt == 0 or r.expiresAt - 60 > nowUnix
  if fresh(got.rec):
    return (true, got.rec.accessToken, got.name, got.rec, "")
  let lockPath = tokenLockPath(path)
  if not acquireLock(lockPath, tokenLockStaleSec, tokenLockWaitMs, sleepFn):
    result.err = "another honeyclip process is refreshing tokens; try again"
    return
  try:
    store = loadTokenStore(path)          # may have been refreshed meanwhile
    got = getAccount(store, p, account)
    if not got.found:
      result.err = noAcct
      return
    if fresh(got.rec):
      return (true, got.rec.accessToken, got.name, got.rec, "")
    let (cid, csec) = resolveSocialClient($p)
    let a = authFor(p, resolveInstagramApiVersion())
    let r = refreshAccessToken(http, a, cid, csec, got.rec, nowUnix)
    if not r.ok:
      result.err = r.err
      return
    # Persist the (possibly rotated) record BEFORE the token is used.
    putAccount(store, p, got.name, r.rec)
    saveTokenStore(store)
    return (true, r.rec.accessToken, got.name, r.rec, "")
  except CatchableError as e:
    result.err = redact(e.msg, [got.rec.accessToken, got.rec.refreshToken])
  finally:
    releaseLock(lockPath)

# ------------------------------------------------------------------- runLogin

type WaitFn* = proc(srv: Socket, expectedPath, expectedState: string,
                    timeoutSec: int): tuple[ok: bool, code, err: string]

proc credHint(p: Platform): string =
  case p
  of pYoutube:
    "set HONEYCLIP_YOUTUBE_CLIENT_ID (and HONEYCLIP_YOUTUBE_CLIENT_SECRET) or `clientId` under [youtube] in config.toml; see the README"
  of pTiktok:
    "set HONEYCLIP_TIKTOK_CLIENT_KEY (and HONEYCLIP_TIKTOK_CLIENT_SECRET) or `clientKey` under [tiktok] in config.toml; see the README"
  of pInstagram:
    "set HONEYCLIP_INSTAGRAM_APP_ID (and HONEYCLIP_INSTAGRAM_APP_SECRET) or `appId` under [instagram] in config.toml; see the README"

proc finishLogin(http: HttpClientLike, a: PlatformAuth, p: Platform, account,
                 clientId, clientSecret, code, verifier, redirectUri: string,
                 nowUnix: int64, storePath: string, echoFn: proc(s: string)
                ): tuple[ok: bool, err: string] =
  let secrets = @[clientSecret, code, verifier]
  let ex = exchangeCode(http, a, clientId, clientSecret, code, verifier,
                        redirectUri, nowUnix)
  if not ex.ok: return (false, ex.err)
  var rec = ex.rec
  if p == pInstagram:
    let d = discoverIgUserId(http, rec.accessToken, resolveInstagramApiVersion())
    if not d.ok:
      return (false, "Instagram login needs a professional (Business or " &
        "Creator) account linked to a Facebook Page: " &
        redact(d.err, secrets & @[rec.accessToken]))
    rec.igUserId = d.igUserId
  try:
    let path = if storePath.len == 0: socialTokensPath() else: storePath
    if path.len == 0:
      return (false, "cannot locate the token file")
    withTokenLock(path, proc() =
      var store = loadTokenStore(path)     # re-read under the lock
      putAccount(store, p, account, rec)
      saveTokenStore(store))
  except CatchableError as e:
    return (false, redact(e.msg, secrets & @[rec.accessToken, rec.refreshToken]))
  echoFn("Logged in to " & platformLabel(p) & " as account '" & account & "'")
  (true, "")

proc isLoopbackUri(u: string): bool =
  try:
    let h = parseUri(u).hostname
    h in ["127.0.0.1", "localhost", "[::1]", "::1"]
  except CatchableError:
    false

proc runLogin*(http: HttpClientLike, o: LoginOptions, nowUnix: int64,
               echoFn: proc(s: string) = nil,
               readLineFn: proc(): string = nil,
               openBrowserFn: proc(url: string) = nil,
               waitFn: WaitFn = nil, storePath = ""
              ): tuple[ok: bool, err: string] =
  let p = o.platform
  let say = if echoFn != nil: echoFn
            else: (proc(s: string) =
                     echo s
                     flushFile(stdout))
  let account = if o.account.len == 0: "default" else: o.account
  if not validAccountName(account):
    return (false, "invalid account name (use 1-64 letters, digits, '_', '.', '-')")
  let (cid, csec) = resolveSocialClient($p)
  if cid.len == 0 or (p != pYoutube and csec.len == 0):
    return (false, "missing client credentials for " & platformLabel(p) &
      "; " & credHint(p))
  let a = authFor(p, resolveInstagramApiVersion())
  let state = randomToken(24)
  let verifier = if a.pkce: pkceVerifier() else: ""
  let challenge = if a.pkce: challengeS256(verifier, a.pkceHex) else: ""
  let (cfgPort, cfgUri) = resolveRedirect($p)
  var paste = o.paste
  var srv: Socket = nil
  var port = cfgPort
  var redirect = ""
  var expectedPath = a.redirectPath
  if cfgUri.len > 0 and not isLoopbackUri(cfgUri):
    if not paste: say("Configured redirect URI is not a loopback address; " &
                      "paste the final URL or code after logging in.")
    paste = true
  elif cfgUri.len > 0:
    expectedPath = parseUri(cfgUri).path
    if expectedPath.len == 0: expectedPath = "/"
  if not paste:
    try:
      let lb = openLoopback(port)
      srv = lb.sock
      port = lb.port
    except CatchableError:
      say("Could not listen on the local redirect port; falling back to paste mode.")
      paste = true
  if paste and port == 0: port = 8976
  redirect = redirectUriFor(p, port, cfgUri)
  let url = buildAuthorizeUrl(a, cid, redirect, state, challenge)
  say("Open this URL to log in:")
  say(url)
  let noBrowser = o.noBrowser or getEnv("HONEYCLIP_NO_BROWSER") == "1"
  if not noBrowser and not paste:
    try:
      if openBrowserFn != nil: openBrowserFn(url) else: openDefaultBrowser(url)
    except CatchableError:
      say("Could not open a browser; open the URL above manually.")
  var code = ""
  try:
    if paste:
      say("After approving, paste the full redirect URL (or the code) here:")
      let line = if readLineFn != nil: readLineFn() else: stdin.readLine()
      let pr = parsePasted(line, state)
      if not pr.ok:
        return (false, redact("login failed: " & pr.err, @[csec, verifier, state]))
      if not pr.stateVerified:
        say("Note: the state could not be verified for a pasted bare code.")
      code = pr.code
    else:
      let to = if o.timeoutSec > 0: o.timeoutSec else: 300
      let wr = if waitFn != nil: waitFn(srv, expectedPath, state, to)
               else: waitForCode(srv, expectedPath, state, to)
      if not wr.ok:
        return (false, "login failed: " & redact(
          (if wr.err.len > 0: wr.err else: "no authorization code received"),
          @[csec, verifier, state]))
      code = wr.code
  finally:
    if srv != nil:
      try: srv.close() except CatchableError: discard
  finishLogin(http, a, p, account, cid, csec, code, verifier, redirect,
              nowUnix, storePath, say)
