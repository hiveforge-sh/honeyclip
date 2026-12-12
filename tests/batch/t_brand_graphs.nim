import std/[unittest, strutils]
import brand/[watermark, concat]

suite "buildWatermarkGraph":
  test "bottom-right, full opacity":
    check buildWatermarkGraph(wpBottomRight, 10, 10, 0.1, 1.0, 320) ==
      "[1:v]scale=32:-1,format=rgba[wm];[0:v][wm]overlay=W-w-10:H-h-10:format=auto[v]"
  test "opacity inserts colorchannelmixer":
    let g = buildWatermarkGraph(wpBottomRight, 10, 10, 0.1, 0.8, 320)
    check "format=rgba,colorchannelmixer=aa=0.800[wm]" in g
  test "even width and minimum 2":
    check "scale=48:-1" in buildWatermarkGraph(wpTopLeft, 5, 5, 0.15, 1.0, 321)
    check "scale=2:-1" in buildWatermarkGraph(wpTopLeft, 5, 5, 0.001, 1.0, 100)
  test "center":
    check "overlay=(W-w)/2:(H-h)/2" in buildWatermarkGraph(wpCenter, 10, 10, 0.1, 1.0, 320)

suite "buildJoinGraph":
  let intro = ClipProps(width: 640, height: 360, fps: "30/1", hasAudio: false, duration: 1.0)
  let mainC = ClipProps(width: 320, height: 240, fps: "25/1", hasAudio: true,
                        sampleRate: 44100, channels: 1, duration: 2.0)
  let outro = ClipProps(width: 320, height: 240, fps: "25/1", hasAudio: true,
                        sampleRate: 48000, channels: 2, duration: 1.0)
  test "mismatched clips normalised to main":
    let (g, a) = buildJoinGraph(@[intro, mainC, outro], 1)
    check a
    check "scale=320:240:force_original_aspect_ratio=decrease" in g
    check "fps=25/1" in g
    check "anullsrc=r=44100:cl=mono:d=1.000" in g
    check "aresample=44100" in g
    check "channel_layouts=mono" in g
    check "concat=n=3:v=1:a=1[v][a]" in g
  test "no audio anywhere":
    let (g, a) = buildJoinGraph(@[intro, intro], 0)
    check not a
    check "concat=n=2:v=1:a=0[v]" in g
    check "anullsrc" notin g
  test "main without audio synthesises silence":
    let (g, a) = buildJoinGraph(@[outro, intro], 1)
    check a
    check "anullsrc=r=48000:cl=stereo:d=1.000[a1]" in g
