import std/[unittest, osproc, streams, strutils, json, net, os]
import ../../src/http_client
import ../../src/audio/deepfilter

proc hdr(r: HttpResponseEx, k: string): string =
  for (a, b) in r.headers:
    if a.toLowerAscii == k.toLowerAscii: return b

proc portClosed(port: int): bool =
  let s = newSocket()
  try:
    s.connect("127.0.0.1", Port(port), timeout = 2000)
    result = false
  except OSError, TimeoutError:
    result = true
  finally:
    s.close()

suite "http request seam: mock":
  test "registerEx returns status, body and headers; request is recorded":
    let m = newMockHttpClient()
    m.registerEx("PUT", "/up", 308, "", @[("Range", "bytes=0-99")])
    let r = m.request("PUT", "http://x/up", "abc", @[("Content-Range", "bytes 0-2/10")])
    check r.statusCode == 308
    check hdr(r, "Range") == "bytes=0-99"
    check m.requests.len == 1
    check m.requests[0].meth == "PUT"
    check m.requests[0].url == "http://x/up"
    check m.requests[0].body == "abc"
    check m.requests[0].headers == @[("Content-Range", "bytes 0-2/10")]

  test "enqueue is FIFO, then falls back to registerEx":
    let m = newMockHttpClient()
    m.registerEx("PUT", "/up", 200, "done")
    m.enqueue("PUT", "/up", 308, "first")
    m.enqueue("PUT", "/up", 308, "second")
    check m.request("PUT", "http://x/up").body == "first"
    check m.request("PUT", "http://x/up").body == "second"
    check m.request("PUT", "http://x/up").body == "done"
    check m.request("PUT", "http://x/up").body == "done"

  test "old register() entries answer request() with empty headers":
    let m = newMockHttpClient()
    m.register("POST", "/token", 200, "{}")
    let r = m.request("POST", "http://x/token", "a=b")
    check r.statusCode == 200
    check r.headers.len == 0
    check m.callCount("POST", "/token") == 1

  test "callCount counts request() calls":
    let m = newMockHttpClient()
    m.registerEx("PUT", "/up", 200, "")
    discard m.request("put", "http://x/up")
    discard m.request("PUT", "http://x/up")
    check m.callCount("PUT", "/up") == 2

  test "no match raises ValueError":
    let m = newMockHttpClient()
    expect ValueError:
      discard m.request("GET", "http://x/none")

suite "http request seam: real loopback":
  test "308 without Location, 302 not followed, headers, TLS rejection, teardown":
    let py = pythonExe()
    require py != ""
    let tlsDir = currentSourcePath().parentDir / ".." / "fixtures" / "tls"
    let server = currentSourcePath().parentDir / ".." / "fixtures" / "http_status_server.py"
    let p = startProcess(py, args = [server, "--tls",
                         tlsDir / "test-only-selfsigned.crt",
                         tlsDir / "test-only-selfsigned.key"],
                         options = {poUsePath})
    var port, tlsPort = 0
    try:
      let o = p.outputStream
      port = parseInt(o.readLine().strip)
      let tl = o.readLine().strip
      require tl.startsWith("tls ")
      tlsPort = parseInt(tl.split(' ')[1])
      let base = "http://127.0.0.1:" & $port
      let c = newRealHttpClient(timeoutMs = 5000)
      defer: c.close()

      let r1 = c.request("PUT", base & "/resume", "abc")
      check r1.statusCode == 308
      check hdr(r1, "Range") == "bytes=0-99"

      let r2 = c.request("GET", base & "/redirect")
      check r2.statusCode == 302
      let cnt = parseJson(c.request("GET", base & "/count").body)
      check cnt["target"].getInt == 0

      let r3 = c.request("GET", base & "/echo", "", @[("Authorization", "Bearer t")])
      let h3 = parseJson(r3.body)["headers"]
      check h3["authorization"].getStr == "Bearer t"
      check h3["connection"].getStr.toLowerAscii == "close"

      let r4 = c.request("PUT", base & "/echo")
      check parseJson(r4.body)["headers"]["content-length"].getStr == "0"

      expect ValueError:
        discard c.request("PATCHX", base & "/echo")

      var msg = ""
      try:
        discard c.request("GET", "https://127.0.0.1:" & $tlsPort & "/echo")
        check false
      except CatchableError as e:
        msg = e.msg.toLowerAscii
      check ("certificate" in msg or "verify" in msg)
      check "ssl support is not available" notin msg
      check "could not load" notin msg
      check "libssl" notin msg
      check "libcrypto" notin msg
    finally:
      p.terminate()
      discard p.waitForExit()
      p.close()
    check portClosed(port)
    check portClosed(tlsPort)

suite "lazy client (WR-10)":
  test "no real client (no TLS context) until the first request":
    let c = newLazyHttpClient(timeoutMs = 1000)
    check not c.started
    c.close()                      # closing an unused client is a no-op
    check not c.started
    try:
      discard c.request("GET", "http://127.0.0.1:1/never")
    except CatchableError:
      discard
    check c.started
    c.close()
