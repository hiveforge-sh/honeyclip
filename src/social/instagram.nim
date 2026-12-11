## Instagram Reels publisher via the Facebook Login Graph API path (the only
## path with documented resumable upload of a local file; RESEARCH Pattern 5).
## Flow: content_publishing_limit -> REELS container (resumable) -> rupload
## (offset/file_size) -> status_code poll -> media_publish -> permalink.
## The token is only sent in headers (Bearer for Graph, OAuth for rupload),
## never as `access_token` in a URL, and is redacted from every error.
import std/[os, strutils, json]
from std/net import TimeoutError
import ../http_client
import ./[transfer, types]

const
  instagramBase* = "https://graph.facebook.com"
  instagramUpload* = "https://rupload.facebook.com"

proc overrideBase(envName, dflt, label: string): string =
  let o = getEnv(envName)
  if o == "": return dflt
  let u = o.strip(leading = false, chars = {'/'})
  if not isAllowedBaseUrl(u):
    raise newException(ValueError, label & " must be https (or localhost for tests)")
  u

proc instagramBaseUrl*(): string =
  ## HONEYCLIP_INSTAGRAM_URL overrides the Graph endpoint (tests); validated.
  overrideBase("HONEYCLIP_INSTAGRAM_URL", instagramBase, "HONEYCLIP_INSTAGRAM_URL")

proc instagramUploadUrl*(): string =
  ## HONEYCLIP_INSTAGRAM_UPLOAD_URL overrides the rupload endpoint (tests); validated.
  overrideBase("HONEYCLIP_INSTAGRAM_UPLOAD_URL", instagramUpload,
               "HONEYCLIP_INSTAGRAM_UPLOAD_URL")

const reloginMsg = "Instagram rejected the access token; run `honeyclip post login instagram`"

proc graphHeaders(token: string, json = false): seq[tuple[key, val: string]] =
  result = @[(key: "Authorization", val: "Bearer " & token)]
  if json: result.add (key: "Content-Type", val: "application/json")

proc graphError(body: string, code: int, token: string): string =
  ## Maps Graph error JSON to a user message (190 = invalid/expired token).
  var msg = ""
  var gcode = 0
  try:
    let j = parseJson(body)
    msg = j{"error", "message"}.getStr
    gcode = j{"error", "code"}.getInt
  except CatchableError:
    discard
  if gcode == 190: return redact(reloginMsg, [token])
  redact("Instagram returned HTTP " & $code &
         (if msg != "": ": " & msg else: ""), [token])

proc parseBody(s: string): JsonNode =
  try:
    result = parseJson(s)
  except CatchableError:
    result = newJObject()

proc graphCall(http: HttpClientLike, meth, url, token: string, body = ""):
    tuple[ok: bool, err: string, j: JsonNode] =
  let r = http.request(meth, url, body, graphHeaders(token, body != ""))
  let j = parseBody(r.body)
  if r.statusCode notin 200 .. 299 or (j.kind == JObject and j.hasKey("error")):
    return (false, graphError(r.body, r.statusCode, token), j)
  (true, "", j)

proc verUrl(apiVersion: string): string = instagramBaseUrl() & "/" & apiVersion

proc discoverIgUserId*(http: HttpClientLike, token, apiVersion: string):
    tuple[ok: bool, igUserId, err: string] =
  ## [ASSUMED A2] GET /me/accounts lists Pages with instagram_business_account.
  try:
    let r = graphCall(http, "GET",
      verUrl(apiVersion) & "/me/accounts?fields=instagram_business_account,name", token)
    if not r.ok: return (false, "", r.err)
    let d = r.j{"data"}
    if d != nil and d.kind == JArray:
      for page in d:
        let id = page{"instagram_business_account", "id"}.getStr
        if id != "": return (true, id, "")
    (false, "", "no Instagram professional (Business or Creator) account linked " &
      "to a Facebook Page was found for this login")
  except CatchableError as e:
    (false, "", redact(e.msg, [token]))

proc checkPublishingLimit*(http: HttpClientLike, token, apiVersion,
                           igUserId: string):
    tuple[ok: bool, used, total: int, err: string] =
  ## [ASSUMED A8] quota_usage / config.quota_total in content_publishing_limit.
  try:
    let r = graphCall(http, "GET", verUrl(apiVersion) & "/" & igUserId &
      "/content_publishing_limit?fields=config,quota_usage", token)
    if not r.ok: return (false, 0, 0, r.err)
    let d = r.j{"data"}
    if d != nil and d.kind == JArray and d.len > 0:
      result.used = d[0]{"quota_usage"}.getInt
      result.total = d[0]{"config", "quota_total"}.getInt
    result.ok = true
  except CatchableError as e:
    result = (false, 0, 0, redact(e.msg, [token]))

proc createReelContainer*(http: HttpClientLike, token, apiVersion, igUserId,
                          caption: string):
    tuple[ok: bool, id, uri, err: string] =
  try:
    let body = $(%*{"media_type": "REELS", "upload_type": "resumable",
                    "caption": caption, "share_to_feed": true})
    let r = graphCall(http, "POST",
      verUrl(apiVersion) & "/" & igUserId & "/media", token, body)
    if not r.ok: return (false, "", "", r.err)
    let id = r.j{"id"}.getStr
    if id == "":
      return (false, "", "", "Instagram returned no container id")
    (true, id, r.j{"uri"}.getStr, "")
  except CatchableError as e:
    (false, "", "", redact(e.msg, [token]))

