## Phase 30 D-03: the face-analysis filter chain must not change when the
## rebuilt FFmpeg gains the `fps` filter (added for the brand join). The fps
## prefilter is gated by a compile-time constant, never by whether the filter
## exists, so Phase 28/29 sampling and metrics stay valid.
import std/[unittest, strutils]
import ../../src/ffmpeg
import ../../src/analyze/faces

suite "face fps gate (D-03)":
  test "the gate is off":
    check FaceFpsPrefilter == false

  test "default chain has no fps step":
    check faceFilterChain(2.0, 480, false, 10.0) == "scale=-1:480,format=bgr24"
    check "fps=" notin faceFilterChain(2.5, 720, true, 10.0)

  test "scdet is appended when available":
    let c = faceFilterChain(2.0, 480, true, 10.0)
    check c == "scale=-1:480,format=bgr24,scdet=t=10.0"
    check c.endsWith(",scdet=t=10.0")

  test "explicit useFps keeps the old formatting":
    check faceFilterChain(2.5, 480, false, 10.0, useFps = true).startsWith("fps=2500/1000,")
    check faceFilterChain(2.0, 480, false, 10.0, useFps = true).startsWith("fps=2,")
    check faceFilterChain(2.0, 480, true, 10.0, useFps = true) ==
      "fps=2,scale=-1:480,format=bgr24,scdet=t=10.0"

  test "fps filter linked (informational)":
    # Shows whether the rebuilt libraries are linked. Not a pass condition:
    # the chain above must be the same either way.
    echo "INFO fps filter present: ", avfilter_get_by_name("fps") != nil
