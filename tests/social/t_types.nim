import std/[unittest, strutils]
import ../../src/social/types

suite "social types":
  test "parsePlatform":
    check parsePlatform("YouTube") == pYoutube
    check parsePlatform(" tiktok ") == pTiktok
    try:
      discard parsePlatform("yt")
      check false
    except ValueError as e:
      check "youtube" in e.msg and "tiktok" in e.msg and "instagram" in e.msg
  test "parsePlatformList":
    check parsePlatformList("youtube, tiktok,youtube") == @[pYoutube, pTiktok]
    expect ValueError: discard parsePlatformList("")
  test "parsePrivacy":
    check parsePrivacy("Public") == prPublic
    try:
      discard parsePrivacy("friends")
      check false
    except ValueError as e:
      check "private" in e.msg and "unlisted" in e.msg and "public" in e.msg
  test "labels":
    check platformLabel(pTiktok) == "TikTok"
    check $pInstagram == "instagram"
