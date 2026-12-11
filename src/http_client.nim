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

  HttpClientLike* = ref object of RootObj

  RealHttpClient* = ref object of HttpClientLike
    inner*: HttpClient

  MockResponseKey = tuple[meth: string, urlSubstring: string]

  MockHttpClient* = ref object of HttpClientLike
    responses: Table[MockResponseKey, HttpResponse]
    calls*: seq[tuple[meth: string, url: string, body: string]]
    lastHeaders*: seq[tuple[key, val: string]]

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

proc newRealHttpClient*(timeoutMs: int = 30_000): RealHttpClient =
  result = RealHttpClient(inner: newHttpClient(timeout = timeoutMs))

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

proc newMockHttpClient*(): MockHttpClient =
  MockHttpClient(responses: initTable[MockResponseKey, HttpResponse](), calls: @[])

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
