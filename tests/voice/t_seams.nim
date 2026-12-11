import std/[unittest, os, strutils]
import ../../src/http_client

suite "http headers":
  test "get records headers":
    let m = newMockHttpClient()
    m.register("GET", "/v2/voices", 200, "ok")
    let r = m.get("http://x/v2/voices", [(key: "xi-api-key", val: "k")])
    check r.statusCode == 200
    check m.lastHeaders == @[(key: "xi-api-key", val: "k")]
    check m.callCount("GET", "/v2/voices") == 1
  test "post records headers and body":
    let m = newMockHttpClient()
    m.register("POST", "/tts", 200, "pcm")
    discard m.post("http://x/tts", "{}", "application/json", [(key: "xi-api-key", val: "k")])
    check m.lastHeaders == @[(key: "xi-api-key", val: "k")]
    check m.calls[0].body == "{}"
  test "no headers clears lastHeaders":
    let m = newMockHttpClient()
    m.register("GET", "/a", 200, "ok")
    discard m.get("http://x/a", [(key: "k", val: "v")])
    discard m.get("http://x/a")
    check m.lastHeaders.len == 0
  test "positional callers still compile":
    let m = newMockHttpClient()
    m.register("POST", "/p", 201, "b")
    check m.post("http://x/p", "body").statusCode == 201
