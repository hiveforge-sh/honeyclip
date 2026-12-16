import std/[unittest, strutils, os]
import batch/[validate, templates, discover]

let ctxOk = ValidateCtx(whisperFilter: true, whisperModel: "x.bin", caps: allBrandCaps(),
                        brandBin: "ffmpeg-hc")

proc without(c: BrandCaps, name: string): BrandCaps =
  result = c
  for s in [addr result.filters, addr result.decoders, addr result.encoders]:
    var keep: seq[string]
    for n in s[]:
      if n != name: keep.add n
    s[] = keep

proc ctxWithout(name: string): ValidateCtx =
  result = ctxOk
  result.caps = allBrandCaps().without(name)

proc fields(r: ValidationReport): seq[string] =
  for p in r.problems: result.add(p.field)

proc has(r: ValidationReport, f: string): bool = f in r.fields

proc msgOf(r: ValidationReport, f: string): string =
  for p in r.problems:
    if p.field == f: return p.msg

let tmp = getTempDir() / "honeyclip t_validate"
createDir(tmp)
let logo = tmp / "logo.png"
let intro = tmp / "intro.mp4"
writeFile(logo, "x")
writeFile(intro, "x")

suite "editor fields":
  test "edit":
    for e in ["audio", "audio:threshold=0.05", "none", "motion", "(or audio motion)", ""]:
      check validateAll(BatchTemplate(edit: e), ctxOk).problems.len == 0
    let r = validateAll(BatchTemplate(edit: "bogus"), ctxOk)
    check r.has("edit")
    check "bogus" in r.msgOf("edit")
    check validateAll(BatchTemplate(edit: "(or audio"), ctxOk).has("edit")
    check validateAll(BatchTemplate(edit: "(or audio bogus:1)"), ctxOk).has("edit")
  test "margin":
    for m in ["0.2s", "5", "0.2s,0.5s"]:
      check validateAll(BatchTemplate(margin: m), ctxOk).problems.len == 0
    for m in ["200ms", "0.2"]:
      check validateAll(BatchTemplate(margin: m), ctxOk).has("margin")
  test "actions":
    for a in ["cut", "nil", "cut()", "speed:2", "cut,speed:2", "volume:0.8"]:
      check validateAll(BatchTemplate(whenSilent: a), ctxOk).problems.len == 0
    check validateAll(BatchTemplate(whenSilent: "explode"), ctxOk).has("whenSilent")
    check validateAll(BatchTemplate(whenNormal: "speed:abc"), ctxOk).has("whenNormal")
  test "engage":
    for e in ["50", "viral"]:
      check validateAll(BatchTemplate(engage: e), ctxOk).problems.len == 0
    check validateAll(BatchTemplate(engage: "bogus"), ctxOk).has("engage")
  test "outputFormat":
    for f in ["", "default", "mp4", "MOV", "premiere", "final-cut-pro:version=10"]:
      check validateAll(BatchTemplate(outputFormat: f), ctxOk).problems.len == 0
    let r = validateAll(BatchTemplate(outputFormat: "clip-sequence"), ctxOk)
    check r.has("outputFormat")
    check "several files" in r.msgOf("outputFormat")
    check validateAll(BatchTemplate(outputFormat: "foo"), ctxOk).has("outputFormat")
  test "all problems listed and errorRaises reset":
    let r = validateAll(BatchTemplate(edit: "bogus", margin: "0.2",
      whenSilent: "explode"), ctxOk)
    check r.problems.len == 3
    check r.has("edit") and r.has("margin") and r.has("whenSilent")
    check formatProblems(r).splitLines().len == 3
    check formatProblems(r).splitLines()[0].startsWith("  ")
  test "legacy notice":
    let r = validateAll(BatchTemplate(whenSilent: "cut()"), ctxOk)
    check r.notices.len == 1
    check r.notices[0].startsWith("whenSilent:")
  test "EditFunctionNames in sync with evaluator":
    let src = readFile(currentSourcePath().parentDir / ".." / ".." / "src" / "palet" / "edit.nim")
    for n in ["or", "and", "xor", "not", "audio", "motion", "subtitle", "regex",
        "word", "score", "face_count", "is_hook", "speaking_rate", "none", "all", "all/e"]:
      check ("\"" & n & "\"") in src

