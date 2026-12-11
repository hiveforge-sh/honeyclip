import std/[unittest, os, osproc, strutils]
import ../../src/voice/[pipeline, script, timing, provider, mix]
import ../../src/http_client
import ../../src/audio/ffmpeg_chain
import ../../src/util/exe

let py = block:
  let a = findExe("python3")
  if a != "": a else: findExe("python")
let haveFfmpeg = block:
  try: execCmdEx(quoteShell(ffmpegBin()) & " -version").exitCode == 0
  except CatchableError: false
let dir = getTempDir() / "honeyclip_t_pipeline"
createDir(dir)

proc localProvider(): VoiceProvider =
  let script = absolutePath("tests/fixtures/fake_piper.py")
  writeFile(dir / "voice.onnx", "")
  writeFile(dir / "voice.onnx.json", "{}")
  when defined(windows):
    let l = dir / "fake_piper.cmd"
    writeFile(l, "@\"" & py & "\" \"" & script & "\" %*\r\n")
  else:
    let l = dir / "fake_piper"
    writeFile(l, "#!/bin/sh\nexec \"" & py & "\" \"" & script & "\" \"$@\"\n")
    setFilePermissions(l, {fpUserExec, fpUserRead, fpUserWrite})
  VoiceProvider(kind: vpLocal, piperCmd: quoteShell(l),
                modelPath: dir / "voice.onnx", voiceName: "voice")

proc unit(i: int; text: string; start, gap: int64): Unit =
  Unit(lineIdx: i, text: text, startMs: start, gapMs: gap)

proc freshWork(n: string): string =
  result = dir / n
  removeDir(result)
  createDir(result)

suite "generate narration":
  if py == "" or not haveFfmpeg:
    test "skipped: no python or ffmpeg": skip()
  else:
    let p = localProvider()
    let h = newMockHttpClient()
    putEnv("FAKE_PIPER_MS_PER_CHAR", "50")
    delEnv("FAKE_PIPER_FAIL")
    test "timestamp anchored":
      let w = freshWork("a")
      let r = generateNarration(@[unit(0, "Hello", 0, 0), unit(1, "World", 3000, 0)],
                                sfSrt, p, h, defaultTtsOptions(), "", w)
      check r.ok
      check r.placements[1].startMs == 3000
      check r.placements[1].tempo == 1.0
      check r.placements[1].movedMs == 0
      let d = probeAudio(r.wavPath).durationSec * 1000
      check abs(d - 3250.0) < 150.0  # 3000 + 5 chars * 50 ms
    test "overrun":
      let w = freshWork("b")
      let r = generateNarration(@[unit(0, repeat('a', 40), 0, 0), unit(1, "Hi", 1000, 0)],
                                sfSrt, p, h, defaultTtsOptions(), "", w)
      check r.ok
      check r.placements[0].tempo == 1.25
      check r.placements[1].movedMs == 600
      check r.warn != ""
      check abs(getFileSize(w / "u00000_t.raw") div 48 - 1600) < 20
    test "txt sequential":
      let w = freshWork("c")
      let r = generateNarration(@[unit(0, "Hello", -1, 0), unit(1, "World", -1, 400)],
                                sfTxt, p, h, defaultTtsOptions(), "", w)
      check r.ok
      check r.placements[1].startMs == r.placements[0].endMs + 400
    test "synthesis failure":
      let w = freshWork("d")
      putEnv("FAKE_PIPER_FAIL", "1")
      let r = generateNarration(@[unit(0, "Hello", -1, 0), unit(1, "World", -1, 0)],
                                sfTxt, p, h, defaultTtsOptions(), "", w)
      delEnv("FAKE_PIPER_FAIL")
      check not r.ok
      check "unit 1" in r.err and "forced failure" in r.err
    test "elevenlabs raw":
      let w = freshWork("e")
      let m = newMockHttpClient()
      m.register("POST", "/text-to-speech/", 200,
                 readFile("tests/fixtures/elevenlabs_tts_response.pcm"))
      let ep = VoiceProvider(kind: vpElevenlabs, apiKey: "test-key")
      let r = generateNarration(@[unit(0, "Hello", 0, 0), unit(1, "World", 2000, 0)],
                                sfSrt, ep, m, defaultTtsOptions(), "21m00Tcm4TlvDq8ikWAM", w)
      if not r.ok: echo "ERR: ", r.err
      check r.ok
      check r.placements[0].endMs - r.placements[0].startMs == 500
      check fileExists(w / "u00000.raw")

suite "deliver narration":
  test "default paths":
    check defaultOutputPath("/d/script.srt", "") == "/d" / "script.voiceover.wav"
    check defaultOutputPath("/d/s.txt", "/v/clip.mkv") == "/v" / "clip.voiceover.mkv"
  test "clipped warning":
    check "lines 3, 4 run past the end of the video and were cut" in clippedWarning(@[3, 4])
  if not haveFfmpeg:
    test "skipped: no ffmpeg": skip()
  else:
    let w = dir / "dn"
    createDir(w)
    let wav = w / "n.wav"
    let ff = quoteShell(ffmpegBin())
    discard execCmdEx(ff & " -hide_banner -loglevel error -y -f lavfi -i sine=f=440:d=2 -ar 24000 -ac 1 " & quoteShell(wav))
    let vid = w / "v.mp4"
    discard execCmdEx(ff & " -hide_banner -loglevel error -y -f lavfi -i testsrc=d=3:s=160x120:r=10 -f lavfi -i sine=f=220:d=3 -shortest -c:v libx264 -c:a aac " & quoteShell(vid))
    let pl = @[Placement(idx: 0, requestedMs: 0, startMs: 0, tempo: 1.0, endMs: 2000, movedMs: 0)]
    test "wav and mp3":
      check deliverNarration(wav, pl, w / "o.wav", "", mmDuck).ok
      check fileExists(w / "o.wav")
      check deliverNarration(wav, pl, w / "o.mp3", "", mmDuck).ok
      let pr = probeAudio(w / "o.mp3")
      check pr.audioTracks == 1
    test "video modes":
      let d = deliverNarration(wav, pl, w / "d.mp4", vid, mmDuck)
      check d.ok
      check probeAudio(w / "d.mp4").audioTracks == 1
      check deliverNarration(wav, pl, w / "t.mkv", vid, mmTrack).ok
      check probeAudio(w / "t.mkv").audioTracks == 2
      check deliverNarration(wav, pl, w / "r.mp4", vid, mmReplace).ok
      check probeAudio(w / "r.mp4").audioTracks == 1
    test "missing output dir":
      let r = deliverNarration(wav, pl, w / "nope" / "x.wav", "", mmDuck)
      check not r.ok and "could not write output" in r.err
removeDir(dir)
