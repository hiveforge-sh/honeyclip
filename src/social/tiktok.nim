## TikTok Content Posting API (Direct Post) client behind the HttpClientLike seam.
## Flow: creator_info -> video/init (FILE_UPLOAD) -> chunk PUTs -> status/fetch.
## TikTok reports many errors inside HTTP 200 bodies (error.code != "ok"), so
## every response body is checked, not only the status code.
## The access token is only sent as an Authorization header and is redacted
## from every error message.
import std/[os, strutils, json]
from std/net import TimeoutError
import ../http_client
import ./[transfer, types]

const tiktokBase* = "https://open.tiktokapis.com"

proc tiktokBaseUrl*(): string =
  ## HONEYCLIP_TIKTOK_URL overrides the endpoint (tests); validated.
  let o = getEnv("HONEYCLIP_TIKTOK_URL")
  if o == "": return tiktokBase
  let u = o.strip(leading = false, chars = {'/'})
  if not isAllowedBaseUrl(u):
    raise newException(ValueError,
      "HONEYCLIP_TIKTOK_URL must be https (or localhost for tests)")
  u

proc tiktokLink*(id: string): string =
  ## [ASSUMED] link format; confirm during UAT.
  "https://www.tiktok.com/video/" & id

proc tiktokErrorMessage*(code: string): string =
  case code
  of "unaudited_client_can_only_post_to_private_accounts":
    "TikTok app is unaudited: the posting account must be set to private " &
      "until the app passes TikTok's audit (code " & code & ")"
  of "spam_risk_too_many_posts":
    "TikTok daily post limit reached (spam_risk_too_many_posts); try again tomorrow"
  of "reached_active_user_cap":
    "TikTok app reached its daily active user cap (reached_active_user_cap); try again later"
  of "access_token_invalid", "scope_not_authorized":
    "TikTok rejected the access token (" & code &
      "); run `honeyclip post login tiktok`"
  else:
    "TikTok error " & code

const jsonCt = "application/json; charset=UTF-8"

proc authHeaders(token: string): seq[tuple[key, val: string]] =
  @[(key: "Authorization", val: "Bearer " & token),
    (key: "Content-Type", val: jsonCt)]

proc errCode(j: JsonNode): string =
  ## "" when the body reports ok (or has no error object).
  if j.kind != JObject: return ""
  let c = j{"error", "code"}.getStr
  if c == "ok": "" else: c

type ApiResult = tuple[ok: bool, err: string, j: JsonNode, status: int, code: string]

proc callApi(http: HttpClientLike, url, token, body: string): ApiResult =
  ## POST JSON; maps HTTP errors and 200-with-error bodies to messages.
  let r = http.request("POST", url, body, authHeaders(token))
  var j = newJObject()
  try:
    j = parseJson(r.body)
  except CatchableError:
    discard
  let code = errCode(j)
  if code != "":
    return (false, redact(tiktokErrorMessage(code), [token]), j, r.statusCode, code)
  if r.statusCode notin 200 .. 299:
    return (false, redact("TikTok returned HTTP " & $r.statusCode, [token]), j,
            r.statusCode, "")
  (true, "", j, r.statusCode, "")

proc queryCreatorInfo*(http: HttpClientLike, token: string):
    tuple[ok: bool, err: string, privacyOptions: seq[string],
          maxDurationSec: int, commentDisabled, duetDisabled,
          stitchDisabled: bool] =
  try:
    let r = callApi(http, tiktokBaseUrl() & "/v2/post/publish/creator_info/query/",
                    token, "")
    if not r.ok:
      result.err = r.err
      return
    result.ok = true
    let d = r.j{"data"}
    if d != nil and d.kind == JObject:
      let opts = d{"privacy_level_options"}
      if opts != nil and opts.kind == JArray:
        for o in opts: result.privacyOptions.add o.getStr
      result.maxDurationSec = d{"max_video_post_duration_sec"}.getInt
      result.commentDisabled = d{"comment_disabled"}.getBool
      result.duetDisabled = d{"duet_disabled"}.getBool
      result.stitchDisabled = d{"stitch_disabled"}.getBool
  except CatchableError as e:
    result.ok = false
    result.err = redact(e.msg, [token])

