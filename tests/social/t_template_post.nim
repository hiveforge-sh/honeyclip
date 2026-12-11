import std/[unittest, os, strutils]
import batch/templates

proc writeTmp(name, body: string): string =
  result = getTempDir() / name
  writeFile(result, body)

suite "template [post] section":
  test "loads shared and override blocks":
    let p = writeTmp("hc_post1.toml", """
edit = "audio"

[post]
enabled = true
to = ["youtube", "tiktok"]
title = "${VIDEO_TITLE}"
tags = ["a", "b"]
privacy = "unlisted"

[post.instagram]
privacy = "public"
tagsMode = "none"
""")
    defer: removeFile(p)
    let t = loadTemplate(p)
    check t.post.enabled
    check t.post.to == @["youtube", "tiktok"]
    check t.post.title == "${VIDEO_TITLE}"
    check t.post.tags == @["a", "b"]
    check t.post.privacy == "unlisted"
    check t.post.instagram.privacy == "public"
    check t.post.instagram.tagsMode == "none"
    check t.post.youtube.title == ""
    check validateTemplate(t).len == 0

  test "template without [post] still loads":
    let p = writeTmp("hc_post2.toml", "edit = \"audio\"\n")
    defer: removeFile(p)
    let t = loadTemplate(p)
    check not t.post.enabled
    check t.post.to.len == 0
    check t.post.title == ""

  test "validation warnings":
    let p = writeTmp("hc_post3.toml", """
[post]
to = ["myspace"]
privacy = "friends"
tagsMode = "weird"

[post.tiktok]
privacy = "friends"
""")
    defer: removeFile(p)
    let w = validateTemplate(loadTemplate(p)).join("\n")
    check "friends" in w
    check "myspace" in w
    check "weird" in w
    check "[post.tiktok]" in w

  test "toArgs unchanged by [post]":
    let p = writeTmp("hc_post4.toml", """
edit = "audio"

[post]
enabled = true
title = "x"
""")
    defer: removeFile(p)
    check loadTemplate(p).toArgs() == @["--edit", "audio"]

  test "override block with comments, multi-line tags and no [post] header":
    let p = writeTmp("hc_post5.toml", """
[post.youtube]
title = "A # not a comment"  # real comment
tags = [
  "x",
  "y",
]
privacy = "public"
""")
    defer: removeFile(p)
    let t = loadTemplate(p)
    check t.post.youtube.title == "A # not a comment"
    check t.post.youtube.tags == @["x", "y"]
    check t.post.youtube.privacy == "public"
