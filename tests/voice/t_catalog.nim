import std/[unittest, os, strutils, tables]
import ../../src/voice/catalog
import ../../src/voice/paths
import ../../src/http_client

let fixture = readFile("tests/fixtures/voices_small.json")

suite "catalog parse":
  test "parses three voices and drops model card":
    let vs = parseVoicesJson(fixture)
    check vs.len == 3
    for v in vs:
      for f in v.files:
        check (f.path.endsWith(".onnx") or f.path.endsWith(".onnx.json"))
  test "malformed raises":
    expect ValueError: discard parseVoicesJson("{not json")
  test "find by key alias and unsafe":
    let vs = parseVoicesJson(fixture)
    let i = findCatalogVoice(vs, "en_US-lessac-medium")
    check i >= 0
    check findCatalogVoice(vs, "en-us-lessac-medium") == i
    check findCatalogVoice(vs, "nope") == -1
    check findCatalogVoice(vs, "../x") == -1
  test "sizes":
    let vs = parseVoicesJson(fixture)
    let v = vs[findCatalogVoice(vs, "en_US-lessac-medium")]
    check voiceDownloadSize(v) == 63206179
    check catalog.formatSize(63206179) == "60.3 MiB"
    check catalog.formatSize(4885) == "4.8 KiB"

suite "catalog url":
  teardown: delEnv("HONEYCLIP_VOICES_URL")
  test "default and overrides":
    delEnv("HONEYCLIP_VOICES_URL")
    check voicesBaseUrl() == "https://huggingface.co/rhasspy/piper-voices/resolve/main"
    putEnv("HONEYCLIP_VOICES_URL", "http://127.0.0.1:9999/x/")
    check voicesBaseUrl() == "http://127.0.0.1:9999/x"
    putEnv("HONEYCLIP_VOICES_URL", "https://mirror.example/v")
    check voicesBaseUrl() == "https://mirror.example/v"
    putEnv("HONEYCLIP_VOICES_URL", "http://evil.example")
    expect ValueError: discard voicesBaseUrl()
  test "localhost lookalike hosts are rejected (WR-02)":
    for bad in ["http://localhost.evil.com", "http://127.0.0.1.evil.com",
                "http://localhost@evil.com", "ftp://localhost"]:
      putEnv("HONEYCLIP_VOICES_URL", bad)
      expect ValueError: discard voicesBaseUrl()
    putEnv("HONEYCLIP_VOICES_URL", "http://localhost:8080/v")
    check voicesBaseUrl() == "http://localhost:8080/v"

suite "catalog list":
  test "english default, installed mark":
    let vs = parseVoicesJson(fixture)
    let s = formatVoiceList(vs, @["en_US-lessac-medium"], "en")
    check "en_GB-alan-medium" in s
    check "de_DE" notin s
    check "[installed]" in s
    for line in s.splitLines:
      if "lessac" in line: check "[installed]" in line and "60.3 MiB" in line and "medium" in line
  test "all and installed-not-in-catalog":
    let vs = parseVoicesJson(fixture)
    check "de_DE-thorsten-medium" in formatVoiceList(vs, @[], "all")
    check "custom-voice  [installed]" in formatVoiceList(vs, @["custom-voice"], "en")

suite "catalog fetch":
  setup: delEnv("HONEYCLIP_VOICES_URL")
  test "ok":
    let m = newMockHttpClient()
    m.register("GET", "/voices.json", 200, fixture)
    let r = fetchCatalog(m)
    check r.ok and r.voices.len == 3
  test "404":
    let m = newMockHttpClient()
    m.register("GET", "/voices.json", 404, "")
    let r = fetchCatalog(m)
    check not r.ok and "HTTP 404" in r.err
  test "get raising":
    let m = newMockHttpClient()  # nothing registered -> raises
    check not fetchCatalog(m).ok
  test "md5File":
    let p = getTempDir() / "honeyclip_t_catalog_md5.txt"
    writeFile(p, "abc")
    defer: removeFile(p)
    check md5File(p) == "900150983cd24fb0d6963f7d28e17f72"

suite "catalog download":
  let dir = getTempDir() / "honeyclip_t_catalog"
  setup:
    delEnv("HONEYCLIP_VOICES_URL")
    removeDir(dir)
  teardown: removeDir(dir)

  proc md5Of(s: string): string =
    let p = getTempDir() / "honeyclip_t_catalog_tmp.bin"
    writeFile(p, s)
    result = md5File(p)
    removeFile(p)

  proc mkVoice(prefix: string): CatalogVoice =
    CatalogVoice(key: "k", files: @[
      CatalogFile(path: prefix & "k.onnx", sizeBytes: 6, md5: md5Of("MODEL!")),
      CatalogFile(path: prefix & "k.onnx.json", sizeBytes: 2, md5: md5Of("{}"))])

  test "success, urls and no .part":
    var urls: seq[string]
    let dl: DownloadFn = proc(url, dest: string): bool =
      urls.add url
      writeFile(dest, if url.endsWith(".json"): "{}" else: "MODEL!")
      true
    let r = downloadVoice(mkVoice("en/en_US/k/medium/"), dir, dl)
    check r.ok
    check isVoiceInstalled(dir, "k")
    check voicesBaseUrl() & "/en/en_US/k/medium/k.onnx" in urls
    check urls[0].endsWith(".onnx.json")
    for f in walkFiles(dir / "*.part"): check false
  test "wrong bytes":
    let dl: DownloadFn = proc(url, dest: string): bool =
      writeFile(dest, "BAD"); true
    let r = downloadVoice(mkVoice(""), dir, dl)
    check not r.ok and "checksum" in r.err
    check not fileExists(dir / "k.onnx.json.part")
    check not fileExists(dir / "k.onnx.json")
  test "download false":
    let dl: DownloadFn = proc(url, dest: string): bool =
      writeFile(dest, "x"); false
    let r = downloadVoice(mkVoice(""), dir, dl)
    check not r.ok and "download failed" in r.err
    check not fileExists(dir / "k.onnx.json.part")
  test "dotdot and odd path segments rejected (WR-06)":
    let dl: DownloadFn = proc(url, dest: string): bool =
      writeFile(dest, if url.endsWith(".json"): "{}" else: "MODEL!"); true
    for prefix in ["../../", "a/%2e%2e/", "a\\b/", "a//"]:
      check not downloadVoice(mkVoice(prefix), dir, dl).ok
    check not fileExists(dir.parentDir.parentDir / "k.onnx")
  test "missing md5 refused (WR-06)":
    var v = mkVoice("")
    v.files[0].md5 = ""
    let dl: DownloadFn = proc(url, dest: string): bool =
      writeFile(dest, "MODEL!"); true
    let r = downloadVoice(v, dir, dl)
    check not r.ok and "checksum" in r.err
    check not fileExists(dir / "k.onnx")
  test "query chars rejected":
    var v = mkVoice("")
    v.files[0].path = "k.onnx?x=1"
    let dl: DownloadFn = proc(url, dest: string): bool = true
    check not downloadVoice(v, dir, dl).ok
