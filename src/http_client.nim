## HTTP client abstraction for honeyclip
##
## Provides HttpClientLike interface with a real (stdlib) implementation and
## a MockHttpClient for unit testing without hitting the real network.
##
## RealHttpClient delegates to std/httpclient (sync).
## MockHttpClient lets tests register fixed responses keyed by (method, urlSubstring)
## and asserts call count.

import std/[httpclient, tables, strutils, uri]

type
  HttpResponse* = tuple[statusCode: int, body: string]
  HttpResponseEx* = tuple[statusCode: int, body: string,
                          headers: seq[tuple[key, val: string]]]

  HttpClientLike* = ref object of RootObj

  RealHttpClient* = ref object of HttpClientLike
    inner*: HttpClient
    timeoutMs*: int

  MockResponseKey = tuple[meth: string, urlSubstring: string]

  MockHttpClient* = ref object of HttpClientLike
    responses: Table[MockResponseKey, HttpResponse]
    calls*: seq[tuple[meth: string, url: string, body: string]]
    lastHeaders*: seq[tuple[key, val: string]]
    requests*: seq[tuple[meth: string, url: string, body: string,
                         headers: seq[tuple[key, val: string]]]]
    responsesEx: Table[MockResponseKey, HttpResponseEx]
    queue: Table[MockResponseKey, seq[HttpResponseEx]]