proc choosePrivacyLevel*(requested: Privacy, options: seq[string]):
    tuple[level: string, forced: bool, note: string] =
  case requested
  of prPrivate:
    result = ("SELF_ONLY", false, "")
  of prUnlisted:
    if "MUTUAL_FOLLOW_FRIENDS" in options:
      result = ("MUTUAL_FOLLOW_FRIENDS", false, "")
    else:
      result = ("SELF_ONLY", true,
        "TikTok does not offer a friends-only option for this account; posted as private (SELF_ONLY)")
  of prPublic:
    if "PUBLIC_TO_EVERYONE" in options:
      result = ("PUBLIC_TO_EVERYONE", false, "")
    else:
      result = ("SELF_ONLY", true,
        "The TikTok app is not audited, so only private (SELF_ONLY) posts are allowed; posted as private")

proc buildInitBody*(caption, level: string, size, chunkSize: int64,
                    commentDisabled, duetDisabled, stitchDisabled: bool): JsonNode =
  let chunks = planTiktokChunks(size, chunkSize)
  let cs = if size <= chunkSize: size else: chunkSize
  %*{
    "post_info": {
      "title": caption,
      "privacy_level": level,
      "disable_comment": commentDisabled,
      "disable_duet": duetDisabled,
      "disable_stitch": stitchDisabled},
    "source_info": {
      "source": "FILE_UPLOAD",
      "video_size": size,
      "chunk_size": cs,
      "total_chunk_count": chunks.len}}

proc overrideUrl(): string = getEnv("HONEYCLIP_TIKTOK_URL")

proc chunkHttpError(code: int, token: string): string =
  redact("TikTok upload failed (HTTP " & $code & ")", [token])

