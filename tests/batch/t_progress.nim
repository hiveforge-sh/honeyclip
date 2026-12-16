import std/[unittest, strutils, locks]
import malebolgia
import batch/progress


suite "formatters":
  test "fmtDur":
    check fmtDur(0) == "0:00"
    check fmtDur(65) == "1:05"
    check fmtDur(3725) == "1:02:05"
  test "formatBatchStatus":
    check formatBatchStatus(0, 4, 0, 3.0) == "[batch] 0/4 0% elapsed 0:03 ETA --:--"
    check formatBatchStatus(1, 4, 0, 10.0) == "[batch] 1/4 25% elapsed 0:10 ETA 0:30"
    check formatBatchStatus(4, 4, 1, 40.0) == "[batch] 4/4 100% elapsed 0:40 ETA 0:00 (1 failed)"
    check "100%" in formatBatchStatus(0, 0, 0, 0.0)
  test "formatResultLine":
    check formatResultLine("a b.mp4", true, 2.5, "") == "[batch] OK   a b.mp4 (2.5s)"
    check formatResultLine("x.mp4", false, 1.0, "Error! Invalid action: cut()") ==
      "[batch] FAIL x.mp4 (1.0s): Error! Invalid action: cut()"
    # A skipped step on a successful file is named in its result line (WR-12).
    check formatResultLine("a.mp4", true, 1.0, "", "captions skipped: no speech found") ==
      "[batch] OK   a.mp4 (1.0s) [captions skipped: no speech found]"
    # GPU notices also show on failed files (WR-04).
    check formatResultLine("x.mp4", false, 1.0, "engage: boom",
                           "face detection retried on CPU after a GPU failure") ==
      "[batch] FAIL x.mp4 (1.0s): engage: boom [face detection retried on CPU after a GPU failure]"
  test "formatFailureSummary":
    let s = formatFailureSummary(@[("in/x.mp4", "Error! boom")])
    check "1 file(s) failed" in s
    check "in/x.mp4: Error! boom" in s
    check formatFailureSummary(@[]) == ""

# Global (not threadvar) capture for the cross-thread sink test.
var gLines: seq[string]
var gLock: Lock
initLock(gLock)

proc capture(s: string) {.gcsafe, nimcall.} =
  {.gcsafe.}:
    withLock gLock:
      gLines.add s

proc worker(p: ptr BatchProgress, i: int) =
  fileDone(p, "f" & $i & ".mp4", i != 2, 0.1, if i == 2: "Error! boom" else: "")

suite "sink":
  test "no carriage returns, non-tty":
    var bp: BatchProgress
    initProgress(addr bp, 2, tty = false)
    bp.write = capture
    gLines.setLen(0)
    fileDone(addr bp, "a.mp4", true, 0.5, "")
    fileDone(addr bp, "b.mp4", false, 0.5, "Error! x")
    check gLines.len == 4
    for l in gLines: check '\r' notin l
    check bp.done == 2 and bp.failed == 1
    deinitProgress(addr bp)

  test "shared ptr across malebolgia workers (A2 probe)":
    let bp = cast[ptr BatchProgress](createShared(BatchProgress))
    initProgress(bp, 4, tty = false)
    bp.write = capture
    gLines.setLen(0)
    var m = createMaster()
    m.awaitAll:
      for i in 0 ..< 4:
        m.spawn worker(bp, i)
    check bp.done == 4
    check bp.failed == 1
    check gLines.len == 8
    for l in gLines: check '\r' notin l
    check gLines[^1].startsWith("[batch] 4/4 100%")
    deinitProgress(bp)
    freeShared(bp)

suite "progressNote":
  test "writes exactly the line once":
    var bp: BatchProgress
    initProgress(addr bp, 1, tty = false)
    bp.write = capture
    gLines.setLen(0)
    progressNote(addr bp, "[batch] x: note")
    check gLines == @["[batch] x: note"]
    deinitProgress(addr bp)
