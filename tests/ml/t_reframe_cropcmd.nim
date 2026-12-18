## F-07 regression tests (31-14): reframe crop commands and the piecewise
## crop expression that replaced sendcmd (DEC-8, Branch B route B2).
##
## F-07: FFmpeg 6.1.1 segfaulted when a runtime `crop y` command reached
## vf_crop with an empty argument. 31-13 found honeyclip's crop.cmd valid and
## FFmpeg's own heap copy corrupted; route B2 removes sendcmd entirely, so
## the crop motion is one expression of t given at launch, and the command
## text is still validated before it is used.

import std/[unittest, strutils]
import ../../src/reframe/compositor
import ../../src/reframe/crop

# crop.cmd of every face4k_20s run in 31-13 (md5 9d3e30ad..., 18 lines, 530 bytes)
const face4kCmd = """0.017 crop x 1172, crop y 0;
0.716 crop x 1171, crop y 0;
1.715 crop x 1172, crop y 0;
2.015 crop x 1173, crop y 0;
5.712 crop x 1174, crop y 0;
6.411 crop x 1173, crop y 0;
6.711 crop x 1172, crop y 0;
6.878 crop x 1171, crop y 0;
7.710 crop x 1172, crop y 0;
8.010 crop x 1173, crop y 0;
10.008 crop x 1172, crop y 0;
10.708 crop x 1171, crop y 0;
12.706 crop x 1172, crop y 0;
13.006 crop x 1173, crop y 0;
14.005 crop x 1172, crop y 0;
14.704 crop x 1171, crop y 0;
16.703 crop x 1172, crop y 0;
17.002 crop x 1173, crop y 0;
"""

# The string FFmpeg actually parsed in 31-07 crash core 559
# (evidence/26-3-f07-rootcause.log section 7): last command has no y argument.
const core559Cmd = """0.017 crop x 1172, crop y 0;
0.716 crop x 1171, crop y 0;
1.715 crop x 1172, crop y 0;
2.015 crop x 1173, crop y"""

proc movingComp(yEnd = 0): Compositor =
  ## Plan spec: two keyframes, x 100 -> 300, 607x1080 crop. With yEnd > 0 the
  ## crop also moves down (use a source taller than 1080 then).
  result = newCompositor()
  result.addKeyframe(0.0, CropRegion(x: 100, y: 0, width: 607, height: 1080,
                                     timestamp: 0.0), trackId = 0)
  result.addKeyframe(2.0, CropRegion(x: 300, y: yEnd, width: 607, height: 1080,
                                     timestamp: 2.0), trackId = 0)

# --- minimal evaluator for the expression grammar the builder emits ---------
# sum  := item (('+'|'-') item)*      item := '(' sum ')' | ['-'] INT ['*gte(t,' DEC ')']
# with FFmpeg semantics gte(a,b) = a >= b.

proc evalAxis(e: string; t: float): int =
  var s = e
  if s.len >= 2 and s[0] == '\'' and s[^1] == '\'':
    s = s[1 .. ^2]
  var i = 0
  proc readInt(s: string; i: var int): int =
    let st = i
    while i < s.len and s[i] in Digits: inc i
    doAssert i > st, "expected integer at " & $st & " in " & s
    parseInt(s[st ..< i])
  proc sum(s: string; i: var int; t: float): int
  proc item(s: string; i: var int; t: float): int =
    if s[i] == '(':
      inc i
      result = sum(s, i, t)
      doAssert s[i] == ')', "expected ) at " & $i
      inc i
      return
    var sign = 1
    if s[i] == '-':
      sign = -1; inc i
    let d = readInt(s, i)
    if s.continuesWith("*gte(t,", i):
      i += "*gte(t,".len
      let st = i
      while i < s.len and s[i] != ')': inc i
      let thr = parseFloat(s[st ..< i])
      inc i  # ')'
      result = if t >= thr: sign * d else: 0
    else:
      result = sign * d
  proc sum(s: string; i: var int; t: float): int =
    result = item(s, i, t)
    while i < s.len and s[i] in {'+', '-'}:
      if s[i] == '+':
        inc i
        result += item(s, i, t)
      else:
        inc i
        result -= item(s, i, t)
  result = sum(s, i, t)
  doAssert i == s.len, "trailing text at " & $i & " in " & s

proc chainShape(e: string): (int, int) =
  ## (longest run of '+' at one parenthesis level + 1, deepest nesting).
  ## FFmpeg 9.0 rejects a flat sum of about 99 or more terms
  ## ("Failed to configure input pad" on crop), so the builder must nest.
  var runs = @[1]
  var longest = 1
  var depth = 0
  var deepest = 0
  var inGte = 0
  var i = 0
  while i < e.len:
    if e.continuesWith("gte(", i):
      inc inGte; i += 4; continue
    case e[i]
    of '(':
      runs.add 1; inc depth; deepest = max(deepest, depth)
    of ')':
      if inGte > 0: dec inGte
      else:
        longest = max(longest, runs.pop()); dec depth
    of '+', '-':
      if i > 0 and e[i - 1] notin {'+', '(', ','}: inc runs[^1]
    else: discard
    inc i
  for r in runs: longest = max(longest, r)
  (longest, deepest)

