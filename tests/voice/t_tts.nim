import std/[unittest, json, os, strutils]
import ../../src/voice/elevenlabs_tts
import ../../src/http_client

const key = "sk-test-SECRETKEY123"
const vid = "21m00Tcm4TlvDq8ikWAM"

type PagedMock = ref object of HttpClientLike
  urls: seq[string]
  hdrs: seq[seq[tuple[key, val: string]]]

method get(c: PagedMock, url: string,
           extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse =
  c.urls.add url
  c.hdrs.add @extraHeaders
  if "next_page_token" notin url:
    (200, """{"voices":[{"voice_id":"aaaaaaaaaaaaaaaaaaaa","name":"Rachel"}],"has_more":true,"next_page_token":"t1"}""")
  else:
    (200, """{"voices":[{"voice_id":"bbbbbbbbbbbbbbbbbbbb","name":"Adam"}],"has_more":false}""")

type LoopMock = ref object of HttpClientLike
  n: int
method get(c: LoopMock, url: string,
           extraHeaders: openArray[tuple[key, val: string]] = @[]): HttpResponse =
  inc c.n
  (200, """{"voices":[],"has_more":true,"next_page_token":"again"}""")

suite "tts urls":
  setup: delEnv("HONEYCLIP_ELEVENLABS_URL")
  teardown: delEnv("HONEYCLIP_ELEVENLABS_URL")
  test "tts url":
    check ttsUrl(vid) == "https://api.elevenlabs.io/v1/text-to-speech/21m00Tcm4TlvDq8ikWAM?output_format=pcm_24000"
  test "voices url":
    check voicesUrl() == "https://api.elevenlabs.io/v2/voices?page_size=100"
    check voicesUrl("a b&c").endsWith("&next_page_token=a%20b%26c")
  test "override":
    putEnv("HONEYCLIP_ELEVENLABS_URL", "http://127.0.0.1:5000/v1")
    check voicesUrl() == "http://127.0.0.1:5000/v2/voices?page_size=100"
  test "override must be https or exact loopback (WR-02)":
    for bad in ["http://api.example.com/v1", "http://localhost.evil.com/v1",
                "http://127.0.0.1.evil.com/v1"]:
      putEnv("HONEYCLIP_ELEVENLABS_URL", bad)
      expect ValueError: discard voicesUrl()
    putEnv("HONEYCLIP_ELEVENLABS_URL", "https://proxy.example.com/v1")
    check voicesUrl().startsWith("https://proxy.example.com/v2/")
  test "bad voice id":
    expect ValueError: discard ttsUrl("../x")
    expect ValueError: discard ttsUrl("a/b")

suite "tts body":
  test "body":
    let j = parseJson(buildTtsBody("Hi \"there\"", defaultTtsSettings()))
    check j["text"].getStr == "Hi \"there\""
    check j["model_id"].getStr == "eleven_multilingual_v2"
    check j["voice_settings"]["stability"].getFloat == 0.5
    check j["voice_settings"]["similarity_boost"].getFloat == 0.75
    check j["voice_settings"]["style"].getFloat == 0.0
    check j["voice_settings"]["speed"].getFloat == 1.0
    check j["voice_settings"]["use_speaker_boost"].getBool

suite "tts cost":
  test "prices":
    check ttsPricePerChar("eleven_multilingual_v2") == 0.00008
    check ttsPricePerChar("eleven_v3") == 0.00008
    check ttsPricePerChar("eleven_flash_v2_5") == 0.00004
    check ttsPricePerChar("eleven_turbo_v2_5") == 0.00004
    check ttsPricePerChar("custom_x") == 0.0
    check abs(estimateTtsCost(12500, "eleven_multilingual_v2") - 1.0) < 1e-9
  test "gate truth table":
    let m = "eleven_multilingual_v2"
    check confirmTtsCost(20000, m, false, true)
    check confirmTtsCost(12500, m, false, false)
    check not confirmTtsCost(20000, m, false, false)
    check confirmTtsCost(20000, m, true, false, proc(): string = "y")
    check not confirmTtsCost(20000, m, true, false, proc(): string = "n")
    check not confirmTtsCost(20000, m, true, false,
      proc(): string = raise newException(EOFError, "EOF"))
    check not confirmTtsCost(0, m, false, false)
    check confirmTtsCost(0, m, true, false, proc(): string = "y")
  test "unknown estimate never auto-approved":
    check not confirmTtsCost(10, "custom_x", false, false)

suite "tts settings":
  test "validate":
    check validateTtsSettings(1.0, -1, -1) == ""
    let a = validateTtsSettings(1.5, -1, -1)
    check "--speed" in a and "0.7" in a and "1.2" in a
    check "--stability" in validateTtsSettings(1.0, 1.2, -1)
    check "--style" in validateTtsSettings(1.0, -1, -0.1)

suite "tts synth":
  let out1 = getTempDir() / "honeyclip_t_tts.raw"
  setup: removeFile(out1)
  teardown:
    removeFile(out1)
    removeFile(out1 & ".tmp")
  test "ok writes fixture bytes":
    let pcm = readFile("tests/fixtures/elevenlabs_tts_response.pcm")
    let m = newMockHttpClient()
    m.register("POST", "/text-to-speech/", 200, pcm)
    let r = elevenlabsTts(m, key, vid, "Hello world", out1, defaultTtsSettings())
    check r.ok
    check readFile(out1) == pcm
    check not fileExists(out1 & ".tmp")
    check m.calls.len == 1
    check "/text-to-speech/" & vid & "?output_format=pcm_24000" in m.calls[0].url
    check key notin m.calls[0].url
    check key notin m.calls[0].body
    check parseJson(m.calls[0].body)["text"].getStr == "Hello world"
    check m.lastHeaders == @[(key: "xi-api-key", val: key)]
  test "http errors carry status only":
    for code in [401, 422, 500]:
      let m = newMockHttpClient()
      m.register("POST", "/text-to-speech/", code, "secret body " & key)
      let r = elevenlabsTts(m, key, vid, "Hi", out1, defaultTtsSettings())
      check not r.ok
      check r.err == "ElevenLabs returned HTTP " & $code
  test "no key / empty text make no calls":
    let m = newMockHttpClient()
    m.register("POST", "/text-to-speech/", 200, "x")
    let r1 = elevenlabsTts(m, "", vid, "Hi", out1, defaultTtsSettings())
    check not r1.ok and "ELEVENLABS_API_KEY" in r1.err
    let r2 = elevenlabsTts(m, key, vid, "  \n ", out1, defaultTtsSettings())
    check not r2.ok
    check m.calls.len == 0

suite "tts voices":
  test "two pages":
    let p = PagedMock()
    let r = listElevenlabsVoices(p, key)
    check r.ok
    check r.voices.len == 2
    check p.urls.len == 2
    for u in p.urls: check key notin u
    for h in p.hdrs: check h == @[(key: "xi-api-key", val: key)]
  test "page cap":
    let l = LoopMock()
    let r = listElevenlabsVoices(l, key)
    check l.n == 50
  test "resolve":
    let p = PagedMock()
    check resolveElevenlabsVoiceId(p, key, "rachel").id == "aaaaaaaaaaaaaaaaaaaa"
    check resolveElevenlabsVoiceId(p, key, "bbbbbbbbbbbbbbbbbbbb").name == "Adam"
    let u = resolveElevenlabsVoiceId(p, key, "nobody")
    check not u.ok and "Rachel" in u.err and "Adam" in u.err
  test "listing fails":
    let m = newMockHttpClient()
    m.register("GET", "/v2/voices", 500, "")
    let a = resolveElevenlabsVoiceId(m, key, vid)
    check a.ok and a.id == vid
    let b = resolveElevenlabsVoiceId(m, key, "Rachel")
    check not b.ok
