import std/[unittest, strutils]
import batch/templates

suite "toArgs contract":
  test "normaliseAction":
    check normaliseAction("cut()").val == "cut"
    check "'cut()'" in normaliseAction("cut()").note
    check "'cut'" in normaliseAction("cut()").note
    check normaliseAction("nil()").val == "nil"
    check normaliseAction("cut") == ("cut", "")
    check normaliseAction("cut(),speed:2").val == "cut,speed:2"
    check normaliseAction("cut(),speed:2").note != ""
    check normaliseAction(" volume:0.8 ") == ("volume:0.8", "")
  test "all fields":
    let t = BatchTemplate(edit: "audio", margin: "0.2s", whenSilent: "cut()",
      whenNormal: "nil()", outputFormat: "mp4", engage: "viral")
    check t.toArgs == @["--edit", "audio", "--margin", "0.2s", "--when-silent",
      "cut", "--when-normal", "nil", "--engage=viral"]
  test "engage number":
    check BatchTemplate(engage: "50").toArgs == @["--engage=50"]
  test "export kinds":
    check BatchTemplate(outputFormat: "premiere").toArgs == @["-ex", "premiere"]
    check BatchTemplate(outputFormat: "final-cut-pro:version=10").toArgs ==
      @["-ex", "final-cut-pro:version=10"]
    for f in ["mov", "default", "", "mp4"]:
      check BatchTemplate(outputFormat: f).toArgs.len == 0
  test "analysis flags never emitted":
    check BatchTemplate(noFaces: true, noTranscript: true).toArgs.len == 0
  test "brand never emitted":
    var t = BatchTemplate()
    t.brand.watermark.enabled = true
    t.brand.watermark.imagePath = "a.png"
    t.brand.introOutro.introPath = "i.mp4"
    t.brand.introOutro.outroPath = "o.mp4"
    t.brand.captionStyle.enabled = true
    t.brand.captionStyle.preset = "tiktok"
    check t.toArgs.len == 0
  test "legacyNotices":
    let n = legacyNotices(BatchTemplate(whenSilent: "cut()", whenNormal: "nil"))
    check n.len == 1
    check n[0].startsWith("whenSilent:")
