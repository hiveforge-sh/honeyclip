## ID-switch scorer for the Phase 29 two-speaker fixture; pure, no media.
import std/[json, tables, algorithm]

type
  GtRect* = object
    id*: string
    x*, y*, w*, h*: int
  GtSegment* = object
    t0*, t1*: float
    rects*: seq[GtRect]
  GroundTruth* = object
    width*, height*, detectHeight*: int
    guard*: float
    cuts*: seq[float]
    segments*: seq[GtSegment]
  Obs* = tuple[t: float, gt: string, track: int]
  ReidScore* = object
    switches*: int
    perIdentity*: Table[string, int]
    fragments*: Table[string, int]
    observations*: int
    unassigned*: int

proc loadGroundTruth*(path: string): GroundTruth =
  let j = parseFile(path)
  result.width = j["width"].getInt
  result.height = j["height"].getInt
  result.detectHeight = j["detectHeight"].getInt
  result.guard = j["guard"].getFloat
  for c in j["cuts"]: result.cuts.add c.getFloat
  for s in j["segments"]:
    var seg = GtSegment(t0: s["t0"].getFloat, t1: s["t1"].getFloat)
    for r in s["rects"]:
      seg.rects.add GtRect(id: r["id"].getStr, x: r["x"].getInt,
                           y: r["y"].getInt, w: r["w"].getInt, h: r["h"].getInt)
    result.segments.add seg

proc identityAt*(gt: GroundTruth, t: float, cx, cy: float): string =
  for s in gt.segments:
    if t >= s.t0 and t < s.t1:
      if t < s.t0 + gt.guard: return ""
      for r in s.rects:
        if cx >= float(r.x) and cx < float(r.x + r.w) and
           cy >= float(r.y) and cy < float(r.y + r.h):
          return r.id
      return ""
  ""

proc scoreObservations*(obs: seq[Obs]): ReidScore =
  result.perIdentity = initTable[string, int]()
  result.fragments = initTable[string, int]()
  var byId = initTable[string, seq[Obs]]()
  for o in obs:
    if o.gt.len == 0: continue
    byId.mgetOrPut(o.gt, @[]).add o
  for id, list in byId.mpairs:
    list.sort(proc(a, b: Obs): int = cmp(a.t, b.t))
    var prev = -1
    var seen: seq[int]
    var sw = 0
    for o in list:
      if o.track < 0: continue
      inc result.observations
      if o.track notin seen: seen.add o.track
      if prev >= 0 and o.track != prev: inc sw
      prev = o.track
    result.perIdentity[id] = sw
    result.fragments[id] = seen.len
    result.switches += sw

proc toSourceCentre*(gt: GroundTruth, x, y, w, h: int): tuple[cx, cy: float] =
  let f = gt.height / gt.detectHeight
  (cx: (float(x) + float(w) / 2.0) * f, cy: (float(y) + float(h) / 2.0) * f)

proc scoreHarnessJson*(gt: GroundTruth, harness: JsonNode): ReidScore =
  let frames =
    if harness.kind == JObject: harness["frames"] else: harness
  var obs: seq[Obs]
  var unassigned = 0
  for fr in frames:
    let t = fr["timestamp"].getFloat
    for f in fr["faces"]:
      let c = toSourceCentre(gt, f["x"].getInt, f["y"].getInt,
                             f["width"].getInt, f["height"].getInt)
      let id = identityAt(gt, t, c.cx, c.cy)
      let tr = if f.hasKey("trackId"): f["trackId"].getInt else: -1
      if id.len == 0: inc unassigned
      obs.add (t: t, gt: id, track: tr)
  result = scoreObservations(obs)
  result.unassigned = unassigned
