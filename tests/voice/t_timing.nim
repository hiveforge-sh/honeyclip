import std/[unittest, strutils, os, osproc]
import ../../src/voice/timing
import ../../src/util/exe

proc sl(s, d: int64; g = 0'i64): Slot = Slot(startMs: s, durMs: d, gapMs: g)

suite "placement":
  test "no overrun leaves silence":
    let p = planPlacement([sl(0, 1000), sl(3000, 1000)])
    check p[0].startMs == 0 and p[1].startMs == 3000
    check p[0].tempo == 1.0 and p[1].tempo == 1.0
    check p[0].endMs == 1000 and p[1].endMs == 4000
    check p[1].movedMs == 0
  test "overrun within cap":
    let p = planPlacement([sl(0, 1200), sl(1000, 500)])
    check p[0].tempo == 1.2 and p[0].endMs == 1000
    check p[1].startMs == 1000 and p[1].movedMs == 0
  test "overrun beyond cap":
    let p = planPlacement([sl(0, 2000), sl(1000, 500)])
    check p[0].tempo == 1.25 and p[0].endMs == 1600
    check p[1].startMs == 1600 and p[1].movedMs == 600
  test "chained push":
    let p = planPlacement([sl(0, 2000), sl(1000, 2000), sl(2000, 500)])
    check p[1].startMs == 1600 and p[1].movedMs == 600
    check p[1].tempo == 1.25 and p[1].endMs == 3200
    check p[2].startMs == 3200 and p[2].movedMs == 1200
  test "last line never stretched":
    let p = planPlacement([sl(0, 5000)])
    check p[0].tempo == 1.0 and p[0].endMs == 5000
  test "identical starts":
    let p = planPlacement([sl(0, 500), sl(0, 500)])
    check p[0].tempo == 1.25 and p[0].endMs == 400
    check p[1].startMs == 400 and p[1].movedMs == 400
  test "tempo never below 1.0":
    let p = planPlacement([sl(0, 100), sl(10000, 100)])
    check p[0].tempo >= 1.0
  test "sequential slots":
    let p = planPlacement([sl(-1, 1000), sl(-1, 800, 400)])
    check p[0].startMs == 0 and p[1].startMs == 1400
    check p[1].requestedMs == 1400 and p[1].movedMs == 0
    check p[1].tempo == 1.0

suite "warnings":
  test "moved warning":
    let w = formatMovedWarning(planPlacement([sl(0, 2000), sl(1000, 500)]))
    check "line 2" in w
    check "+0.600s" in w
    check "00:00:01.000" in w
  test "none moved":
    check formatMovedWarning(planPlacement([sl(0, 500), sl(1000, 500)])) == ""
  test "clipped lines":
    let p = planPlacement([sl(0, 1000), sl(2500, 1000)])
    check clippedLines(p, 3000) == @[2]

suite "pcm assembly":
  test "raw duration":
    check rawDurationMs(48000) == 1000
  test "offsets":
    let r = assemblePcm([(0'i64, "\x01\x00\x02\x00"), (1'i64, "\x03\x00")])
    check r.len == 50
    check r[0 .. 3] == "\x01\x00\x02\x00"
    check r[48 .. 49] == "\x03\x00"
    for i in 4 .. 47: check r[i] == '\0'
  test "overlap overwrites":
    let r = assemblePcm([(0'i64, "\x01\x00\x01\x00"), (0'i64, "\x02\x00")])
    check r[0] == '\x02' and r[2] == '\x01'
  test "empty":
    check assemblePcm(newSeq[tuple[startMs: int64, pcm: string]]()) == ""

suite "wav writer":
  test "header":
    let path = getTempDir() / "honeyclip_t_timing.wav"
    writeWav16Mono(path, "\x01\x00\x02\x00")
    let d = readFile(path)
    removeFile(path)
    check d.len == 48
    check d[0 .. 3] == "RIFF" and d[8 .. 11] == "WAVE" and d[36 .. 39] == "data"
    check d[4].ord == 40
    check d[22].ord == 1 and d[23].ord == 0
    check d[24].ord + d[25].ord * 256 + d[26].ord * 65536 + d[27].ord * 16777216 == 24000
    check d[28].ord + d[29].ord * 256 == 48000
    check d[32].ord == 2 and d[34].ord == 16
    check d[40].ord == 4
    check d[44 .. 47] == "\x01\x00\x02\x00"

suite "clip command":
  test "plain":
    let c = buildClipToRawCmd("in dir/a.wav", "out.raw")
    check " -ac 1 -ar 24000 -f s16le " in c
    check "atempo" notin c
    check quoteShell("in dir/a.wav") in c
  test "tempo":
    let c = buildClipToRawCmd("a.wav", "o.raw", 1.1832)
    check " -af " & quoteShell("atempo=1.1832") in c
  test "raw input":
    check "-f s16le -ar 24000 -ac 1 -i " in buildClipToRawCmd("a.raw", "o.raw", 1.0, true)
  test "real ffmpeg":
    if ffmpegBin() == "":
      skip()
    else:
      let wav = getTempDir() / "honeyclip_t_sine.wav"
      let raw = getTempDir() / "honeyclip_t_sine.raw"
      discard execShellCmd(quoteShell(ffmpegBin()) &
        " -hide_banner -loglevel error -y -f lavfi -i sine=frequency=440:duration=1 " & quoteShell(wav))
      let r = clipToRaw(wav, raw)
      check r.ok
      check abs(rawDurationMs(getFileSize(raw)) - 1000) <= 5
      removeFile(wav); removeFile(raw)
