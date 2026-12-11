import std/[unittest, strutils, os, osproc]
import ../../src/cmds/voiceover
import ../../src/voice/mix
import ../../src/util/exe

suite "voiceover args":
  test "defaults":
    let (o, c) = parseArgs(@["s.srt"])
    check c == 0
    check o.scriptPath == "s.srt" and o.backend == "auto" and o.mix == mmDuck
    check o.tts.speed == 1.0 and o.tts.lengthScale == -1.0 and o.tts.stability == -1.0
    check o.lang == "en"
  test "space-separated values":
    let (o, c) = parseArgs(@["s.srt", "--voice", "en_US-amy-medium", "-o", "out.wav", "--speed", "1.2"])
    check c == 0
    check o.voice == "en_US-amy-medium" and o.outputPath == "out.wav" and o.tts.speed == 1.2
  test "video and mix":
    let (o, c) = parseArgs(@["s.srt", "--video=v.mp4", "--mix=track"])
    check c == 0 and o.video == "v.mp4" and o.mix == mmTrack
  test "usage errors":
    check parseArgs(@["s.srt", "--mix", "loud"]).code == 2
    check parseArgs(@["s.srt", "--speed", "fast"]).code == 2
    check parseArgs(@["s.srt", "--bogus"]).code == 2
    check parseArgs(@["a.srt", "b.srt"]).code == 2
    check parseArgs(@["s.srt", "--mix=replace"]).code == 2
    check parseArgs(@["--list-voices", "--download-voice", "x"]).code == 2
  test "early modes need no script":
    let (o, c) = parseArgs(@["--list-voices"])
    check c == 0 and o.listVoices
    let (o2, c2) = parseArgs(@["--download-voice", "en_US-lessac-medium"])
    check c2 == 0 and o2.downloadVoice == "en_US-lessac-medium"
  test "help":
    let (o, c) = parseArgs(@["--help"])
    check c == 0 and o.helpShown
  test "help text mentions every flag":
    for f in ["--backend", "--voice", "--list-voices", "--download-voice", "--lang",
              "--video", "--mix", "-o", "--speed", "--length-scale", "--noise-scale",
              "--noise-w", "--stability", "--style", "--model", "--yes", "-q",
              "--debug", "--help",
              "honeyclip transcript video.mp4",
              "honeyclip voiceover video.srt --video video.mp4 --mix replace"]:
      check f in helpText

suite "voiceover run":
  let py = block:
    let a = findExe("python3")
    if a != "": a else: findExe("python")
  let haveFfmpeg = ffmpegBin() != ""
  let dir = getTempDir() / "honeyclip_t_cli"
  let voices = dir / "voices"
  let fakeScript = absolutePath("tests/fixtures/fake_piper.py")
  setup:
    removeDir(dir)
    createDir(voices)
    writeFile(dir / "s.srt", "1\n00:00:00,000 --> 00:00:02,000\nHello there\n")
    writeFile(dir / "clip.mp4", "not really a video")
    putEnv("HONEYCLIP_VOICES_DIR", voices)
    delEnv("ELEVENLABS_API_KEY")
    delEnv("FAKE_PIPER_FAIL"); delEnv("FAKE_PIPER_NOOUT")
  teardown:
    delEnv("HONEYCLIP_PIPER"); delEnv("HONEYCLIP_VOICES_DIR")
    removeDir(dir)

  proc installFake(): void =
    writeFile(voices / "en_US-lessac-medium.onnx", "")
    writeFile(voices / "en_US-lessac-medium.onnx.json", "{}")
    when defined(windows):
      let l = dir / "fake_piper.cmd"
      writeFile(l, "@\"" & py & "\" \"" & fakeScript & "\" %*\r\n")
    else:
      let l = dir / "fake_piper"
      writeFile(l, "#!/bin/sh\nexec \"" & py & "\" \"" & fakeScript & "\" \"$@\"\n")
      setFilePermissions(l, {fpUserExec, fpUserRead, fpUserWrite})
    putEnv("HONEYCLIP_PIPER", l)

  test "no args prints help, exit 2":
    check run(@[]) == 2
  test "missing script":
    check run(@[dir / "missing.srt"]) == 1
  test "media file as script (D-04)":
    if not haveFfmpeg: skip()
    else: check run(@[dir / "clip.mp4"]) == 1
  test "video without script":
    check run(@["--video", "v.mp4"]) == 2
  test "download-voice with elevenlabs backend":
    check run(@["--download-voice", "en_US-x", "--backend=elevenlabs"]) == 2
  test "download-voice unsafe name":
    check run(@["--download-voice", "../evil"]) == 2
  test "local backend without piper":
    if not haveFfmpeg: skip()
    else:
      let oldPath = getEnv("PATH")
      let oldFf = getEnv("HONEYCLIP_FFMPEG")
      putEnv("HONEYCLIP_FFMPEG", ffmpegBin())
      putEnv("HONEYCLIP_PIPER", dir / "no_such_piper")
      putEnv("PATH", "")
      defer:
        putEnv("PATH", oldPath)
        if oldFf == "": delEnv("HONEYCLIP_FFMPEG") else: putEnv("HONEYCLIP_FFMPEG", oldFf)
      check run(@[dir / "s.srt", "--backend=local"]) == 1
  test "knob for the wrong backend (D-16)":
    if py == "" or not haveFfmpeg: skip()
    else:
      installFake()
      check run(@[dir / "s.srt", "--backend=local", "--stability", "0.5"]) == 2
  test "end to end with fake piper":
    if py == "" or not haveFfmpeg: skip()
    else:
      installFake()
      let o = dir / "o.wav"
      check run(@[dir / "s.srt", "-o", o, "-q"]) == 0
      check fileExists(o)
  test "output equal to video refused":
    if not haveFfmpeg: skip()
    else:
      check run(@[dir / "s.srt", "--video", dir / "clip.mp4", "-o", dir / "clip.mp4"]) == 1

suite "output guard paths (WR-03)":
  test "same path":
    check isSamePath("clip.mp4", "clip.mp4")
    check not isSamePath("clip.mp4", "other.mp4")
    check not isSamePath("", "clip.mp4")
  when defined(windows):
    test "case-insensitive on Windows":
      check isSamePath("C:\\v\\Clip.MP4", "c:\\v\\clip.mp4")
  test "same existing file via different spelling":
    let d = getTempDir() / "hc_wr03"
    createDir(d)
    defer: removeDir(d)
    writeFile(d / "a.txt", "x")
    check isSamePath(d / "a.txt", d / "." / "a.txt")

suite "numeric flag validation (WR-04)":
  test "nan and inf rejected":
    for v in ["nan", "NaN", "inf", "-inf", "Infinity"]:
      check parseArgs(@["s.srt", "--speed=" & v]).code == 2
      check parseArgs(@["s.srt", "--stability", v]).code == 2
    check parseArgs(@["s.srt", "--speed", "1.2"]).code == 0

suite "missing flag value (WR-05)":
  test "trailing value flags are usage errors":
    for f in ["-o", "--output", "--voice", "--download-voice", "--video", "--mix", "--speed"]:
      check parseArgs(@["s.srt", f]).code == 2
    check parseArgs(@["--download-voice"]).code == 2
