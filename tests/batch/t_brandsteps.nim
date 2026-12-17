import std/[unittest, strutils, os, json]
import batch/[brandsteps, templates, exec]
import brand/concat
import util/exe
import util/videocodec

# Every subprocess here is bounded, so a stuck ffmpeg fails the test with its
# output instead of hanging it (windows-native CI hung 20 min with no output).
const SubTimeoutMs = 120_000

proc brandFfmpeg(): string =
  ## The ffmpeg brand steps really run (D-02): ffmpeg-hc, found the way
  ## bundledFfmpegBin finds it or in the repo root where `nimble make` puts
  ## it. Falls back to the system ffmpeg only when no ffmpeg-hc is built.
  ## The joins hang on FFmpeg 9.1 (CI's Homebrew and Chocolatey builds) and
  ## brand steps never use a system ffmpeg, so the test should not either.
  result = bundledFfmpegBin()
  if result == "" and fileExists(getCurrentDir() / BrandFfmpegName):
    result = getCurrentDir() / BrandFfmpegName
  if result == "": result = ffmpegBin()

proc gen(args: seq[string]) =
  let (o, c) = runCaptured(ffmpegBin(), @FfmpegQuiet & args,
                           timeoutMs = SubTimeoutMs)
  doAssert c == 0, o

proc probeJ(file: string): JsonNode =
  let (o, c) = runCaptured(ffprobeBin(), @["-v", "error", "-show_entries",
    "stream=codec_type,width,height:format=duration", "-of", "json", file],
    timeoutMs = SubTimeoutMs)
  doAssert c == 0, o
  parseJson(o)

suite "builders":
  test "brandTempPath":
    check brandTempPath("C:/o d/x_out.mp4", 1) == "C:/o d/x_out.brand1.mp4"
  test "transcriptArgs":
    check transcriptArgs("a b.mp4", "m.bin", "w d") ==
      @["transcript", "a b.mp4", "m.bin", "--single-speaker", "--no-backup", "-o", "w d"]
  test "captionBurnArgs minimal":
    check captionBurnArgs("in.mp4", "t.json", "out.mp4",
      CaptionStyleConfig(enabled: true, preset: "tiktok")) ==
      @["caption", "burn", "-i", "in.mp4", "-t", "t.json", "-o", "out.mp4", "--style", "tiktok"]
  test "captionBurnArgs options":
    let a = captionBurnArgs("i", "t", "o", CaptionStyleConfig(fontSize: 64,
      color: "#ff0000", position: "top", fontPath: "f.ttf", outline: some(true),
      shadow: some(true), backgroundBox: some(true)))
    check a[8 .. 9] == @["--style", "traditional"]
    for f in ["--fontsize", "64", "--color", "#ff0000", "--position", "top",
              "--font", "f.ttf", "--outline", "--shadow", "--box"]:
      check f in a
    let b = captionBurnArgs("i", "t", "o", CaptionStyleConfig())
    check b.len == 10
    check "--no-outline" notin b
  test "captionBurnArgs explicit false turns preset options off (WR-03)":
    let a = captionBurnArgs("i", "t", "o", CaptionStyleConfig(outline: some(false),
      shadow: some(false), backgroundBox: some(false)))
    for f in ["--no-outline", "--no-shadow", "--no-box"]:
      check f in a
    for f in ["--outline", "--shadow", "--box"]:
      check f notin a
    # Values equal to the CLI defaults are still passed.
    let c = captionBurnArgs("i", "t", "o", CaptionStyleConfig(preset: "tiktok",
      fontSize: 60, color: "#ffffff"))
    check "60" in c and "#ffffff" in c
  test "encoders fit the output container (WR-13)":
    check videoEncodeArgs("a.webm")[0 .. 1] == @["-c:v", "libvpx-vp9"]
    check audioEncodeArgs("a.WEBM")[0 .. 1] == @["-c:a", "libopus"]
    for ext in [".mp4", ".mov", ".mkv", ".avi", ".ts", ".m4v"]:
      let v = videoEncodeArgs("x" & ext)
      check v[0 .. 1] == @["-c:v", "libx264"]
      check "-crf" in v
      check "yuv420p" in v
      check audioEncodeArgs("x" & ext)[0 .. 1] == @["-c:a", "aac"]
      check brandContainerOk("x" & ext)
    check brandContainerOk("x.webm")
    check not brandContainerOk("x.wmv")
    # D-06: the bundled FFmpeg has no flv muxer.
    check not brandContainerOk("x.flv")
    check not brandContainerOk("X.FLV")
  test "replaceOutput":
    let dir = getTempDir() / "hc t25 rep"
    removeDir(dir)
    createDir(dir)
    defer: removeDir(dir)
    let tmp = dir / "a.brand1.txt"
    let fin = dir / "a.txt"
    writeFile(tmp, "new")
    writeFile(fin, "old")
    check replaceOutput(tmp, fin) == ""
    check readFile(fin) == "new"
    check not fileExists(tmp)
    check not fileExists(dir / "a.brandbak.txt")
    check replaceOutput(tmp, fin).len > 0
    check readFile(fin) == "new"

