import std/[unittest, os, strutils]
import batch/templates

var counter = 0

proc writeTmp(body: string): string =
  inc counter
  result = getTempDir() / ("hc_t25_" & $counter & ".toml")
  writeFile(result, body)

suite "template brand shapes":
  test "shape A: [brand.*] headers":
    let p = writeTmp("""
edit = "audio"

[brand.watermark]
enabled = true
imagePath = "/abs/logo.png"
position = "top-left"
scale = 0.2
opacity = 0.5

[brand.introOutro]
introPath = "/abs/intro.mp4"
outroPath = "/abs/outro.mp4"

[brand.captionStyle]
enabled = true
preset = "modern"
""")
    defer: removeFile(p)
    let t = loadTemplate(p)
    check t.brand.watermark.enabled
    check t.brand.watermark.position == "top-left"
    check t.brand.watermark.scale == 0.2
    check t.brand.watermark.opacity == 0.5
    check t.brand.introOutro.introPath == "/abs/intro.mp4"
    check t.brand.introOutro.outroPath == "/abs/outro.mp4"
    check t.brand.captionStyle.enabled
    check t.brand.captionStyle.preset == "modern"

  test "shape B: inline tables under [brand]":
    let p = writeTmp("""
[brand]
watermark = { enabled = true, imagePath = "/abs/logo.png", scale = 0.3 }
introOutro = { introPath = "/abs/intro.mp4" }
captionStyle = { enabled = true, preset = "modern", fontSize = 64 }
""")
    defer: removeFile(p)
    let t = loadTemplate(p)
    check t.brand.watermark.enabled
    check t.brand.watermark.scale == 0.3
    check t.brand.introOutro.introPath == "/abs/intro.mp4"
    check t.brand.captionStyle.fontSize == 64
    check t.brand.captionStyle.enabled

  test "shape C: brand and post headers mixed":
    let p = writeTmp("""
[brand.watermark]
enabled = true
imagePath = "/abs/logo.png"

[post]
enabled = true
title = "hi"

[post.youtube]
privacy = "public"
""")
    defer: removeFile(p)
    let t = loadTemplate(p)
    check t.brand.watermark.enabled
    check t.post.enabled
    check t.post.title == "hi"
    check t.post.youtube.privacy == "public"

  test "captionStyle without enabled is off":
    let p = writeTmp("[brand.captionStyle]\npreset = \"modern\"\n")
    defer: removeFile(p)
    check not loadTemplate(p).brand.captionStyle.enabled

  test "captionStyle booleans: unset vs explicit false (WR-03)":
    var p = writeTmp("[brand.captionStyle]\nenabled = true\noutline = false\nshadow = true\n")
    var c = loadTemplate(p).brand.captionStyle
    removeFile(p)
    check c.outline == some(false)
    check c.shadow == some(true)
    check c.backgroundBox.isNone
    p = writeTmp("[brand]\ncaptionStyle = { enabled = true, backgroundBox = false }\n")
    c = loadTemplate(p).brand.captionStyle
    removeFile(p)
    check c.backgroundBox == some(false)
    check c.outline.isNone

  test "engage integer, string, comment, sub-table":
    var p = writeTmp("engage = 50\n")
    check loadTemplate(p).engage == "50"
    removeFile(p)
    p = writeTmp("engage = \"viral\"\n")
    check loadTemplate(p).engage == "viral"
    removeFile(p)
    p = writeTmp("engage = 50 # comment\n")
    check loadTemplate(p).engage == "50"
    removeFile(p)
    check quoteNumericEngage("[post]\nengage = 5\n") == "[post]\nengage = 5\n"

  test "gpu key decodes":
    var p = writeTmp("engage = 50\ngpu = \"cuda\"\n")
    let t = loadTemplate(p)
    removeFile(p)
    check t.gpu == "cuda"
    check "gpu" notin t.toArgs() and "--gpu" notin t.toArgs()
    p = writeTmp("engage = 50\n")
    check loadTemplate(p).gpu == ""
    removeFile(p)

  test "unknown key still rejected":
    let p = writeTmp("bogusKey = 1\n")
    defer: removeFile(p)
    try:
      discard loadTemplate(p)
      check false
    except IOError as e:
      check "bogusKey" in e.msg

suite "brand defaults and paths":
  test "defaults on zero watermark":
    var b: BrandConfig
    applyBrandDefaults(b)
    check b.watermark.scale == 0.1
    check b.watermark.opacity == 1.0
    check b.watermark.offsetX == 10
    check b.watermark.offsetY == 10
    check b.watermark.position == "bottom-right"

  test "explicit values kept":
    var b: BrandConfig
    b.watermark.scale = 0.15
    b.watermark.opacity = 0.8
    b.watermark.offsetX = 4
    b.watermark.position = "top-left"
    applyBrandDefaults(b)
    check b.watermark.scale == 0.15
    check b.watermark.opacity == 0.8
    check b.watermark.offsetX == 4
    check b.watermark.offsetY == 10
    check b.watermark.position == "top-left"

  test "relative paths resolve against template dir":
    let base = getTempDir() / "hc t25 dir"
    let tpl = base / "tpl dir"
    createDir(tpl)
    defer: removeDir(base)
    let p = tpl / "t.toml"
    writeFile(p, """
[brand.watermark]
imagePath = "logo.png"

[brand.introOutro]
introPath = "../clips/intro.mp4"
outroPath = ""

[brand.captionStyle]
fontPath = "../fonts/f.ttf"
""")
    let t = loadTemplate(p)
    check t.brand.watermark.imagePath == normalizedPath(tpl / "logo.png")
    check t.brand.introOutro.introPath == normalizedPath(base / "clips" / "intro.mp4")
    check t.brand.introOutro.outroPath == ""
    check t.brand.captionStyle.fontPath == normalizedPath(base / "fonts" / "f.ttf")

  test "absolute path unchanged; relative template path uses its own dir":
    let abs = absolutePath(getTempDir() / "abs_logo.png")
    var b: BrandConfig
    b.watermark.imagePath = abs
    resolveBrandPaths(b, "/somewhere/else")
    check b.watermark.imagePath == abs

    let d = getTempDir() / "hc_t25_rel"
    createDir(d)
    defer: removeDir(d)
    writeFile(d / "t.toml", "[brand.watermark]\nimagePath = \"l.png\"\n")
    let old = getCurrentDir()
    setCurrentDir(getTempDir())
    defer: setCurrentDir(old)
    let t = loadTemplate("hc_t25_rel" / "t.toml")
    check t.brand.watermark.imagePath == normalizedPath(absolutePath(d) / "l.png")