proc uploadTiktok*(http: HttpClientLike, token, path: string, p: PostPayload,
                   durationSec: float, onPostId: OnPostId = nil,
                   sleepFn: SleepFn = defaultSleep,
                   chunkSize: int64 = tiktokChunkSize,
                   pollIntervalMs = 5000, pollTimeoutSec = 300,
                   maxRetries = 8): UploadOutcome =
  try:
    let base = tiktokBaseUrl()
    let ci = queryCreatorInfo(http, token)
    if not ci.ok: return UploadOutcome(ok: false, err: ci.err)
    if ci.maxDurationSec > 0 and durationSec > float(ci.maxDurationSec):
      return UploadOutcome(ok: false, err:
        "clip is " & $int(durationSec) & "s but TikTok allows at most " &
        $ci.maxDurationSec & "s for this creator")
    let total = getFileSize(path)
    let pr = choosePrivacyLevel(p.privacy, ci.privacyOptions)
    let body = buildInitBody(p.caption, pr.level, total, chunkSize,
                             ci.commentDisabled, ci.duetDisabled, ci.stitchDisabled)
    let init = callApi(http, base & "/v2/post/publish/video/init/", token, $body)
    if not init.ok: return UploadOutcome(ok: false, err: init.err)
    let publishId = init.j{"data", "publish_id"}.getStr
    let uploadUrl = init.j{"data", "upload_url"}.getStr
    if publishId == "" or uploadUrl == "":
      return UploadOutcome(ok: false, err: "TikTok init returned no publish_id or upload_url")
    if not isAllowedSessionUrl(uploadUrl,
        ["tiktokapis.com", "tiktokcdn.com", "tiktokcdn-us.com", "tiktokv.com"],
        overrideUrl()):
      return UploadOutcome(ok: false,
        err: "TikTok returned an unexpected upload URL; refusing to send the video there")

    # Chunk PUTs.
    let plan = planTiktokChunks(total, chunkSize)
    for c in plan:
      var attempt = 0
      var lastCode = 0
      let data = readChunk(path, c)
      while true:
        var code = 0
        var raised = false
        try:
          let r = http.request("PUT", uploadUrl, data, @[
            (key: "Content-Type", val: "video/mp4"),
            (key: "Content-Range", val: contentRange(c, total))])
          code = r.statusCode
        except IOError, OSError, TimeoutError:
          raised = true
        if raised or isRetriableStatus(code):
          if not raised: lastCode = code
          inc attempt
          if attempt > maxRetries:
            return UploadOutcome(ok: false, err: redact(
              "TikTok upload failed after " & $maxRetries & " retries (" &
              (if lastCode != 0: "HTTP " & $lastCode else: "network error") & ")",
              [token]))
          sleepFn(backoffMs(attempt - 1, 500))
          continue
        if code in [200, 201, 206]:
          break
        return UploadOutcome(ok: false, err: chunkHttpError(code, token))

    if onPostId != nil: onPostId(publishId)

    var o = UploadOutcome(ok: true, postId: publishId)
    if pr.forced:
      o.forcedPrivate = true
      if pr.note != "": o.notes.add pr.note

    # Status polling; elapsed time comes from the injected sleeps.
    # TikTok already has the video (onPostId fired), so a status check that
    # cannot finish never reports failure: transient errors are retried until
    # pollTimeoutSec, anything else ends as "accepted, status unknown"
    # (WR-03). Only an explicit FAILED status is a failure.
    var elapsedMs = 0
    var pollAttempt = 0
    let statusBody = $(%*{"publish_id": publishId})
    proc unknown(o: UploadOutcome, why: string): UploadOutcome =
      result = o
      result.pendingLink = true
      result.notes.add "upload accepted; status unknown (" & why &
        "); check the TikTok app before posting again"
    while true:
      var st: ApiResult
      var transient = false
      var why = ""
      try:
        st = callApi(http, base & "/v2/post/publish/status/fetch/", token, statusBody)
        if not st.ok:
          why = st.err
          transient = isRetriableStatus(st.status) or
            st.code in ["rate_limit_exceeded", "internal_error"]
      except CatchableError as e:
        why = redact("status check failed: " & e.msg, [token])
        transient = true
      if why != "":
        if not transient:
          return unknown(o, why)
        if elapsedMs >= pollTimeoutSec * 1000:
          return unknown(o, why)
        # Unscaled, so the elapsed count stays honest whatever the retry scale.
        let wait = max(min(pollIntervalMs shl min(pollAttempt, 4), 30_000), 1)
        inc pollAttempt
        sleepFn(wait)
        elapsedMs += wait
        continue
      pollAttempt = 0
      let status = st.j{"data", "status"}.getStr
      if status == "PUBLISH_COMPLETE":
        let ids = st.j{"data", "publicaly_available_post_id"}
        if ids != nil and ids.kind == JArray and ids.len > 0:
          let first = ids[0]
          o.link = tiktokLink(if first.kind == JString: first.getStr else: $first)
        else:
          o.pendingLink = true
          o.notes.add "published; the link appears after TikTok's review"
        return o
      if status == "FAILED":
        let reason = st.j{"data", "fail_reason"}.getStr
        return UploadOutcome(ok: false, postId: publishId, err: redact(
          "TikTok failed to publish the video" &
          (if reason != "": " (" & reason & ")" else: ""), [token]))
      if elapsedMs >= pollTimeoutSec * 1000:
        o.pendingLink = true
        o.notes.add "still processing; check the TikTok app"
        return o
      sleepFn(pollIntervalMs)
      elapsedMs += pollIntervalMs
  except CatchableError as e:
    return UploadOutcome(ok: false, err: redact(e.msg, [token]))
