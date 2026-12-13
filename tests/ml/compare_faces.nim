## compare_faces: compare two faces_harness JSON files frame by frame with
## DefaultParity (D-15) and print a mismatch summary and the timing ratio.
## Developer tool (no t_ prefix, so `nimble test` does not run it).
##
##   compare_faces <a.json> <b.json>
##
## Exit 0 when mismatched == 0, 1 on mismatches, 2 on unreadable/malformed input.
## A mismatching frame is "tolerated" when every face that has no in-tolerance
## partner scores below YuNetScoreThreshold + 0.05 and tolerated frames are at
## most 1% of all frames (RESEARCH A7).

import std/[json, tables, strutils, strformat, os, algorithm]
import ml/facedetect
import ml/parity
import ml/yunet_decode

type Loaded = object
  backend: string
  elapsedMs: float
  frames: Table[int, seq[FaceRect]]

proc die(msg: string) =
  stderr.writeLine "compare_faces: " & msg
  quit 2

proc load(path: string): Loaded =
  var root: JsonNode
  try: root = parseFile(path)
  except CatchableError as e: die("cannot read " & path & ": " & e.msg)
  if root.kind != JObject or not root.hasKey("frames") or root["frames"].kind != JArray:
    die(path & ": missing 'frames' array")
  result.backend = root{"backend"}.getStr("?")
  result.elapsedMs = root{"elapsed_ms"}.getFloat(0.0)
  for f in root["frames"]:
    if f.kind != JObject or not f.hasKey("frameIndex") or not f.hasKey("faces") or
       f["faces"].kind != JArray:
      die(path & ": malformed frame entry")
    var rects: seq[FaceRect]
    for d in f["faces"]:
      for k in ["x", "y", "width", "height", "confidence"]:
        if not d.hasKey(k): die(path & ": face missing '" & k & "'")
      rects.add FaceRect(x: d["x"].getInt, y: d["y"].getInt,
                         width: d["width"].getInt, height: d["height"].getInt,
                         confidence: d["confidence"].getFloat)
    result.frames[f["frameIndex"].getInt] = rects

proc lowScoreOffenders(a, b: seq[FaceRect]): bool =
  ## true when every face without an in-tolerance partner is near the threshold.
  let lim = YuNetScoreThreshold.float + 0.05
  var used = newSeq[bool](b.len)
  for fa in a:
    var paired = false
    for j, fb in b:
      if not used[j] and facesMatch(@[fa], @[fb], DefaultParity).ok:
        used[j] = true
        paired = true
        break
    if not paired and fa.confidence >= lim: return false
  for j, fb in b:
    if not used[j]:
      # an unpaired b face was either matched above or is an offender
      var hasPartner = false
      for fa in a:
        if facesMatch(@[fa], @[fb], DefaultParity).ok:
          hasPartner = true
          break
      if not hasPartner and fb.confidence >= lim: return false
  true

proc main(): int =
  if paramCount() != 2:
    stderr.writeLine "usage: compare_faces <a.json> <b.json>"
    return 2
  let a = load(paramStr(1))
  let b = load(paramStr(2))
  var idx: seq[int]
  for k in a.frames.keys: idx.add k
  for k in b.frames.keys:
    if k notin a.frames: idx.add k
  idx.sort()
  var exact, within, tolerated, mismatched = 0
  var whys: seq[string]
  for i in idx:
    if i notin a.frames or i notin b.frames:
      inc mismatched
      whys.add &"frame {i}: present in only one file"
      continue
    let fa = a.frames[i]
    let fb = b.frames[i]
    let r = facesMatch(fa, fb, DefaultParity)
    if r.ok:
      if fa == fb: inc exact else: inc within
    elif lowScoreOffenders(fa, fb):
      inc tolerated
      whys.add &"frame {i}: tolerated (near-threshold): {r.why}"
    else:
      inc mismatched
      whys.add &"frame {i}: {r.why}"
  # tolerated frames are only acceptable up to 1% of all frames
  if tolerated * 100 > idx.len:
    mismatched += tolerated
    whys.add &"tolerated frames {tolerated} exceed 1% of {idx.len}"
    tolerated = 0
  echo &"compare: frames={idx.len} exact={exact} within_tolerance={within} " &
       &"tolerated={tolerated} mismatched={mismatched}"
  for w in whys[0 ..< min(5, whys.len)]: echo "  " & w
  let speed = if b.elapsedMs > 0: a.elapsedMs / b.elapsedMs else: 0.0
  echo &"timing: {a.backend} {a.elapsedMs:.1f} ms vs {b.backend} {b.elapsedMs:.1f} ms (speedup {speed:.2f}x)"
  if mismatched == 0: 0 else: 1

quit main()
