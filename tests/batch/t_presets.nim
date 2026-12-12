import std/[unittest, strutils]
import log, render/captions, cmds/caption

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
