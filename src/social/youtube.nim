## YouTube Data API v3 resumable-upload client behind the HttpClientLike seam.
## T-22-02 style: the access token is only sent as an Authorization header;
## it is never logged and error text is passed through redact().
import std/[os, strutils, json, parseutils]
from std/net import TimeoutError
import ../http_client
import ./[transfer, types]

const youtubeBase* = "https://www.googleapis.com"

proc youtubeBaseUrl*(): string =
  ## HONEYCLIP_YOUTUBE_URL overrides the endpoint (tests); validated.
  let o = getEnv("HONEYCLIP_YOUTUBE_URL")
  if o == "": return youtubeBase
  let u = o.strip(leading = false, chars = {'/'})
  if not isAllowedBaseUrl(u):
    raise newException(ValueError,
      "HONEYCLIP_YOUTUBE_URL must be https (or localhost for tests)")
  u

proc youtubeLink*(id: string): string = "https://youtu.be/" & id

proc buildVideoResource*(p: PostPayload, categoryId: string): JsonNode =
  var tags = newJArray()
  for t in p.tags: tags.add %t
  let status = newJObject()
  if p.publishAt != "":
    status["privacyStatus"] = %"private"
    status["publishAt"] = %p.publishAt
  else:
    status["privacyStatus"] = %($p.privacy)
  status["selfDeclaredMadeForKids"] = %false
  result = %*{
    "snippet": {"title": p.title, "description": p.description,
                "tags": tags, "categoryId": categoryId},
    "status": status}

type InitResult = tuple[ok: bool, sessionUrl, err: string]

proc googleReason(body: string): string =
  try:
    let j = parseJson(body)
    let e = j{"error"}
    if e != nil:
      let errs = e{"errors"}
      if errs != nil and errs.kind == JArray and errs.len > 0:
        return errs[0]{"reason"}.getStr
      return e{"status"}.getStr
  except CatchableError:
    discard
  ""

proc httpError(code: int, body, token: string): string =
  let reason = googleReason(body)
  var msg: string
  if code == 401:
    msg = "YouTube rejected the access token (HTTP 401); run `honeyclip post login youtube`"
  elif code == 403 and reason in ["quotaExceeded", "uploadLimitExceeded", "dailyLimitExceeded", "rateLimitExceeded"]:
    msg = "YouTube quota exceeded (HTTP 403, " & reason & "); try again later"
  else:
    msg = "YouTube returned HTTP " & $code
    if reason != "": msg.add " (" & reason & ")"
  redact(msg, [token])

proc overrideUrl(): string = getEnv("HONEYCLIP_YOUTUBE_URL")

proc initiate(http: HttpClientLike, token, path: string, p: PostPayload,
              categoryId: string): InitResult =
  let url = youtubeBaseUrl() &
    "/upload/youtube/v3/videos?uploadType=resumable&part=snippet,status"
  let r = http.request("POST", url, $buildVideoResource(p, categoryId), @[
    (key: "Authorization", val: "Bearer " & token),
    (key: "Content-Type", val: "application/json; charset=UTF-8"),
    (key: "X-Upload-Content-Length", val: $getFileSize(path)),
    (key: "X-Upload-Content-Type", val: "video/mp4")])
  if r.statusCode notin 200 .. 299:
    return (false, "", httpError(r.statusCode, r.body, token))
  let loc = headerValue(r.headers, "location")
  if loc == "":
    return (false, "", "YouTube returned no upload session URL")
  if not isAllowedSessionUrl(loc, ["googleapis.com"], overrideUrl()):
    return (false, "", "YouTube returned an unexpected upload URL; refusing to send the video there")
  (true, loc, "")

proc rangeNext(headers: seq[tuple[key, val: string]]): int64 =
  ## Next byte to send from a 308 Range header ("bytes=0-N"); none = 0.
  let h = headerValue(headers, "range")
  let dash = h.rfind('-')
  if h == "" or dash < 0: return 0
  var last: int
  if parseInt(h[dash + 1 .. ^1].strip, last) == 0: return 0
  int64(last) + 1

proc uploadYoutube*(http: HttpClientLike, token, path: string, p: PostPayload,
                    categoryId = "22", onPostId: OnPostId = nil,
                    sleepFn: SleepFn = defaultSleep,
                    chunkSize: int64 = googleChunkSize,
                    maxRetries = 8): UploadOutcome =
  try:
    let total = getFileSize(path)
    discard planGoogleChunks(total, chunkSize)  # validates size / alignment
    var restarted = false
    var init = initiate(http, token, path, p, categoryId)
    if not init.ok: return UploadOutcome(ok: false, err: init.err)
    var session = init.sessionUrl
    var offset = 0'i64
    var attempt = 0
    var needQuery = false
    var lastCode = 0
    while true:
      var code = 0
      var resp: HttpResponseEx
      var raised = false
      try:
        if needQuery:
          resp = http.request("PUT", session, "", @[
            (key: "Authorization", val: "Bearer " & token),
            (key: "Content-Range", val: "bytes */" & $total)])
        else:
          let last = min(offset + chunkSize, total) - 1
          let c: Chunk = (offset, last)
          resp = http.request("PUT", session, readChunk(path, c), @[
            (key: "Authorization", val: "Bearer " & token),
            (key: "Content-Type", val: "video/mp4"),
            (key: "Content-Range", val: contentRange(c, total))])
        code = resp.statusCode
      except IOError, OSError, TimeoutError:
        raised = true
      if raised or isRetriableStatus(code):
        if not raised: lastCode = code
        inc attempt
        if attempt > maxRetries:
          return UploadOutcome(ok: false, err: redact(
            "YouTube upload failed after " & $maxRetries & " retries (" &
            (if lastCode != 0: "HTTP " & $lastCode else: "network error") & ")", [token]))
        sleepFn(backoffMs(attempt - 1, 500))
        needQuery = true
        continue
      if code == 308:
        attempt = 0
        needQuery = false
        offset = rangeNext(resp.headers)
        continue
      if code in [200, 201]:
        let j = try: parseJson(resp.body) except CatchableError: newJObject()
        let id = j{"id"}.getStr
        if id == "":
          return UploadOutcome(ok: false, err: "YouTube accepted the upload but returned no video id")
        if onPostId != nil: onPostId(id)
        var o = UploadOutcome(ok: true, postId: id, link: youtubeLink(id))
        let got = j{"status", "privacyStatus"}.getStr
        if p.publishAt == "" and got != "" and got != $p.privacy:
          if got == "private" and p.privacy != prPrivate: o.forcedPrivate = true
          o.notes.add "YouTube kept this video " & got & " (requested " & $p.privacy & ")"
        return o
      if code in [404, 410]:
        if restarted:
          return UploadOutcome(ok: false, err: redact(
            "YouTube upload session expired twice (HTTP " & $code & ")", [token]))
        restarted = true
        init = initiate(http, token, path, p, categoryId)
        if not init.ok: return UploadOutcome(ok: false, err: init.err)
        session = init.sessionUrl
        offset = 0
        attempt = 0
        needQuery = false
        continue
      return UploadOutcome(ok: false, err: httpError(code, resp.body, token))
  except CatchableError as e:
    return UploadOutcome(ok: false, err: redact(e.msg, [token]))
