import std/[unittest, os]
import batch/checkpoint

suite "checkpoint resume":
  let all = @["a", "b", "c", "d", "e"]

  proc base(): CheckpointState =
    result = newCheckpoint("t", "in", 5)
    result.completed = @["a", "b"]
    result.failed = @[FileResult(path: "c", error: "x")]

  test "failed files are pending":
    check pendingFiles(base(), all) == @["c", "d", "e"]

  test "completed with missing output is retried":
    let isDone = proc (p: string): bool = p != "b"
    check pendingFiles(base(), all, isDone) == @["b", "c", "d", "e"]

  test "markCompleted after failure clears it, no duplicates":
    var s = base()
    s.markCompleted("c")
    s.markCompleted("c")
    check s.failed.len == 0
    check s.completed == @["a", "b", "c"]

  test "markFailed dedups":
    var s = base()
    s.markFailed("c", "e2")
    check s.failed.len == 1
    check s.failed[0].error == "e2"
    s.markFailed("a", "boom")
    check "a" notin s.completed

  test "clearFailure":
    var s = base()
    s.clearFailure("c")
    check s.failed.len == 0

  test "tryLoadCheckpoint":
    let dir = getTempDir() / "hc_t_checkpoint"
    createDir(dir)
    defer: removeDir(dir)
    var s = newCheckpoint("fresh", "in", 1)
    check not tryLoadCheckpoint(dir / "missing.json", s)
    let bad = dir / "bad.json"
    writeFile(bad, "{not json")
    check not tryLoadCheckpoint(bad, s)
    check s.templatePath == "fresh"
    let good = dir / "good.json"
    let src = base()
    saveCheckpoint(src, good)
    var loaded: CheckpointState
    check tryLoadCheckpoint(good, loaded)
    check loaded.completed == src.completed
    check loaded.failed.len == 1
    check loaded.totalFiles == 5
