import std/[unittest, os, strutils]
import ../../src/http_client
import ../../src/voice/[provider, paths]

const v = "en_US-lessac-medium"
const pc = "\"piper\""

suite "voice provider selection":
  test "local ok":
    let p = resolveVoiceProvider("local", "", pc, v, "vd", true)
    check p.kind == vpLocal and not p.fromAuto
    check p.modelPath == voiceFiles("vd", v).onnx
  test "local no piper":
    expect ValueError: discard resolveVoiceProvider("local", "", "", v, "vd", true)
    try: discard resolveVoiceProvider("local", "", "", v, "vd", true)
    except ValueError as e: check "pip install piper-tts" in e.msg
  test "local voice missing":
    try: discard resolveVoiceProvider("local", "", pc, v, "vd", false)
    except ValueError as e:
      check "honeyclip voiceover --download-voice en_US-lessac-medium" in e.msg
  test "unsafe name":
    try: discard resolveVoiceProvider("local", "", pc, "../x", "vd", true)
    except ValueError as e: check "invalid voice name" in e.msg
  test "elevenlabs":
    let p = resolveVoiceProvider("elevenlabs", "k", pc, v, "vd", true)
    check p.kind == vpElevenlabs and p.apiKey == "k"
    try: discard resolveVoiceProvider("elevenlabs", "", pc, v, "vd", true)
    except ValueError as e: check "ELEVENLABS_API_KEY" in e.msg
  test "auto prefers local":
    for key in ["", "k"]:
      let p = resolveVoiceProvider("auto", key, pc, v, "vd", true)
      check p.kind == vpLocal and p.fromAuto
  test "auto voice missing with key":
    let p = resolveVoiceProvider("AUTO", "k", pc, v, "vd", false)
    check p.kind == vpElevenlabs and p.fromAuto
  test "auto no piper with key":
    let p = resolveVoiceProvider("", "k", "", v, "vd", false)
    check p.kind == vpElevenlabs and p.fromAuto
  test "auto nothing":
    try: discard resolveVoiceProvider("auto", "", "", v, "vd", false)
    except ValueError as e:
      check "pip install piper-tts" in e.msg
      check "--download-voice" in e.msg
      check "ELEVENLABS_API_KEY" in e.msg
  test "unknown":
    try: discard resolveVoiceProvider("kokoro", "k", pc, v, "vd", true)
    except ValueError as e: check "Unknown --backend" in e.msg

suite "voice knobs":
  test "elevenlabs knobs on local":
    var o = defaultTtsOptions()
    o.stability = 0.4
    let m = validateKnobs(vpLocal, o)
    check "--stability" in m and "elevenlabs" in m and "local" in m
    o = defaultTtsOptions(); o.style = 0.2
    check "--style" in validateKnobs(vpLocal, o)
    o = defaultTtsOptions(); o.model = "x"
    check "--model" in validateKnobs(vpLocal, o)
  test "piper knobs on elevenlabs":
    var o = defaultTtsOptions()
    o.noiseScale = 0.5
    let m = validateKnobs(vpElevenlabs, o)
    check "--noise-scale" in m and "local (Piper)" in m
    o = defaultTtsOptions(); o.lengthScale = 1.0
    check "--length-scale" in validateKnobs(vpElevenlabs, o)
    o = defaultTtsOptions(); o.noiseW = 0.5
    check "--noise-w" in validateKnobs(vpElevenlabs, o)
  test "speed":
    var o = defaultTtsOptions()
    o.speed = 1.5
    check validateKnobs(vpLocal, o) == ""
    let m = validateKnobs(vpElevenlabs, o)
    check "0.7" in m and "1.2" in m
    o.speed = 3.0
    check validateKnobs(vpLocal, o) != ""
  test "model id":
    var o = defaultTtsOptions()
    o.model = "eleven_flash_v2_5"
    check validateKnobs(vpElevenlabs, o) == ""
    o.model = "bad\"model"
    check "--model" in validateKnobs(vpElevenlabs, o)

