import std/[unittest, strutils, os, osproc]
import ../../src/voice/mix
import ../../src/util/exe
import ../../src/audio/ffmpeg_chain

suite "mix mode":
  test "parse":
    check parseMixMode("duck") == mmDuck
    check parseMixMode("REPLACE") == mmReplace
    check parseMixMode("track") == mmTrack
    expect ValueError: discard parseMixMode("loud")

suite "mix commands":
  test "duck graph pinned":
    check duckFilterGraph(48000, "stereo") ==
      "[1:a]aformat=sample_rates=48000:channel_layouts=stereo,asplit=2[sc][nar];[0:a:0]aformat=sample_rates=48000:channel_layouts=stereo[orig];[orig][sc]sidechaincompress=threshold=0.03:ratio=4:attack=15:release=300:makeup=1[ducked];[ducked][nar]amix=inputs=2:normalize=0:duration=first[aout]"
    check "channel_layouts=stereo" in duckFilterGraph(44100, "")
    check duckFilterGraph(48000, "5.1(side)").count("channel_layouts=5.1(side)") == 2
  test "duck cmd":
    let c = buildDuckCmd("v.mp4", "n.wav", "o.mp4", 48000, "stereo", 1, 2)
    check " -filter_complex " in c
    check " -map 0:v? -map " in c
    check " -c:v copy" in c
    check " -c:a:0 aac -b:a:0 192k" in c
    check " -map 0:s? -map 0:t?" in c
    check "itsoffset" notin c
  test "duck multi-track and webm":
    let c = buildDuckCmd("v.mp4", "n.wav", "o.mp4", 48000, "stereo", 3, 2)
    check " -map 0:a:1 -map 0:a:2" in c
    check c.find(" -c:a copy") < c.find(" -c:a:0 ")
    check " libopus -b:a:0 160k" in buildDuckCmd("v.mp4", "n.wav", "o.webm", 48000, "stereo", 1, 2)
  test "track cmd":
    let c = buildTrackCmd("v.mkv", "n.wav", "o.mkv", 2, 2)
    check " -map 0:v? -map 0:a -map 1:a" in c
    check " -c copy" in c
    check " -c:a:2 aac" in c
    check " -metadata:s:a:2 title=Voice-over" in c
    check " -metadata:s:a:2 language=eng" in c
    let z = buildTrackCmd("v.mkv", "n.wav", "o.mkv", 0, 2)
    check " -c:a:0 aac" in z
    check " -map 0:a " notin z
  test "trim cmd":
    check " -t 12.500 " in buildTrimCmd("n.wav", "t.wav", 12.5)
  test "pad cmd":
    let c = buildPadCmd("n.wav", "p.wav", 3.0)
    check " -af apad=whole_dur=3.000 " in c
    check quoteShell("n.wav") in c
    check quoteShell("p.wav") in c
    check "itsoffset" notin c

proc ff(args: string): bool =
  execCmdEx(quoteShell(ffmpegBin()) & " -hide_banner -loglevel error -y " & args).exitCode == 0

proc audioStreamSec(path: string; idx = 0): float =
  ## Duration of one AUDIO STREAM (not the container): decode it and read the
  ## last time= value. -1.0 when ffmpeg reports none (F-10 regression guard).
  let (o, _) = execCmdEx(quoteShell(ffmpegBin()) & " -nostdin -hide_banner -i " &
    quoteShell(path) & " -map 0:a:" & $idx & " -f null -")
  let at = o.rfind("time=")
  if at < 0: return -1.0
  var t = ""
  var i = at + 5
  while i < o.len and o[i] in {'0'..'9', ':', '.'}:
    t.add o[i]
    inc i
  let parts = t.split(':')
  if parts.len != 3: return -1.0
  try:
    result = parseFloat(parts[0]) * 3600 + parseFloat(parts[1]) * 60 + parseFloat(parts[2])
  except ValueError:
    result = -1.0

suite "mix runner":
  if ffmpegBin() == "":
    echo "skipping: no ffmpeg"
  else:
    let d = getTempDir() / "honeyclip_t_mix"
    createDir d
    let vid = d / "v.mp4"
    let vidNoA = d / "va.mp4"
    let nar = d / "n.wav"
    let nar5 = d / "n5.wav"
    doAssert ff("-f lavfi -i testsrc=size=320x240:rate=25:duration=3 -f lavfi -i sine=frequency=300:duration=3 -ac 2 -c:v libx264 -pix_fmt yuv420p -c:a aac -shortest " & quoteShell(vid))
    doAssert ff("-f lavfi -i testsrc=size=320x240:rate=25:duration=3 -c:v libx264 -pix_fmt yuv420p " & quoteShell(vidNoA))
    doAssert ff("-f lavfi -i sine=frequency=800:duration=2 -ac 1 -ar 24000 " & quoteShell(nar))
    doAssert ff("-f lavfi -i sine=frequency=800:duration=5 -ac 1 -ar 24000 " & quoteShell(nar5))
    test "duck":
      let o = d / "duck.mp4"
      let r = mixNarration(vid, nar, o, mmDuck)
      check r.ok
      let p = probeAudio(o)
      check p.audioTracks == 1
      check abs(p.durationSec - 3.0) < 0.2
      check abs(audioStreamSec(o, 0) - 3.0) < 0.1
    test "replace":
      let o = d / "rep.mp4"
      check mixNarration(vid, nar, o, mmReplace).ok
      check probeAudio(o).audioTracks == 1
      check abs(audioStreamSec(o, 0) - 3.0) < 0.1
    test "track":
      let o = d / "trk.mkv"
      check mixNarration(vid, nar, o, mmTrack).ok
      check probeAudio(o).audioTracks == 2
      check abs(audioStreamSec(o, 0) - 3.0) < 0.1
      check abs(audioStreamSec(o, 1) - 3.0) < 0.1
    test "no-audio video":
      let o1 = d / "na_duck.mp4"
      let o2 = d / "na_trk.mp4"
      check mixNarration(vidNoA, nar, o1, mmDuck).ok
      check mixNarration(vidNoA, nar, o2, mmTrack).ok
      check probeAudio(o1).audioTracks == 1
      check probeAudio(o2).audioTracks == 1
      check abs(audioStreamSec(o1, 0) - 3.0) < 0.1
    test "overlong narration trimmed":
      let o = d / "long.mp4"
      check mixNarration(vid, nar5, o, mmDuck).ok
      check abs(probeAudio(o).durationSec - 3.0) < 0.2
      check abs(audioStreamSec(o, 0) - 3.0) < 0.1
    test "missing video":
      let r = mixNarration(d / "nope.mp4", nar, d / "x.mp4", mmDuck)
      check not r.ok
      check "could not read" in r.err
    removeDir d