suite "plannedOutput and filterBatchInputs":
  test "plannedOutput":
    check plannedOutput("r/a/x.mp4", "r", "o", "_e", "premiere") == "o" / "a" / "x_e.xml"
    check plannedOutput("r/a/x.mp4", "r", "o", "_e", "") == "o" / "a" / "x_e.mp4"
    check plannedOutput("r/a/x.mp4", "r", "o", "_e", "mov") == "o" / "a" / "x_e.mov"
  test "filter in place":
    let d = tmp
    let files = @[d / "x.mp4", d / "x_e.mp4", d / "x.brand2.mp4",
      d / "y.brandbak.mp4", d / "brandnew.mp4"]
    check filterBatchInputs(files, d, "", "_e", "") == @[d / "x.mp4", d / "brandnew.mp4"]
  test "filter separate output dir":
    let d = tmp
    let files = @[d / "x.mp4", d / "z.mp4"]
    check filterBatchInputs(files, d, getTempDir() / "elsewhere_out", "_e", "") == files

suite "brand, whisper, outputs":
  var wm = BatchTemplate()
  setup:
    wm = BatchTemplate()
    wm.brand.watermark = WatermarkConfig(enabled: true, imagePath: logo,
      position: "bottom-right", scale: 0.1, opacity: 1.0)
  test "watermark valid":
    check validateAll(wm, ctxOk).problems.len == 0
  test "watermark problems":
    wm.brand.watermark.imagePath = ""
    check "required when enabled" in validateAll(wm, ctxOk).msgOf("brand.watermark.imagePath")
    wm.brand.watermark.imagePath = tmp / "nope.png"
    check (tmp / "nope.png") in validateAll(wm, ctxOk).msgOf("brand.watermark.imagePath")
    wm.brand.watermark.imagePath = logo
    wm.brand.watermark.position = "middle"
    check validateAll(wm, ctxOk).has("brand.watermark.position")
    wm.brand.watermark.position = "center"
    wm.brand.watermark.opacity = 1.5
    check validateAll(wm, ctxOk).has("brand.watermark.opacity")
    wm.brand.watermark.opacity = 1.0
    wm.brand.watermark.scale = 1.2
    check validateAll(wm, ctxOk).has("brand.watermark.scale")
  test "intro outro":
    var t = BatchTemplate()
    t.brand.introOutro.introPath = intro
    check validateAll(t, ctxOk).problems.len == 0
    t.brand.introOutro.introPath = tmp / "missing.mp4"
    check (tmp / "missing.mp4") in validateAll(t, ctxOk).msgOf("brand.introOutro.introPath")
    t.brand.introOutro.introPath = ""
    t.brand.introOutro.outroPath = tmp / "missing2.mp4"
    check validateAll(t, ctxOk).has("brand.introOutro.outroPath")
  test "validation no longer needs an ffmpeg (BRAND-07)":
    # Every caption/watermark/join need is met by the fake caps: no problem.
    var t = wm
    t.brand.watermark.opacity = 0.8
    t.brand.introOutro.introPath = intro
    t.brand.captionStyle = CaptionStyleConfig(enabled: true)
    check validateAll(t, ctxOk).problems.len == 0
  test "missing filter is one problem per field (BRAND-07)":
    let r = validateAll(wm, ctxWithout("overlay"))
    check r.problems.len == 1
    check r.problems[0].field == "brand.watermark"
    check "'overlay' filter" in r.problems[0].msg
    check "nimble makeff" in r.problems[0].msg
  test "logo decoder by extension":
    let r = validateAll(wm, ctxWithout("png"))
    check r.problems.len == 1
    check r.problems[0].field == "brand.watermark.imagePath"
    check "png decoder" in r.problems[0].msg
    let jpg = tmp / "logo.jpg"
    writeFile(jpg, "x")
    var t = wm
    t.brand.watermark.imagePath = jpg
    check validateAll(t, ctxWithout("png")).problems.len == 0
    check "mjpeg decoder" in validateAll(t, ctxWithout("mjpeg")).msgOf("brand.watermark.imagePath")
  test "colorchannelmixer only below full opacity":
    check validateAll(wm, ctxWithout("colorchannelmixer")).problems.len == 0
    var t = wm
    t.brand.watermark.opacity = 0.8
    check "'colorchannelmixer' filter" in
      validateAll(t, ctxWithout("colorchannelmixer")).msgOf("brand.watermark")
  test "join filters":
    var t = BatchTemplate()
    t.brand.introOutro.outroPath = intro
    check "'concat' filter" in validateAll(t, ctxWithout("concat")).msgOf("brand.introOutro")
    check "'anullsrc' filter" in validateAll(t, ctxWithout("anullsrc")).msgOf("brand.introOutro")
  test "captions need the ass filter":
    var t = BatchTemplate()
    t.brand.captionStyle = CaptionStyleConfig(enabled: true)
    check "'ass' filter" in validateAll(t, ctxWithout("ass")).msgOf("brand.captionStyle")
  test "encoders":
    check "libx264 encoder" in validateAll(wm, ctxWithout("libx264")).msgOf("brand")
    check "aac encoder" in validateAll(wm, ctxWithout("aac")).msgOf("brand")
    var t = wm
    t.outputFormat = "webm"
    check "libvpx-vp9 encoder" in validateAll(t, ctxWithout("libvpx-vp9")).msgOf("outputFormat")
    check "libopus encoder" in validateAll(t, ctxWithout("libopus")).msgOf("outputFormat")
    t.outputFormat = "mp4"
    check validateAll(t, ctxWithout("libvpx-vp9")).problems.len == 0
  test "webm inputs kept as webm need VP9/Opus (checkOutputs)":
    var t = wm
    t.outputSuffix = "_e"
    let ws = @[tmp / "a.webm", tmp / "b.webm"]
    check checkOutputs(ws, t, tmp, "").len == 0
    let r = checkOutputs(ws, t, tmp, "", allBrandCaps().without("libvpx-vp9"))
    check r.len == 1
    check r[0].field == "outputFormat" and "libvpx-vp9" in r[0].msg
    check checkOutputs(@[tmp / "c.mp4"], t, tmp, "", allBrandCaps().without("libvpx-vp9")).len == 0
  test "bundled font missing (D-04)":
    var t = BatchTemplate()
    t.brand.captionStyle = CaptionStyleConfig(enabled: true)
    var c = ctxOk
    c.bundledFontErr = "caption font LiberationSans-Bold.ttf not found beside honeyclip"
    check "not found beside honeyclip" in validateAll(t, c).msgOf("brand.captionStyle.fontPath")
    # An explicit font does not need the bundled one.
    if fileExists("C:/Windows/Fonts/arial.ttf"):
      t.brand.captionStyle.fontPath = "C:/Windows/Fonts/arial.ttf"
      check not validateAll(t, c).has("brand.captionStyle.fontPath")
    # Captions off: no font check.
    check validateAll(wm, c).problems.len == 0
  test "no brand steps, no capability problems":
    let none = ValidateCtx(whisperFilter: true, whisperModel: "x.bin", caps: BrandCaps(),
                           bundledFontErr: "missing")
    check validateAll(BatchTemplate(edit: "audio"), none).problems.len == 0
  test "brandNeeds dedups nothing it should not":
    var t = wm
    t.brand.introOutro.introPath = intro
    var fs: seq[string]
    for n in brandNeeds(t):
      if n.kind == "filter": fs.add n.name
    check "overlay" in fs and "concat" in fs and "scale" in fs
  test "captions":
    var t = BatchTemplate()
    t.brand.captionStyle = CaptionStyleConfig(enabled: true, preset: "bogus")
    var r = validateAll(t, ctxOk)
    check "traditional, modern, tiktok" in r.msgOf("brand.captionStyle.preset")
    t.brand.captionStyle = CaptionStyleConfig(enabled: true, color: "red")
    check validateAll(t, ctxOk).has("brand.captionStyle.color")
    t.brand.captionStyle = CaptionStyleConfig(enabled: true, position: "left")
    check validateAll(t, ctxOk).has("brand.captionStyle.position")
    t.brand.captionStyle = CaptionStyleConfig(enabled: true, fontPath: tmp / "f.ttf")
    check validateAll(t, ctxOk).has("brand.captionStyle.fontPath")
    # CR-03: an existing file that is not a readable font is refused up front.
    writeFile(tmp / "notafont.ttf", "x")
    t.brand.captionStyle = CaptionStyleConfig(enabled: true, fontPath: tmp / "notafont.ttf")
    check "font name" in validateAll(t, ctxOk).msgOf("brand.captionStyle.fontPath")
    if fileExists("C:/Windows/Fonts/arial.ttf"):
      t.brand.captionStyle = CaptionStyleConfig(enabled: true, fontPath: "C:/Windows/Fonts/arial.ttf")
      check not validateAll(t, ctxOk).has("brand.captionStyle.fontPath")
    t.brand.captionStyle = CaptionStyleConfig(enabled: true, preset: "modern", color: "#FFAA00")
    check validateAll(t, ctxOk).problems.len == 0
    r = validateAll(t, ValidateCtx(whisperFilter: false, whisperModel: "x", caps: allBrandCaps()))
    check "whisper" in r.msgOf("brand.captionStyle")
    r = validateAll(t, ValidateCtx(whisperFilter: true, whisperModel: "", caps: allBrandCaps()))
    check ".cache" in r.msgOf("brand.captionStyle")
  test "captions off notice":
    var t = BatchTemplate()
    t.brand.captionStyle.preset = "modern"
    let r = validateAll(t, ctxOk)
    check r.problems.len == 0
    check r.notices.len == 1 and "enabled = true" in r.notices[0]
  test "engage whisper":
    let noModel = ValidateCtx(whisperFilter: true, whisperModel: "")
    check validateAll(BatchTemplate(engage: "50"), noModel).has("engage")
    check not validateAll(BatchTemplate(engage: "50", noTranscript: true), noModel).has("engage")
    check needsWhisper(BatchTemplate(engage: "50"))
    check not needsWhisper(BatchTemplate(engage: "50", noTranscript: true))
    check not needsWhisper(BatchTemplate())
  test "no effect warnings":
    var r = validateAll(BatchTemplate(noFaces: true), ctxOk)
    check r.warnings.len == 1 and "noFaces" in r.warnings[0] and "no effect" in r.warnings[0]
    r = validateAll(BatchTemplate(noTranscript: true), ctxOk)
    check r.warnings.len == 1 and "noTranscript" in r.warnings[0]
    check validateAll(BatchTemplate(noFaces: true, engage: "50"), ctxOk).warnings.len == 0
  test "NLE with brand":
    wm.outputFormat = "premiere"
    check validateAll(wm, ctxOk).has("outputFormat")
    wm.outputFormat = "mp4"
    check validateAll(wm, ctxOk).problems.len == 0
  test "checkOutputs":
    let inp = tmp / "in.mp4"
    check checkOutputs(@[inp], BatchTemplate(), tmp, "").len == 1
    check checkOutputs(@[inp], BatchTemplate(), tmp, "")[0].field == "outputSuffix"
    check inp in checkOutputs(@[inp], BatchTemplate(), tmp, "")[0].msg
    check checkOutputs(@[inp], BatchTemplate(outputSuffix: "_e"), tmp, "").len == 0
  test "brand steps refuse containers they cannot write (WR-13)":
    var t = BatchTemplate(outputSuffix: "_e")
    t.brand.watermark = WatermarkConfig(enabled: true, imagePath: logo,
      position: "bottom-right", scale: 0.1, opacity: 1.0)
    let w1 = tmp / "a.wmv"
    let w2 = tmp / "b.WMV"
    let ok = @[tmp / "c.mp4", tmp / "d.avi", tmp / "e.webm", tmp / "f.ts"]
    check checkOutputs(ok, t, tmp, "").len == 0
    let r = checkOutputs(@[w1, w2] & ok, t, tmp, "")
    check r.len == 1                       # once per extension
    check r[0].field == "outputFormat"
    check "'.wmv'" in r[0].msg
    check w1 in r[0].msg
    # outputFormat = mp4 makes .wmv inputs fine; no brand steps, no check.
    var t2 = t
    t2.outputFormat = "mp4"
    check checkOutputs(@[w1], t2, tmp, "").len == 0
    check checkOutputs(@[w1], BatchTemplate(outputSuffix: "_e"), tmp, "").len == 0
  test "brand steps refuse .flv (D-06)":
    var t = BatchTemplate(outputSuffix: "_e")
    t.brand.watermark = WatermarkConfig(enabled: true, imagePath: logo,
      position: "bottom-right", scale: 0.1, opacity: 1.0)
    let g = tmp / "g.flv"
    let r = checkOutputs(@[g], t, tmp, "")
    check r.len == 1
    check r[0].field == "outputFormat"
    check "'.flv'" in r[0].msg
    let hint = r[0].msg.split("set outputFormat to ")[^1]
    for c in ["mp4", "mov", "m4v", "mkv", "ts", "avi", "webm"]:
      check c in hint
    check "flv" notin hint
    # A .flv input is fine once outputFormat names a supported container.
    var t2 = t
    t2.outputFormat = "mp4"
    check checkOutputs(@[g], t2, tmp, "").len == 0
  test "checkOutputs rejects shared outputs (CR-01)":
    let a = tmp / "clip.mov"
    let b = tmp / "clip.mp4"
    let c = tmp / "clip.mkv"
    # Different extensions kept: no collision.
    check checkOutputs(@[a, b], BatchTemplate(outputSuffix: "_e"), tmp, "").len == 0
    # Same container: both map to clip_e.mp4.
    var ps = checkOutputs(@[a, b], BatchTemplate(outputSuffix: "_e", outputFormat: "mp4"), tmp, "")
    check ps.len == 1
    check ps[0].field == "output"
    check a in ps[0].msg and b in ps[0].msg and "clip_e.mp4" in ps[0].msg
    # Every collision is listed.
    ps = checkOutputs(@[a, b, c], BatchTemplate(outputSuffix: "_e", outputFormat: "mp4"), tmp, "")
    check ps.len == 2
    # NLE kinds collide too, also under an output dir.
    ps = checkOutputs(@[a, b], BatchTemplate(outputSuffix: "_e", outputFormat: "premiere"),
                      tmp, tmp / "out")
    check ps.len == 1 and "clip_e.xml" in ps[0].msg
    # Different folders do not collide.
    check checkOutputs(@[tmp / "x" / "clip.mov", tmp / "y" / "clip.mp4"],
      BatchTemplate(outputSuffix: "_e", outputFormat: "mp4"), tmp, tmp / "out").len == 0
  test "outputSuffix separators":
    for s in ["/x", "\\x", "a/b", "..x", "a..b"]:
      check validateAll(BatchTemplate(outputSuffix: s), ctxOk).has("outputSuffix")
    check not validateAll(BatchTemplate(outputSuffix: "_edited"), ctxOk).has("outputSuffix")
  test "defaultValidateCtx probes the linked build (BRAND-07)":
    let c = defaultValidateCtx(BatchTemplate())
    for n in ["overlay", "format", "scale", "colorchannelmixer", "pad", "setsar", "fps",
              "concat", "aresample", "aformat", "anullsrc", "ass"]:
      check n in c.caps.filters
    for n in ["png", "mjpeg"]:
      check n in c.caps.decoders
    for n in ["libx264", "aac", "libopus"]:
      check n in c.caps.encoders
    when defined(enable_vpx):
      check "libvpx-vp9" in c.caps.encoders
    check c.bundledFontErr == ""

