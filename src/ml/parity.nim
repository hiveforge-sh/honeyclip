## Backend parity tolerance (D-15): decides whether two backend runs (CUDA vs
## CPU) produced the same faces. Pure code; imports only the FaceRect type.


import ./facedetect

type
  ParityTolerance* = object
    maxEdgePx*: int        ## max absolute difference of any box edge (480p scale)
    maxScoreDiff*: float   ## max confidence difference
    minIou*: float         ## min IoU between paired boxes

const
  # Numbers from RESEARCH A7. Tunable after the first CUDA run (plan 26-16).
  DefaultParity* = ParityTolerance(maxEdgePx: 2, maxScoreDiff: 0.02, minIou: 0.80)
  # minIou is a backstop: the 2 px edge limit is the real bound. 0.80 lets a
  # ~50 px face at 480p with 2 px drift on every edge (IoU ~0.85) pass.

proc iouRect*(a, b: FaceRect): float =
  let iw = min(a.x + a.width, b.x + b.width) - max(a.x, b.x)
  let ih = min(a.y + a.height, b.y + b.height) - max(a.y, b.y)
  if iw <= 0 or ih <= 0: return 0.0
  let inter = float(iw) * float(ih)
  let uni = float(a.width) * float(a.height) + float(b.width) * float(b.height) - inter
  if uni <= 0: 0.0 else: inter / uni

proc facesMatch*(a, b: seq[FaceRect],
                 tol = DefaultParity): tuple[ok: bool, why: string] =
  ## Same count; greedy pairing by best IoU; each pair within tolerance.
  ## `why` names the first violation.
  if a.len != b.len:
    return (false, "count differs: " & $a.len & " vs " & $b.len)
  var used = newSeq[bool](b.len)
  for i, fa in a:
    var best = -1
    var bestIou = -1.0
    for j, fb in b:
      if used[j]: continue
      let v = iouRect(fa, fb)
      if v > bestIou:
        bestIou = v
        best = j
    used[best] = true
    let fb = b[best]
    let edges = [abs(fa.x - fb.x), abs(fa.y - fb.y),
                 abs(fa.x + fa.width - fb.x - fb.width),
                 abs(fa.y + fa.height - fb.y - fb.height)]
    for e in edges:
      if e > tol.maxEdgePx:
        return (false, "face " & $i & ": edge differs by " & $e & " px (max " &
                $tol.maxEdgePx & ")")
    if abs(fa.confidence - fb.confidence) > tol.maxScoreDiff:
      return (false, "face " & $i & ": score differs by " &
              $abs(fa.confidence - fb.confidence) & " (max " & $tol.maxScoreDiff & ")")
    if bestIou < tol.minIou:
      return (false, "face " & $i & ": iou " & $bestIou & " below " & $tol.minIou)
  (true, "")
