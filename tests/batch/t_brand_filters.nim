## Phase 30 Wave 0 (BRAND-07): the linked FFmpeg libraries contain every filter,
## decoder and encoder that brand steps (watermark, intro/outro join, burned
## captions) need, and every brand graph string parses with
## avfilter_graph_parse2 against the linked libavfilter.
##
## Red until the FFmpeg rebuild in plan 30-01 (overlay, colorchannelmixer,
## concat, fps, setsar, ass, zlib/PNG and libass were not compiled in before).

import std/[unittest, os, strutils]
import ffmpeg
import brand/[watermark, concat]
import render/captions

const BrandFilters = ["overlay", "colorchannelmixer", "concat", "fps", "setsar",
  "ass", "scale", "pad", "format", "aresample", "aformat", "anullsrc", "buffer",
  "abuffer", "buffersink", "abuffersink"]

proc parses(graph: string): cint =
  ## avfilter_graph_parse2 result for `graph` in a fresh filter graph.
  var g = avfilter_graph_alloc()
  doAssert g != nil
  var ins, outs: ptr AVFilterInOut
  result = avfilter_graph_parse2(g, graph.cstring, addr ins, addr outs)
  avfilter_inout_free(addr ins)
  avfilter_inout_free(addr outs)
  avfilter_graph_free(addr g)

suite "filters":
  for name in BrandFilters:
    test "filter " & name:
      let f = avfilter_get_by_name(name.cstring)
      if f == nil: echo "  missing filter: ", name
      check f != nil

suite "codecs":
  for name in ["png", "mjpeg"]:
    test "decoder " & name:
      let c = avcodec_find_decoder_by_name(name.cstring)
      if c == nil: echo "  missing decoder: ", name
      check c != nil
  var encoders = @["libx264", "aac", "libopus"]
  when defined(enable_vpx):
    encoders.add "libvpx-vp9"
  for name in encoders:
    test "encoder " & name:
      let c = avcodec_find_encoder_by_name(name.cstring)
      if c == nil: echo "  missing encoder: ", name
      check c != nil

const AssBody = """[Script Info]
ScriptType: v4.00+
PlayResX: 320
PlayResY: 240

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,Arial,24,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,1,0,2,10,10,10,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,Hello
"""

suite "graphs parse":
  test "watermark graph (opacity < 1)":
    let g = buildWatermarkGraph(wpBottomRight, 10, 10, 0.1, 0.8, 320)
    check "colorchannelmixer" in g
    let rc = parses(g)
    if rc < 0: echo "  graph: ", g, " rc=", rc
    check rc >= 0

  test "join graph (intro/main/outro)":
    let intro = ClipProps(width: 640, height: 360, fps: "30/1", hasAudio: false, duration: 1.0)
    let mainC = ClipProps(width: 320, height: 240, fps: "25/1", hasAudio: true,
                          sampleRate: 44100, channels: 1, duration: 2.0)
    let outro = ClipProps(width: 320, height: 240, fps: "25/1", hasAudio: true,
                          sampleRate: 48000, channels: 2, duration: 1.0)
    let (g, hasAudio) = buildJoinGraph(@[intro, mainC, outro], 1)
    check hasAudio
    let rc = parses(g)
    if rc < 0: echo "  graph: ", g, " rc=", rc
    check rc >= 0

  test "ASS caption filter (drive colon, space, apostrophe, non-ASCII path)":
    # ass init opens the file at parse time, so the file must really exist.
    let dir = getTempDir() / "hc ass 'ü'"
    removeDir(dir)
    createDir(dir)
    defer: removeDir(dir)
    let assPath = dir / "caps 'x'.ass"
    writeFile(assPath, AssBody)
    let fonts = dir / "fonts"
    createDir(fonts)
    let g = buildASSFilter(assPath, fonts)
    when defined(windows):
      check "\\:" in g   # the drive colon was escaped
    let rc = parses(g)
    if rc < 0: echo "  graph: ", g, " rc=", rc
    check rc >= 0
