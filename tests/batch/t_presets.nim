import std/[unittest, strutils]
import log, render/captions, cmds/caption, brand/styles

suite "caption preset single source":
  setup:
    errorRaises = true
  teardown:
    errorRaises = false

  test "names":
    check @CaptionPresetNames == @["traditional", "modern", "tiktok"]
  test "isKnownCaptionPreset":
    check isKnownCaptionPreset("tiktok")
    check isKnownCaptionPreset("Modern")
    check not isKnownCaptionPreset("bogus")
    check not isKnownCaptionPreset("")
  test "tiktok == modern":
    let a = getPreset("tiktok")
    let m = getPreset("modern")
    check a.fontSize == m.fontSize
    check a.position == m.position
    check a.backgroundBox == m.backgroundBox
  test "bogus style raises":
    var msg = ""
    try:
      discard parseCaptionStyle(@["--style", "bogus"])
    except HoneyclipError as e:
      msg = e.msg
    check "traditional, modern, tiktok" in msg
  test "tiktok parses":
    check parseCaptionStyle(@["--style", "tiktok"]).fontSize == getPreset("tiktok").fontSize

suite "brand/styles wiring":
  test "toCaptionStyle matches parseCaptionStyle per preset":
    for name in CaptionPresetNames:
      let a = toCaptionStyle(CaptionOverrides(preset: name))
      let b = parseCaptionStyle(@["--style", name])
      check a.fontSize == b.fontSize
      check a.color == b.color
      check a.position == b.position
      check a.outline == b.outline
      check a.backgroundBox == b.backgroundBox
  test "boolean overrides":
    check toCaptionStyle(CaptionOverrides(preset: "traditional", backgroundBox: true)).backgroundBox
    check toCaptionStyle(CaptionOverrides(preset: "traditional", shadow: true)).shadow
    check toCaptionStyle(CaptionOverrides(preset: "traditional", outline: true)).outline
  test "re-export":
    check isKnownCaptionPreset("tiktok")