suite "ffmpeg-hc presence and override (30-08, D-02)":
  var wm = BatchTemplate()
  setup:
    wm = BatchTemplate()
    wm.brand.watermark = WatermarkConfig(enabled: true, imagePath: logo,
      position: "bottom-right", scale: 0.1, opacity: 1.0)
  test "brand steps on, no ffmpeg-hc -> problem":
    var c = ctxOk
    c.brandBin = ""
    let r = validateAll(wm, c)
    check r.has("brand")
    check "ffmpeg-hc" in r.msgOf("brand") and "nimble make" in r.msgOf("brand")
    var t = BatchTemplate()
    t.brand.introOutro.introPath = intro
    check "ffmpeg-hc" in validateAll(t, c).msgOf("brand")
  test "brand steps off -> no ffmpeg-hc problem":
    var c = ctxOk
    c.brandBin = ""
    check validateAll(BatchTemplate(edit: "audio"), c).problems.len == 0
  test "override missing a needed filter -> problem naming it":
    var c = ctxOk
    c.brandOverride = "C:/tools/ffmpeg.exe"
    c.brandBin = c.brandOverride
    c.brandProbed = true
    c.brandBinCaps = allBrandCaps()
    c.brandBinCaps.filters = @["format", "scale", "concat"]
    let r = validateAll(wm, c)
    var hit = ""
    for p in r.problems:
      if "'overlay'" in p.msg: hit = p.msg
    check "HONEYCLIP_BRAND_FFMPEG" in hit
    check "C:/tools/ffmpeg.exe" in hit
    # Only the missing filters are reported, once each.
    var n = 0
    for p in r.problems:
      if "HONEYCLIP_BRAND_FFMPEG" in p.msg: inc n
    check n == 1
  test "override with every filter -> clean":
    var c = ctxOk
    c.brandOverride = "C:/tools/ffmpeg.exe"
    c.brandBin = c.brandOverride
    c.brandProbed = true
    c.brandBinCaps = allBrandCaps()
    check validateAll(wm, c).problems.len == 0
  test "override that cannot run -> problem":
    var c = ctxOk
    c.brandOverride = "C:/tools/ffmpeg.exe"
    c.brandBin = c.brandOverride
    c.brandProbed = true
    c.brandBinErr = "could not run C:/tools/ffmpeg.exe -filters (exit 127)"
    let r = validateAll(wm, c)
    check "HONEYCLIP_BRAND_FFMPEG" in r.msgOf("brand")
    check "exit 127" in r.msgOf("brand")
    check validateAll(BatchTemplate(edit: "audio"), c).problems.len == 0
  test "ffmpeg-hc that cannot run -> problem naming it (WR-01)":
    var c = ctxOk
    c.brandBin = "C:/app/build/bin/ffmpeg-hc.exe"
    c.brandProbed = true
    c.brandBinErr = "could not start"
    let m = validateAll(wm, c).msgOf("brand")
    check "ffmpeg-hc (C:/app/build/bin/ffmpeg-hc.exe)" in m
    check "could not start" in m
  test "ffmpeg-hc lacking a filter is judged by its own list (WR-01)":
    var c = ctxOk
    c.brandBin = "C:/app/ffmpeg-hc.exe"
    c.brandProbed = true
    c.brandBinCaps = allBrandCaps().without("overlay")
    let r = validateAll(wm, c)
    var hits: seq[string]
    for p in r.problems:
      if "'overlay'" in p.msg: hits.add p.msg
    # One problem, naming the binary, even though the in-process build has it.
    check hits.len == 1
    check "ffmpeg-hc (C:/app/ffmpeg-hc.exe)" in hits[0] and "nimble make" in hits[0]
  test "override judged on its own encoders and decoders (WR-03)":
    var c = ctxOk
    c.brandOverride = "C:/tools/lgpl-ffmpeg.exe"
    c.brandBin = c.brandOverride
    c.brandProbed = true
    c.brandBinCaps = allBrandCaps().without("libx264").without("png")
    # The in-process build has both; the override does not.
    let r = validateAll(wm, c)
    var enc, dec = ""
    for p in r.problems:
      if "libx264" in p.msg: enc = p.msg
      if "png decoder" in p.msg: dec = p.msg
    check "HONEYCLIP_BRAND_FFMPEG (C:/tools/lgpl-ffmpeg.exe)" in enc
    check "HONEYCLIP_BRAND_FFMPEG" in dec and ".png" in dec
    # .webm output needs VP9 and Opus from the override too.
    var w = wm
    w.outputFormat = "webm"
    c.brandBinCaps = allBrandCaps().without("libvpx-vp9")
    check "libvpx-vp9" in validateAll(w, c).msgOf("outputFormat")
    check brandCaps(c).encoders == c.brandBinCaps.encoders
    # Not probed: the in-process build is the judge.
    c.brandProbed = false
    check brandCaps(c).encoders == c.caps.encoders
  test "outputFormat with a leading dot (IN-01)":
    var t = wm
    for f in [".webm", " .WEBM ", "webm"]:
      t.outputFormat = f
      var encs: seq[string]
      for n in brandNeeds(t):
        if n.kind == "encoder":
          encs.add n.name
          check n.ext == ".webm"
      check encs == @["libvpx-vp9", "libopus"]
    t.outputFormat = ".mp4"
    for n in brandNeeds(t):
      if n.kind == "encoder": check n.ext == ".mp4"
    # A missing VP9 encoder is reported once, by brandNeeds, not again per file.
    t.outputFormat = ".webm"
    let caps = allBrandCaps().without("libvpx-vp9")
    check checkOutputs(@[tmp / "a.webm"], t, tmp, tmp / "out", caps).len == 0
  test "parseCodecList reads ffmpeg -encoders / -decoders output":
    let txt = "Encoders:\n V..... = Video\n A..... = Audio\n .F.... = Frame-level multithreading\n" &
      " ------\n V....D libx264              libx264 H.264 (codec h264)\r\n" &
      " A....D aac                  AAC (Advanced Audio Coding)\n" &
      " VF...D png                  PNG image\n"
    check parseCodecList(txt) == @["libx264", "aac", "png"]
  test "parseFilterList reads ffmpeg -filters output":
    let txt = "Filters:\n  T.. = Timeline support\n  .S. = Slice threading\n" &
      "  A = Audio input/output\n  | = Source or sink filter\n" &
      " ... aresample         A->A       Resample audio data.\n" &
      " TSC overlay           VV->V      Overlay a video source on top of the input.\n" &
      " ... concat            N->N       Concatenate audio and video streams.\n" &
      " ... anullsrc          |->A       Null audio source.\n" &
      " TS fps                V->V       Force constant framerate.\r\n"
    check parseFilterList(txt) == @["aresample", "overlay", "concat", "anullsrc", "fps"]
  test "defaultValidateCtx finds ffmpeg-hc in this repo":
    let saved = getEnv("HONEYCLIP_BRAND_FFMPEG")
    delEnv("HONEYCLIP_BRAND_FFMPEG")
    let c = defaultValidateCtx(BatchTemplate())
    check c.brandOverride == ""
    # No brand steps: the brand ffmpeg is never run (WR-01, IN-02).
    check not c.brandProbed
    check c.brandBinCaps.filters.len == 0
    if saved != "": putEnv("HONEYCLIP_BRAND_FFMPEG", saved)
  test "defaultValidateCtx probes HONEYCLIP_BRAND_FFMPEG once":
    let repo = currentSourcePath().parentDir.parentDir.parentDir
    var hc = ""
    for cand in [repo / "ffmpeg-hc.exe", repo / "ffmpeg-hc", repo / "build" / "bin" / "ffmpeg-hc.exe",
                 repo / "build" / "bin" / "ffmpeg-hc"]:
      if fileExists(cand):
        hc = cand
        break
    if hc == "":
      skip()
    else:
      let saved = getEnv("HONEYCLIP_BRAND_FFMPEG")
      putEnv("HONEYCLIP_BRAND_FFMPEG", hc)
      let c = defaultValidateCtx(wm)
      check c.brandOverride == hc
      check c.brandBin == hc
      check c.brandProbed
      check c.brandBinErr == ""
      for n in BrandFilterNames:
        check n in c.brandBinCaps.filters
      for n in ["libx264", "aac", "libopus"]:
        check n in c.brandBinCaps.encoders
      for n in BrandDecoderNames:
        check n in c.brandBinCaps.decoders
      check validateAll(wm, c).problems.len == 0
      # No brand steps: not run at all.
      check not defaultValidateCtx(BatchTemplate(edit: "audio")).brandProbed
      putEnv("HONEYCLIP_BRAND_FFMPEG", tmp / "no-such-ffmpeg.exe")
      let bad = defaultValidateCtx(wm)
      check bad.brandBinErr != ""
      check validateAll(wm, bad).has("brand")
      # A file that exists but cannot start (a stale or broken binary).
      let junk = tmp / "junk-ffmpeg.exe"
      writeFile(junk, "not a program")
      when not defined(windows):
        setFilePermissions(junk, {fpUserRead, fpUserWrite, fpUserExec})
      putEnv("HONEYCLIP_BRAND_FFMPEG", junk)
      let junkErr = defaultValidateCtx(wm).brandBinErr
      check "could not run -filters: " in junkErr
      check "exit 124" notin junkErr
      if saved != "": putEnv("HONEYCLIP_BRAND_FFMPEG", saved)
      else: delEnv("HONEYCLIP_BRAND_FFMPEG")
