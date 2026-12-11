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

import ../../src/config
import ../../src/voice/paths

let tmp = getTempDir() / "honeyclip_t_seams"

proc writeCfg(name, content: string): string =
  createDir(tmp)
  result = tmp / name
  writeFile(result, content)

suite "voiceover config":
  setup:
    delEnv("HONEYCLIP_VOICES_DIR")
    delEnv("HONEYCLIP_PIPER")
  teardown:
    delEnv("HONEYCLIP_VOICES_DIR")
    delEnv("HONEYCLIP_PIPER")
    removeDir(tmp)
  test "voice from toml":
    let p = writeCfg("a.toml", "[voiceover]\nvoice = \"en_GB-alan-medium\"\n")
    check resolveVoiceoverVoice(p) == "en_GB-alan-medium"
  test "api-only config still loads":
    let p = writeCfg("b.toml", "[api]\ngeminiKey = \"x\"\n")
    check resolveVoiceoverVoice(p) == ""
    check resolveElevenlabsVoice(p) == ""
  test "elevenlabs voice":
    let p = writeCfg("c.toml", "[voiceover]\nelevenlabsVoice = \"abc\"\n")
    check resolveElevenlabsVoice(p) == "abc"
  test "voices dir precedence":
    let p = writeCfg("d.toml", "[voiceover]\ndataDir = \"/from/toml\"\n")
    check resolveVoicesDir(p) == "/from/toml"
    putEnv("HONEYCLIP_VOICES_DIR", "/from/env")
    check resolveVoicesDir(p) == "/from/env"
    delEnv("HONEYCLIP_VOICES_DIR")
    let q = writeCfg("e.toml", "[api]\ngeminiKey = \"x\"\n")
    let d = resolveVoicesDir(q).replace('\\', '/')
    check d.endsWith("honeyclip/voices")
  test "piper override":
    let p = writeCfg("f.toml", "[voiceover]\npiper = \"/bin/piper\"\n")
    check resolvePiperOverride(p) == "/bin/piper"
    putEnv("HONEYCLIP_PIPER", "/env/piper")
    check resolvePiperOverride(p) == "/env/piper"
    delEnv("HONEYCLIP_PIPER")
    check resolvePiperOverride(writeCfg("g.toml", "[api]\ngeminiKey = \"x\"\n")) == ""

suite "voice paths":
  setup:
    createDir(tmp)
  teardown:
    removeDir(tmp)
  test "default and override voice":
    let none = tmp / "missing.toml"
    check resolvePiperVoice("", none) == "en_US-lessac-medium"
    check resolvePiperVoice("en_US-amy-medium", none) == "en_US-amy-medium"
    let p = writeCfg("h.toml", "[voiceover]\nvoice = \"en_GB-alan-medium\"\n")
    check resolvePiperVoice("", p) == "en_GB-alan-medium"
  test "isSafeVoiceName":
    check isSafeVoiceName("en_US-lessac-medium")
    for bad in ["", "../x", "a/b", "a\\b", ".hidden", "a..b", "x y"]:
      check not isSafeVoiceName(bad)
  test "voiceFiles rejects unsafe":
    expect ValueError: discard voiceFiles(tmp, "../x")
    check voiceFiles("d", "v").onnx.endsWith("v.onnx")
  test "installedVoices":
    check installedVoices(tmp / "nope").len == 0
    writeFile(tmp / "b.onnx", ""); writeFile(tmp / "b.onnx.json", "")
    writeFile(tmp / "a.onnx", ""); writeFile(tmp / "a.onnx.json", "")
    writeFile(tmp / "c.onnx", "")
    check installedVoices(tmp) == @["a", "b"]
    check isVoiceInstalled(tmp, "a")
    check not isVoiceInstalled(tmp, "c")
    check not isVoiceInstalled(tmp, "../a")