suite "runBrandSteps":
  test "steps against real ffmpeg":
    if ffmpegBin() == "" or ffprobeBin() == "":
      echo "SKIPPED: no ffmpeg/ffprobe available"
      skip()
    else:
      echo "ffmpeg suite RUNNING with ", ffmpegBin(), "; brand passes with ", brandFfmpeg()
      let dir = getTempDir() / "hc t25 steps"
      removeDir(dir)
      createDir(dir)
      defer: removeDir(dir)
      let intro = dir / "intro.mp4"
      let outro = dir / "outro.mp4"
      let logo = dir / "logo.png"
      gen(@["-f", "lavfi", "-i", "color=c=red:s=640x360:r=30:d=1",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", intro])
      gen(@["-f", "lavfi", "-i", "color=c=green:s=320x240:r=25:d=1",
            "-f", "lavfi", "-i", "sine=frequency=330:sample_rate=48000:duration=1",
            "-ac", "2", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", outro])
      gen(@["-f", "lavfi", "-i", "color=c=red:s=64x64", "-frames:v", "1", logo])
      proc mkMain(name: string): string =
        result = dir / name
        gen(@["-f", "lavfi", "-i", "color=c=blue:s=320x240:r=25:d=2",
              "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=2",
              "-ac", "1", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", result])
      let ctx = BrandCtx(exePath: dir / "nonexistent.exe", ffmpeg: brandFfmpeg(),
                         whisperModel: "m.bin", timeoutMs: SubTimeoutMs)
      var wm = WatermarkConfig(enabled: true, imagePath: logo,
        position: "bottom-right", offsetX: 10, offsetY: 10, scale: 0.2, opacity: 1.0)

      let m0 = mkMain("m0.mp4")
      let p = probeClip(m0)
      check p.width == 320
      check p.height == 240
      check p.fps == "25/1"
      check p.hasAudio
      check p.sampleRate == 44100
      check p.channels == 1
      check abs(p.duration - 2.0) < 0.3

      # nothing enabled
      let before = getLastModificationTime(m0)
      let r0 = runBrandSteps(m0, BrandConfig(), ctx)
      check r0.ok
      check getLastModificationTime(m0) == before

      # watermark only
      let m1 = mkMain("m1.mp4")
      let size1 = getFileSize(m1)
      let r1 = runBrandSteps(m1, BrandConfig(watermark: wm), ctx)
      check r1.ok
      if not r1.ok: echo r1
      check getFileSize(m1) != size1
      var w1 = 0
      for s in probeJ(m1)["streams"]:
        if s["codec_type"].getStr == "video": w1 = s["width"].getInt
      check w1 == 320

      # watermark + intro + outro
      let m2 = mkMain("m2.mp4")
      let r2 = runBrandSteps(m2, BrandConfig(watermark: wm,
        introOutro: IntroOutroConfig(introPath: intro, outroPath: outro)), ctx)
      check r2.ok
      if not r2.ok: echo r2
      let j2 = probeJ(m2)
      var vw, vh, na = 0
      for s in j2["streams"]:
        if s["codec_type"].getStr == "video":
          vw = s["width"].getInt
          vh = s["height"].getInt
        else: inc na
      check vw == 320
      check vh == 240
      check na == 1
      check abs(parseFloat(j2["format"]["duration"].getStr) - 4.0) < 0.3

      # corrupt intro
      let bad = dir / "bad.mp4"
      writeFile(bad, "this is not a video")
      let m3 = mkMain("m3.mp4")
      let r3 = runBrandSteps(m3, BrandConfig(
        introOutro: IntroOutroConfig(introPath: bad)), ctx)
      check not r3.ok
      check r3.step == "intro/outro"
      check r3.err.len > 0
      check fileExists(m3)
      discard probeJ(m3)
      check not fileExists(dir / "m3.brand3.mp4")

      # WR-12: captions on a clip with no audio are skipped, not a failure,
      # and the watermark still applies.
      let m4 = dir / "m4.mp4"
      gen(@["-f", "lavfi", "-i", "color=c=blue:s=320x240:r=25:d=1",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", m4])
      let size4 = getFileSize(m4)
      let r4 = runBrandSteps(m4, BrandConfig(watermark: wm,
        captionStyle: CaptionStyleConfig(enabled: true)), ctx)
      check r4.ok
      if not r4.ok: echo r4
      check r4.notice == "captions skipped: no audio"
      check getFileSize(m4) != size4
      check r1.notice == ""

  test "brand passes keep the container's codecs (WR-13)":
    if ffmpegBin() == "" or ffprobeBin() == "":
      skip()
    else:
      let dir = getTempDir() / "hc t25 containers"
      removeDir(dir)
      createDir(dir)
      defer: removeDir(dir)
      let logo = dir / "logo.png"
      gen(@["-f", "lavfi", "-i", "color=c=red:s=64x64", "-frames:v", "1", logo])
      let outro = dir / "outro.mp4"
      gen(@["-f", "lavfi", "-i", "color=c=green:s=320x240:r=25:d=1",
            "-f", "lavfi", "-i", "sine=frequency=330:sample_rate=48000:duration=1",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", outro])
      let ctx = BrandCtx(exePath: dir / "nonexistent.exe", ffmpeg: brandFfmpeg(),
                         whisperModel: "m.bin", timeoutMs: SubTimeoutMs)
      let wm = WatermarkConfig(enabled: true, imagePath: logo,
        position: "bottom-right", offsetX: 10, offsetY: 10, scale: 0.2, opacity: 1.0)
      proc codecs(f: string): seq[string] =
        let (o, c) = runCaptured(ffprobeBin(), @["-v", "error", "-show_entries",
          "stream=codec_name", "-of", "csv=p=0", f], timeoutMs = SubTimeoutMs)
        doAssert c == 0, o
        for l in o.splitLines:
          if l.strip.len > 0: result.add l.strip
      # Input clips as the editor would have written them for each container.
      let avi = dir / "m.avi"
      gen(@["-f", "lavfi", "-i", "color=c=blue:s=320x240:r=25:d=1",
            "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=1",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", avi])
      let ra = runBrandSteps(avi, BrandConfig(watermark: wm,
        introOutro: IntroOutroConfig(outroPath: outro)), ctx)
      check ra.ok
      if not ra.ok: echo ra
      check codecs(avi) == @["h264", "aac"]      # not mpeg4 at 200 kb/s
      let ts = dir / "m.ts"
      gen(@["-f", "lavfi", "-i", "color=c=blue:s=320x240:r=25:d=1",
            "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=1",
            "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", ts])
      let rt = runBrandSteps(ts, BrandConfig(watermark: wm), ctx)
      check rt.ok
      check codecs(ts)[0] == "h264"              # not mpeg2video
      # The test ffmpeg makes the webm and the brand ffmpeg rewrites it, so
      # both need libvpx-vp9 and libopus (CI builds ffmpeg-hc with DISABLE_VPX).
      let (enc, _) = runCaptured(ffmpegBin(), @["-hide_banner", "-encoders"],
                                 timeoutMs = SubTimeoutMs)
      let (hcEnc, _) = runCaptured(ctx.ffmpeg, @["-hide_banner", "-encoders"],
                                   timeoutMs = SubTimeoutMs)
      if "libvpx-vp9" in enc and "libopus" in enc and
         "libvpx-vp9" in hcEnc and "libopus" in hcEnc:
        let webm = dir / "m.webm"
        gen(@["-f", "lavfi", "-i", "color=c=blue:s=320x240:r=25:d=1",
              "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=1",
              "-c:v", "libvpx-vp9", "-c:a", "libopus", webm])
        let rw = runBrandSteps(webm, BrandConfig(watermark: wm,
          introOutro: IntroOutroConfig(outroPath: outro)), ctx)
        check rw.ok
        if not rw.ok: echo rw
        check codecs(webm) == @["vp9", "opus"]
      else:
        echo "  (webm part skipped: an ffmpeg has no libvpx-vp9/libopus)"

  test "whisper non-speech markers count as no speech (WR-12)":
    # What whisper really writes for a silent clip and a 440 Hz tone.
    check isNonSpeechOnly(@["BL", "ANK", "AUD", "IO"])
    check isNonSpeechOnly(@["(", "ch", "imes", ")"])
    check isNonSpeechOnly(@["[Music]", "[BLANK_AUDIO]", "*sigh*", "\u266A"])
    check isNonSpeechOnly(@[])
    check not isNonSpeechOnly(@["Hello", "world"])
    check not isNonSpeechOnly(@["(", "laughs", ")", "OK", "then"])
    check not isNonSpeechOnly(@["Music", "is", "great"])
  test "no speech skips captions (WR-12)":
    check captionSkipReason("Extracting...\nError! No transcript content extracted\n") ==
      "captions skipped: no speech found"
    check captionSkipReason("Error! Model not found: x.bin") == ""