method get*(c: HttpClientLike, url: string,
            extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse {.base.} =
  raise newException(CatchableError, "abstract")

method post*(c: HttpClientLike, url: string, body: string,
             contentType: string = "application/json",
             extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse {.base.} =
  raise newException(CatchableError, "abstract")

method postMultipart*(c: HttpClientLike, url: string,
                      fieldName: string, fileBytes: string,
                      filename: string,
                      extraHeaders: openArray[tuple[key, val: string]] = @[]
                     ): HttpResponse {.base.} =
  raise newException(CatchableError, "abstract")

method request*(c: HttpClientLike, meth: string, url: string,
                body: string = "",
                extraHeaders: openArray[tuple[key, val: string]] = @[]
               ): HttpResponseEx {.base.} =
  ## Raw-body GET/POST/PUT/DELETE returning response headers; never follows
  ## redirects (resumable uploads answer 308 Resume Incomplete).
  raise newException(CatchableError, "abstract")

proc isAllowedBaseUrl*(u: string): bool =
  ## https, or plain http only to an exact loopback host (used by tests/mocks).
  ## Compares the parsed host, so `http://localhost.evil.com` is rejected (WR-02).
  var parsed: Uri
  try:
    parsed = parseUri(u)
  except CatchableError:
    return false
  if parsed.hostname == "" or parsed.username != "" or parsed.password != "":
    return false
  case parsed.scheme.toLowerAscii
  of "https": true
  of "http": parsed.hostname.toLowerAscii in ["localhost", "127.0.0.1", "::1"]
  else: false

proc newRealHttpClient*(timeoutMs: int = 30_000,
                        maxRedirects: Natural = 5): RealHttpClient =
  ## `maxRedirects = 0` returns 3xx responses as-is instead of following them;
  ## the ComfyUI client uses it so a server that passed the URL policy cannot
  ## redirect requests to some other host.
  result = RealHttpClient(inner: newHttpClient(timeout = timeoutMs,
                                               maxRedirects = maxRedirects),
                         timeoutMs: timeoutMs)

proc close*(c: RealHttpClient) =
  c.inner.close()

method get*(c: RealHttpClient, url: string,
            extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse =
  var hdrs = newHttpHeaders()
  for (k, v) in extraHeaders:
    hdrs[k] = v
  hdrs["Connection"] = "close"  # WR-01: never reuse a socket that may have gone stale
  c.inner.headers = hdrs
  try:
    let resp = c.inner.get(url)
    result = (resp.code.int, resp.body)
  finally:
    c.inner.headers = newHttpHeaders()  # never leak API-key headers to later requests
    c.inner.close()                     # drop the socket; the next request reconnects

method post*(c: RealHttpClient, url: string, body: string,
             contentType: string = "application/json",
             extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse =
  var hdrs = newHttpHeaders({"Content-Type": contentType})
  for (k, v) in extraHeaders:
    hdrs[k] = v
  hdrs["Connection"] = "close"  # WR-01: never reuse a socket that may have gone stale
  c.inner.headers = hdrs
  try:
    let resp = c.inner.post(url, body = body)
    result = (resp.code.int, resp.body)
  finally:
    c.inner.headers = newHttpHeaders()  # never leak API-key headers to later requests
    c.inner.close()                     # drop the socket; the next request reconnects

method postMultipart*(c: RealHttpClient, url: string,
                      fieldName: string, fileBytes: string,
                      filename: string,
                      extraHeaders: openArray[tuple[key, val: string]] = @[]
                     ): HttpResponse =
  var mp = newMultipartData()
  mp.add(fieldName, fileBytes, filename, "audio/wav", useStream = false)  # bytes in memory, not a file path
  var hdrs = newHttpHeaders()
  for (k, v) in extraHeaders:
    hdrs[k] = v
  hdrs["Connection"] = "close"  # WR-01: never reuse a socket that may have gone stale
  c.inner.headers = hdrs
  try:
    let resp = c.inner.post(url, multipart = mp)
    result = (resp.code.int, resp.body)
  finally:
    c.inner.headers = newHttpHeaders()  # never leak API-key headers to later requests
    c.inner.close()                     # drop the socket; the next request reconnects

method request*(c: RealHttpClient, meth: string, url: string,
                body: string = "",
                extraHeaders: openArray[tuple[key, val: string]] = @[]
               ): HttpResponseEx =
  let m = case meth.toUpperAscii
    of "GET": HttpGet
    of "POST": HttpPost
    of "PUT": HttpPut
    of "DELETE": HttpDelete
    else: raise newException(ValueError, "unsupported HTTP method")
  # Fresh client per call: maxRedirects = 0 so a 308 (resume incomplete) or any
  # 3xx comes back to the caller and Authorization never follows a redirect.
  let client = newHttpClient(timeout = c.timeoutMs, maxRedirects = 0)
  try:
    var hdrs = newHttpHeaders()
    var hasLen = false
    for (k, v) in extraHeaders:
      hdrs[k] = v
      if k.toLowerAscii == "content-length": hasLen = true
    hdrs["Connection"] = "close"
    if body.len == 0 and m in {HttpPut, HttpPost} and not hasLen:
      hdrs["Content-Length"] = "0"
    client.headers = hdrs
    let resp = client.request(url, httpMethod = m, body = body)
    var rh: seq[tuple[key, val: string]] = @[]
    for k, v in resp.headers.table.pairs:
      for item in v:
        rh.add (key: k, val: item)
    result = (resp.code.int, resp.body, rh)
  finally:
    client.close()

# ---------------------------------------------------------------- lazy client

type
  LazyHttpClient* = ref object of HttpClientLike
    ## Builds the RealHttpClient (and with it the TLS context, which loads
    ## OpenSSL and the CA bundle) only on the first request, so commands that
    ## never touch the network work without a TLS setup.
    timeoutMs*: int
    real: RealHttpClient

proc newLazyHttpClient*(timeoutMs: int = 30_000): LazyHttpClient =
  LazyHttpClient(timeoutMs: timeoutMs)

proc started*(c: LazyHttpClient): bool = c.real != nil

proc ensureReal(c: LazyHttpClient): RealHttpClient =
  if c.real == nil: c.real = newRealHttpClient(c.timeoutMs)
  c.real

proc close*(c: LazyHttpClient) =
  if c.real != nil: c.real.close()

method get*(c: LazyHttpClient, url: string,
            extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse =
  c.ensureReal().get(url, extraHeaders)

method post*(c: LazyHttpClient, url: string, body: string,
             contentType: string = "application/json",
             extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse =
  c.ensureReal().post(url, body, contentType, extraHeaders)

method postMultipart*(c: LazyHttpClient, url: string,
                      fieldName: string, fileBytes: string,
                      filename: string,
                      extraHeaders: openArray[tuple[key, val: string]] = @[]
                     ): HttpResponse =
  c.ensureReal().postMultipart(url, fieldName, fileBytes, filename, extraHeaders)

method request*(c: LazyHttpClient, meth: string, url: string,
                body: string = "",
                extraHeaders: openArray[tuple[key, val: string]] = @[]
               ): HttpResponseEx =
  c.ensureReal().request(meth, url, body, extraHeaders)

proc newMockHttpClient*(): MockHttpClient =
  MockHttpClient(responses: initTable[MockResponseKey, HttpResponse](), calls: @[],
                 responsesEx: initTable[MockResponseKey, HttpResponseEx](),
                 queue: initTable[MockResponseKey, seq[HttpResponseEx]]())

proc registerEx*(m: MockHttpClient, meth: string, urlSubstring: string,
                 status: int, body: string,
                 headers: seq[tuple[key, val: string]] = @[]) =
  m.responsesEx[(meth.toUpperAscii, urlSubstring)] = (status, body, headers)

proc enqueue*(m: MockHttpClient, meth: string, urlSubstring: string,
              status: int, body: string,
              headers: seq[tuple[key, val: string]] = @[]) =
  let k = (meth.toUpperAscii, urlSubstring)
  m.queue.mgetOrPut(k, @[]).add (status, body, headers)

proc register*(m: MockHttpClient, meth: string, urlSubstring: string,
               status: int, body: string) =
  m.responses[(meth.toUpperAscii, urlSubstring)] = (status, body)

proc lookup(m: MockHttpClient, meth: string, url: string): HttpResponse =
  for (k, v) in m.responses.pairs:
    if k.meth == meth.toUpperAscii and url.contains(k.urlSubstring):
      return v
  raise newException(ValueError, "MockHttpClient: no response registered for " & meth & " " & url)

method get*(c: MockHttpClient, url: string,
            extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse =
  c.calls.add (meth: "GET", url: url, body: "")
  c.lastHeaders = @extraHeaders
  result = c.lookup("GET", url)

method post*(c: MockHttpClient, url: string, body: string,
             contentType: string = "application/json",
             extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse =
  c.calls.add (meth: "POST", url: url, body: body)
  c.lastHeaders = @extraHeaders
  result = c.lookup("POST", url)

method postMultipart*(c: MockHttpClient, url: string,
                      fieldName: string, fileBytes: string,
                      filename: string,
                      extraHeaders: openArray[tuple[key, val: string]] = @[]
                     ): HttpResponse =
  c.calls.add (meth: "POST_MULTIPART", url: url, body: fieldName & ":" & filename)
  c.lastHeaders = @extraHeaders
  result = c.lookup("POST", url)

proc callCount*(m: MockHttpClient, meth: string, urlSubstring: string): int =
  for c in m.calls:
    if c.meth.toUpperAscii == meth.toUpperAscii and c.url.contains(urlSubstring):
      inc result

method request*(c: MockHttpClient, meth: string, url: string,
                body: string = "",
                extraHeaders: openArray[tuple[key, val: string]] = @[]
               ): HttpResponseEx =
  let um = meth.toUpperAscii
  c.requests.add (meth: um, url: url, body: body, headers: @extraHeaders)
  c.calls.add (meth: um, url: url, body: body)
  c.lastHeaders = @extraHeaders
  for k, q in c.queue.mpairs:
    if k.meth == um and url.contains(k.urlSubstring) and q.len > 0:
      result = q[0]
      q.delete(0)
      return
  for k, v in c.responsesEx.pairs:
    if k.meth == um and url.contains(k.urlSubstring):
      return v
  for k, v in c.responses.pairs:
    if k.meth == um and url.contains(k.urlSubstring):
      return (v.statusCode, v.body, @[])
  raise newException(ValueError,
    "MockHttpClient: no response registered for " & meth & " " & url)
