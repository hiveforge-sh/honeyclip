## Follow-the-track face selection for reframe --arcface (D-02).
##
## Pure and decoupled from I/O: the caller feeds one sample's faces and gets
## the index of the face to centre on. The speaker is followed by track id, so
## the crop stays on the same person when a cut moves them across the frame.

import ../analyze/faces

type
  FollowState* = object
    target*: int          ## followed trackId, -1 none
    missingSince*: float  ## media time the target went missing, -1 when present

proc initFollowState*(): FollowState =
  FollowState(target: -1, missingSince: -1.0)

proc largestIndex(faces: seq[FaceDetection]): int =
  var maxArea = -1
  for i, f in faces:
    let area = f.width * f.height
    if area > maxArea:
      maxArea = area
      result = i

proc chooseFace*(st: var FollowState, faces: seq[FaceDetection], ts: float,
                 hold = 0.5): int =
  ## Index into faces, or -1 = keep the previous crop.
  if faces.len == 0:
    return -1
  if st.target >= 0:
    for i, f in faces:
      if f.trackId == st.target:
        st.missingSince = -1.0
        return i
    # Target missing: hold the previous crop, then switch to the largest face.
    if st.missingSince < 0.0:
      st.missingSince = ts
      return -1
    if ts - st.missingSince < hold:
      return -1
  let i = largestIndex(faces)
  st.target = faces[i].trackId   # -1 for untracked faces: plain behaviour
  st.missingSince = -1.0
  i

proc applyTracking*(p: var FaceAnalysisParams, mode: TrackMode,
                    arcfacePath, arcfaceId: string) =
  ## Turn tracking on for a faces() call. The native cut score threshold must
  ## be set whenever tracking is on: faces() builds no cut flags with 0.0, so
  ## ArcFace would never re-identify across scene cuts.
  p.track = mode
  p.arcfacePath = arcfacePath
  p.arcfaceId = arcfaceId
  p.cutScoreThreshold = if mode == tmOff: 0.0 else: DefaultCutScore
