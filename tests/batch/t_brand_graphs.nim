import std/[unittest, strutils, os, json]
import brand/[watermark, concat]
import batch/exec, util/exe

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

proc probe(file: string): JsonNode =
  let (o, c) = runCaptured(ffprobeBin(), @["-v", "error", "-show_entries",
    "stream=codec_type,width,height:format=duration", "-of", "json", file])
  doAssert c == 0, o
  parseJson(o)

proc gen(args: seq[string]) =
  let (o, c) = runCaptured(ffmpegBin(), @FfmpegQuiet & args)
  doAssert c == 0, o

suite "graphs run in ffmpeg":
  test "join and watermark graphs on mismatched clips":
    if ffmpegBin() == "" or ffprobeBin() == "":
      echo "SKIPPED: no ffmpeg/ffprobe available"
      skip()
    else:
      echo "ffmpeg suite RUNNING with ", ffmpegBin()
      let dir = getTempDir() / "hc t25 graphs"
      removeDir(dir)
      createDir(dir)
      defer: removeDir(dir)
      let intro = dir / "intro.mp4"
      let mainF = dir / "main.mp4"
      let outro = dir / "outro.mp4"
      gen(@["-f", "lavfi", "-i", "color=c=red:s=640x360:r=30:d=1",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", intro])
      gen(@["-f", "lavfi", "-i", "color=c=blue:s=320x240:r=25:d=2",
            "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=2",
            "-ac", "1", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", mainF])
      gen(@["-f", "lavfi", "-i", "color=c=green:s=320x240:r=25:d=1",
            "-f", "lavfi", "-i", "sine=frequency=330:sample_rate=48000:duration=1",
            "-ac", "2", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", outro])
      let clips = @[
        ClipProps(width: 640, height: 360, fps: "30/1", hasAudio: false, duration: 1.0),
        ClipProps(width: 320, height: 240, fps: "25/1", hasAudio: true,
                  sampleRate: 44100, channels: 1, duration: 2.0),
        ClipProps(width: 320, height: 240, fps: "25/1", hasAudio: true,
                  sampleRate: 48000, channels: 2, duration: 1.0)]
      let (graph, hasA) = buildJoinGraph(clips, 1)
      check hasA
      let outF = dir / "out.mp4"
      let (o, c) = runCaptured(ffmpegBin(), @FfmpegQuiet & @["-i", intro, "-i", mainF,
        "-i", outro, "-filter_complex", graph, "-map", "[v]", "-map", "[a]",
        "-c:v", "libx264", "-c:a", "aac", outF])
      check c == 0
      if c != 0: echo o
      let j = probe(outF)
      var vw, vh, na = 0
      for s in j["streams"]:
        if s["codec_type"].getStr == "video":
          vw = s["width"].getInt
          vh = s["height"].getInt
        else: inc na
      check vw == 320
      check vh == 240
      check na == 1
      check abs(parseFloat(j["format"]["duration"].getStr) - 4.0) < 0.3

      # watermark
      let logo = dir / "logo.png"
      gen(@["-f", "lavfi", "-i", "color=c=red:s=64x64", "-frames:v", "1", logo])
      let wm = dir / "wm.mp4"
      let wg = buildWatermarkGraph(wpBottomRight, 10, 10, 0.2, 0.7, 320)
      let (o2, c2) = runCaptured(ffmpegBin(), @FfmpegQuiet & @["-i", mainF, "-i", logo,
        "-filter_complex", wg, "-map", "[v]", "-map", "0:a?", "-c:v", "libx264",
        "-c:a", "copy", wm])
      check c2 == 0
      if c2 != 0: echo o2
      var ww = 0
      for s in probe(wm)["streams"]:
        if s["codec_type"].getStr == "video": ww = s["width"].getInt
      check ww == 320
