import std/[unittest, strutils, os]
import batch/[validate, templates, discover]

let ctxOk = ValidateCtx(whisperFilter: true, whisperModel: "x.bin", ffmpeg: "ffmpeg.exe")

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
  test "brand steps need ffmpeg (WR-06)":
    var noFf = ctxOk
    noFf.ffmpeg = ""
    check "HONEYCLIP_FFMPEG" in validateAll(wm, noFf).msgOf("brand")
    var t = BatchTemplate()
    t.brand.introOutro.outroPath = intro
    check validateAll(t, noFf).has("brand")
    t = BatchTemplate()
    t.brand.captionStyle = CaptionStyleConfig(enabled: true)
    check validateAll(t, noFf).has("brand")
    # No brand steps: ffmpeg is not needed.
    check validateAll(BatchTemplate(edit: "audio"), noFf).problems.len == 0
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
    r = validateAll(t, ValidateCtx(whisperFilter: false, whisperModel: "x"))
    check "whisper" in r.msgOf("brand.captionStyle")
    r = validateAll(t, ValidateCtx(whisperFilter: true, whisperModel: ""))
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
  test "defaultValidateCtx runs":
    discard defaultValidateCtx()