suite "voice options":
  test "piper mapping":
    var o = defaultTtsOptions()
    o.speed = 1.25
    check toPiperOpts(o).lengthScale == 0.8
    o = defaultTtsOptions(); o.lengthScale = 1.1
    check toPiperOpts(o).lengthScale == 1.1
    let d = toPiperOpts(defaultTtsOptions())
    check d.lengthScale == -1.0 and d.noiseScale == -1.0 and d.noiseW == -1.0
    check d.sentenceSilence == 0.2
  test "tts mapping":
    let d = toTtsSettings(defaultTtsOptions())
    check d.modelId == "eleven_multilingual_v2" and d.stability == 0.5
    check d.style == 0.0 and d.speed == 1.0
    var o = defaultTtsOptions()
    o.model = "m"; o.stability = 0.3; o.style = 0.4; o.speed = 1.1
    let s = toTtsSettings(o)
    check s.modelId == "m" and s.stability == 0.3 and s.style == 0.4 and s.speed == 1.1
  test "max chars":
    check maxUnitChars(vpLocal) == 500
    check maxUnitChars(vpElevenlabs) == 4000
  test "backend names":
    check voiceBackendName(vpLocal) == "local (Piper)"
    check voiceBackendName(vpElevenlabs) == "elevenlabs"

suite "voice dispatch":
  let py = block:
    let a = findExe("python3")
    if a != "": a else: findExe("python")
  let dir = getTempDir() / "honeyclip_t_provider"
  let script = absolutePath("tests/fixtures/fake_piper.py")
  test "elevenlabs raw":
    let pcm = readFile("tests/fixtures/elevenlabs_tts_response.pcm")
    createDir(dir)
    let m = newMockHttpClient()
    m.register("POST", "/text-to-speech/", 200, pcm)
    let p = VoiceProvider(kind: vpElevenlabs, apiKey: "k")
    let r = synthesizeUnit(p, m, "Hello", dir / "e1", defaultTtsOptions(),
                           "21m00Tcm4TlvDq8ikWAM")
    check r.ok and r.isRaw and r.path.endsWith(".raw") and fileExists(r.path)
  test "elevenlabs 401":
    createDir(dir)
    let m = newMockHttpClient()
    m.register("POST", "/text-to-speech/", 401, "no")
    let p = VoiceProvider(kind: vpElevenlabs, apiKey: "k")
    let r = synthesizeUnit(p, m, "Hello", dir / "e2", defaultTtsOptions(),
                           "21m00Tcm4TlvDq8ikWAM")
    check not r.ok and r.err == "ElevenLabs returned HTTP 401"
  if py == "":
    test "skipped: no python": skip()
  else:
    test "local via fake piper":
      createDir(dir)
      writeFile(dir / "voice.onnx", "")
      writeFile(dir / "voice.onnx.json", "{}")
      delEnv("FAKE_PIPER_FAIL"); delEnv("FAKE_PIPER_NOOUT")
      putEnv("FAKE_PIPER_LOG", dir / "log.jsonl")
      when defined(windows):
        let l = dir / "fake_piper.cmd"
        writeFile(l, "@\"" & py & "\" \"" & script & "\" %*\r\n")
      else:
        let l = dir / "fake_piper"
        writeFile(l, "#!/bin/sh\nexec \"" & py & "\" \"" & script & "\" \"$@\"\n")
        setFilePermissions(l, {fpUserExec, fpUserRead, fpUserWrite})
      let p = VoiceProvider(kind: vpLocal, piperCmd: quoteShell(l),
                            modelPath: dir / "voice.onnx", voiceName: "voice")
      let r = synthesizeUnit(p, newMockHttpClient(), "Hello", dir / "l1",
                             defaultTtsOptions(), "")
      delEnv("FAKE_PIPER_LOG")
      check r.ok and not r.isRaw and r.path.endsWith(".wav") and fileExists(r.path)
  removeDir(dir)