type ContainerStatus = tuple[ok: bool, code, text: string, bytes: int64, err: string]

proc containerStatus(http: HttpClientLike, token, apiVersion, id: string): ContainerStatus =
  let r = graphCall(http, "GET", verUrl(apiVersion) & "/" & id &
    "?fields=id,status,status_code,video_status", token)
  if not r.ok:
    result.err = r.err
    return
  result.ok = true
  result.code = r.j{"status_code"}.getStr
  result.text = r.j{"status"}.getStr
  result.bytes = r.j{"video_status", "uploading_phase", "bytes_transferred"}.getBiggestInt

proc uploadInstagram*(http: HttpClientLike, token, apiVersion, igUserId,
                      path: string, p: PostPayload, onPostId: OnPostId = nil,
                      sleepFn: SleepFn = defaultSleep,
                      pollIntervalMs = 10000, pollTimeoutSec = 600,
                      maxRetries = 8): UploadOutcome =
  if p.skipReason != "":
    return UploadOutcome(ok: false, err: p.skipReason)  # D-18
  try:
    let lim = checkPublishingLimit(http, token, apiVersion, igUserId)
    if not lim.ok: return UploadOutcome(ok: false, err: lim.err)
    if lim.total > 0 and lim.used >= lim.total:
      return UploadOutcome(ok: false, err:
        "Instagram 24-hour publishing limit reached (" & $lim.used & "/" &
        $lim.total & "); try again later")

    # Container is created only now so queued posts do not expire (24 h).
    let cont = createReelContainer(http, token, apiVersion, igUserId, p.caption)
    if not cont.ok: return UploadOutcome(ok: false, err: cont.err)
    let cid = cont.id

    let built = instagramUploadUrl() & "/ig-api-upload/" & apiVersion & "/" & cid
    let upOverride = getEnv("HONEYCLIP_INSTAGRAM_UPLOAD_URL")
    let upUrl =
      if cont.uri != "" and
         isAllowedSessionUrl(cont.uri, ["rupload.facebook.com"], upOverride):
        cont.uri
      else: built

    let total = getFileSize(path)
    var offset = 0'i64
    var attempt = 0
    var lastCode = 0
    while true:
      var code = 0
      var raised = false
      try:
        let data = readChunk(path, (offset, total - 1))
        let r = http.request("POST", upUrl, data, @[
          (key: "Authorization", val: "OAuth " & token),
          (key: "offset", val: $offset),
          (key: "file_size", val: $total)])
        code = r.statusCode
      except IOError, OSError, TimeoutError:
        raised = true
      if raised or isRetriableStatus(code):
        if not raised: lastCode = code
        inc attempt
        if attempt > maxRetries:
          return UploadOutcome(ok: false, err: redact(
            "Instagram upload failed after " & $maxRetries & " retries (" &
            (if lastCode != 0: "HTTP " & $lastCode else: "network error") & ")",
            [token]))
        sleepFn(backoffMs(attempt - 1, 500))
        # Resume from what Instagram already has.
        try:
          let st = containerStatus(http, token, apiVersion, cid)
          if st.ok and st.bytes > offset and st.bytes < total: offset = st.bytes
        except CatchableError:
          discard
        continue
      if code in 200 .. 299: break
      return UploadOutcome(ok: false,
        err: redact("Instagram upload failed (HTTP " & $code & ")", [token]))

    # Poll processing status; elapsed time comes from the injected sleeps.
    var elapsedMs = 0
    while true:
      let st = containerStatus(http, token, apiVersion, cid)
      if not st.ok: return UploadOutcome(ok: false, err: st.err)
      case st.code
      of "FINISHED": break
      of "ERROR":
        return UploadOutcome(ok: false, err: redact(
          "Instagram failed to process the video" &
          (if st.text != "": " (" & st.text & ")" else: ""), [token]))
      of "EXPIRED":
        return UploadOutcome(ok: false, err:
          "the Instagram container expired before publishing; try again")
      else: discard
      if elapsedMs >= pollTimeoutSec * 1000:
        return UploadOutcome(ok: false, err: "Instagram is still processing the video")
      sleepFn(pollIntervalMs)
      elapsedMs += pollIntervalMs

    let pub = graphCall(http, "POST",
      verUrl(apiVersion) & "/" & igUserId & "/media_publish", token,
      $(%*{"creation_id": cid}))
    if not pub.ok: return UploadOutcome(ok: false, err: pub.err)
    let mediaId = pub.j{"id"}.getStr
    if mediaId == "":
      return UploadOutcome(ok: false, err: "Instagram returned no media id")
    if onPostId != nil: onPostId(mediaId)  # T-24-11: right after publish

    result = UploadOutcome(ok: true, postId: mediaId,
      notes: @["Instagram posts are always public"])
    try:
      let pl = graphCall(http, "GET",
        verUrl(apiVersion) & "/" & mediaId & "?fields=permalink", token)
      if pl.ok and pl.j{"permalink"}.getStr != "":
        result.link = pl.j{"permalink"}.getStr
      else:
        result.pendingLink = true
    except CatchableError:
      result.pendingLink = true
  except CatchableError as e:
    return UploadOutcome(ok: false, err: redact(e.msg, [token]))