proc axisExpr(filter, key: string): string =
  ## Pull `key=` out of crop=w=..:h=..:x=..:y=.. (values contain no ':').
  doAssert filter.startsWith("crop=")
  for part in filter["crop=".len .. ^1].split(':'):
    if part.startsWith(key & "="):
      return part[key.len + 1 .. ^1]
  doAssert false, "no " & key & " in " & filter

proc valueAt(filter: string; t: float): (int, int) =
  (evalAxis(axisExpr(filter, "x"), t), evalAxis(axisExpr(filter, "y"), t))

proc ccFrom(text: string; w = 1214, h = 2160, x = 1173, y = 0): CropCommands =
  CropCommands(width: w, height: h, x: x, y: y, commands: text)

suite "F-07 validateCropCommands":
  test "generator output for a normal moving crop is valid":
    let cc = movingComp().generateCropCommands()
    check cc.commands.len > 0
    check validateCropCommands(cc.commands, 1920, 1080, 607, 1080) == ""

  test "face4k_20s crop.cmd from 31-13 is valid":
    check validateCropCommands(face4kCmd, 3840, 2160, 1214, 2160) == ""

  test "empty text is valid (static crop)":
    check validateCropCommands("", 3840, 2160, 1214, 2160) == ""

  test "31-13 core 559 line `2.015 crop x 1173, crop y` is rejected (line 4)":
    let err = validateCropCommands(core559Cmd, 3840, 2160, 1214, 2160)
    check err != ""
    check "line 4" in err
    check "2.015 crop x 1173, crop y" in err

  test "empty argument is rejected":
    let err = validateCropCommands("0.017 crop x , crop y 0;\n", 1920, 1080, 607, 1080)
    check err != ""
    check "line 1" in err

  test "missing argument is rejected":
    check "line 1" in validateCropCommands("0.017 crop x;\n", 1920, 1080, 607, 1080)

  test "non-numeric argument is rejected":
    check "line 1" in validateCropCommands("0.017 crop x nan, crop y 0;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands("0.017 crop x 10, crop y inf;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands("0.017 crop x 1.5, crop y 0;\n", 1920, 1080, 607, 1080)

  test "missing trailing semicolon is rejected":
    check "line 2" in validateCropCommands(
      "0.017 crop x 10, crop y 0;\n0.033 crop x 11, crop y 0\n", 1920, 1080, 607, 1080)

  test "bad timestamp is rejected":
    check "line 1" in validateCropCommands("-0.017 crop x 10, crop y 0;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands(" crop x 10, crop y 0;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands("abc crop x 10, crop y 0;\n", 1920, 1080, 607, 1080)

  test "timestamps must increase":
    check "line 2" in validateCropCommands(
      "0.500 crop x 10, crop y 0;\n0.500 crop x 11, crop y 0;\n", 1920, 1080, 607, 1080)
    check "line 2" in validateCropCommands(
      "0.500 crop x 10, crop y 0;\n0.400 crop x 11, crop y 0;\n", 1920, 1080, 607, 1080)

  test "x or y out of range is rejected":
    # x range 0..1920-607 = 0..1313, y range 0..0
    check validateCropCommands("0.017 crop x 1313, crop y 0;\n", 1920, 1080, 607, 1080) == ""
    check "line 1" in validateCropCommands("0.017 crop x 1314, crop y 0;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands("0.017 crop x -1, crop y 0;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands("0.017 crop x 10, crop y 1;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands("0.017 crop x 10, crop y -1;\n", 1920, 1080, 607, 1080)

  test "wrong target or command is rejected":
    check "line 1" in validateCropCommands("0.017 scale x 10, crop y 0;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands("0.017 crop y 10, crop x 0;\n", 1920, 1080, 607, 1080)
    check "line 1" in validateCropCommands("0.017 crop x 10, crop y 0, crop x 1;\n", 1920, 1080, 607, 1080)

suite "F-07 generateCropCommands edge cases stay valid":
  test "equal keyframe timestamps":
    var comp = newCompositor()
    comp.addKeyframe(1.0, CropRegion(x: 100, y: 0, width: 607, height: 1080), 0)
    comp.addKeyframe(1.0, CropRegion(x: 900, y: 0, width: 607, height: 1080), 0)
    comp.addKeyframe(3.0, CropRegion(x: 500, y: 0, width: 607, height: 1080), 0)
    let cc = comp.generateCropCommands()
    check validateCropCommands(cc.commands, 1920, 1080, 607, 1080) == ""

  test "zero-duration span":
    var comp = newCompositor()
    comp.addKeyframe(2.0, CropRegion(x: 100, y: 0, width: 607, height: 1080), 0)
    comp.addKeyframe(2.0, CropRegion(x: 300, y: 0, width: 607, height: 1080), 0)
    let cc = comp.generateCropCommands()
    check cc.commands == ""
    check validateCropCommands(cc.commands, 1920, 1080, 607, 1080) == ""

  test "single keyframe":
    var comp = newCompositor()
    comp.addKeyframe(0.0, CropRegion(x: 100, y: 0, width: 607, height: 1080), 0)
    let cc = comp.generateCropCommands()
    check cc.commands == ""
    check cc.width == 607

suite "F-07 piecewise crop expression (route B2, no sendcmd)":
  test "thresholds sit half a microsecond before the command time":
    check thresholdStr(2_015_000) == "2.0149995"
    check thresholdStr(17_000) == "0.0169995"
    check thresholdStr(10_008_000) == "10.0079995"

  test "parseCropSteps reads time in microseconds and the integers":
    let st = parseCropSteps(face4kCmd)
    check st.len == 18
    check st[0] == CropStep(us: 17_000, x: 1172, y: 0)
    check st[^1] == CropStep(us: 17_002_000, x: 1173, y: 0)

  test "face4k_20s: value at each command timestamp equals that command's X/Y":
    let cc = ccFrom(face4kCmd)
    let f = buildCropFilter(cc)
    check f != ""
    check "sendcmd" notin f
    check f.startsWith("crop=w=1214:h=2160:x=")
    check f.len < MaxCropFilterLen
    check valueAt(f, 0.0) == (1173, 0)
    var prev = (1173, 0)
    for s in parseCropSteps(face4kCmd):
      let t = s.us.float / 1e6
      check valueAt(f, t) == (s.x, s.y)
      check valueAt(f, t - 1e-6) == prev   # one microsecond earlier: old value
      prev = (s.x, s.y)
    check valueAt(f, 20.0) == prev

  test "moving keyframes: expression follows every generated command":
    let cc = movingComp(yEnd = 40).generateCropCommands()
    check validateCropCommands(cc.commands, 1920, 1200, 607, 1080) == ""
    let f = buildCropFilter(cc)
    check f != ""
    check valueAt(f, 0.0) == (100, 0)
    let steps = parseCropSteps(cc.commands)
    check steps.len > 5
    var prev = (100, 0)
    for s in steps:
      let t = s.us.float / 1e6
      check valueAt(f, t) == (s.x, s.y)
      check valueAt(f, t - 1e-6) == prev
      prev = (s.x, s.y)
    # the last 60 fps step lands just before the end keyframe (x 296, y 39)
    check prev[0] > 290 and prev[1] > 35

  test "static crop gives a plain crop with no expression":
    check buildCropFilter(ccFrom("", 607, 1080, 100, 50)) == "crop=w=607:h=1080:x=100:y=50"

  test "refuses (returns empty) when the filter would pass the cap":
    var text = ""
    for i in 1 .. 2000:
      text.add formatFloat(i.float * 0.017, ffDecimal, 3) & " crop x " &
               $(1000 + (i mod 2) * 300) & ", crop y 0;\n"
    let cc = ccFrom(text)
    check validateCropCommands(text, 3840, 2160, 1214, 2160) == ""
    check buildCropFilter(cc) == ""
    check buildCropFilter(ccFrom(face4kCmd), cap = 100) == ""

  test "over the cap: segments partition the clip and each stays under the cap":
    var text = ""
    for i in 1 .. 2000:
      text.add formatFloat(i.float * 0.017, ffDecimal, 3) & " crop x " &
               $(1000 + (i mod 7) * 100) & ", crop y " & $(i mod 3) & ";\n"
    let cc = ccFrom(text, 1214, 2000)
    let segs = planCropSegments(cc)
    check segs.len >= 2
    check segs[0].startUs == -1
    check segs[^1].endUs == -1
    for k in 0 ..< segs.len:
      check segs[k].filter.len <= MaxCropFilterLen
      check "sendcmd" notin segs[k].filter
      if k > 0: check segs[k].startUs == segs[k - 1].endUs
    # inside each segment the expression gives the stepped value
    let steps = parseCropSteps(text)
    var cur = (1173, 0)
    var si = 0
    for s in steps:
      let t = s.us.float / 1e6
      while segs[si].endUs != -1 and s.us >= segs[si].endUs: inc si
      check valueAt(segs[si].filter, t) == (s.x, s.y)
      cur = (s.x, s.y)
    check cur == (1000 + (2000 mod 7) * 100, 2000 mod 3)

  test "expression nests instead of one flat sum (FFmpeg 9.0 limit near 99 terms)":
    var text = ""
    for i in 1 .. 1000:
      text.add formatFloat(i.float * 0.017, ffDecimal, 3) & " crop x " &
               $(1000 + (i mod 7) * 100) & ", crop y 0;\n"
    let f = buildCropFilter(ccFrom(text))
    check f != ""
    let (longest, deepest) = chainShape(axisExpr(f, "x"))
    check longest <= 3
    check deepest <= 16
    var cur = 1173
    for s in parseCropSteps(text):
      check evalAxis(axisExpr(f, "x"), s.us.float / 1e6) == s.x
      cur = s.x
    check evalAxis(axisExpr(f, "x"), 99.0) == cur

  test "single-segment plan equals buildCropFilter":
    let segs = planCropSegments(ccFrom(face4kCmd))
    check segs.len == 1
    check segs[0].startUs == -1 and segs[0].endUs == -1
    check segs[0].filter == buildCropFilter(ccFrom(face4kCmd))
