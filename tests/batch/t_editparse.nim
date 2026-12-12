import std/unittest
import std/strutils
import log, util/editparse, analyze/presets

suite "editparse raising seam":
  test "errorRaises defaults false":
    check errorRaises == false

  test "parseActions invalid raises":
    errorRaises = true
    try:
      expect HoneyclipError:
        discard parseActions("cut()")
      try:
        discard parseActions("cut()")
      except HoneyclipError as e:
        check "Invalid action" in e.msg
    finally:
      errorRaises = false

  test "parseMargin":
    errorRaises = true
    try:
      expect HoneyclipError:
        discard parseMargin("200ms")
      discard parseMargin("0.2s")
      discard parseMargin("5")
      discard parseMargin("0.2s,0.5s")
    finally:
      errorRaises = false

  test "parseActions valid":
    check parseActions("cut").len == 1
    check parseActions("cut")[0].kind == actCut
    check parseActions("nil").len == 0
    check parseActions("cut,speed:2").len == 2
    check parseActions("volume:0.8")[0].kind == actVolume

  test "parseEngageValue":
    errorRaises = true
    try:
      expect HoneyclipError:
        discard parseEngageValue("bogus")
      discard parseEngageValue("50")
      discard parseEngageValue("viral")
    finally:
      errorRaises = false
