import std/[unittest, os, strutils]
import batch/runner, batch/templates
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
    check s.completed.len == 3
    check s.isCompleted("c")

  test "markFailed dedups":
    var s = base()
    s.markFailed("c", "e2")
    check s.failed.len == 1
    check s.failed[0].error == "e2"
    s.markFailed("a", "boom")
    check not s.isCompleted("a")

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
    check s.templatePath == canonPath("fresh")
    let good = dir / "good.json"
    let src = base()
    saveCheckpoint(src, good)
    var loaded: CheckpointState
    check tryLoadCheckpoint(good, loaded)
    check loaded.completed == src.completed
    check loaded.failed.len == 1
    check loaded.totalFiles == 5

suite "checkpoint paths (WR-08)":
  let dir = getTempDir() / "hc_t_cp_paths"
  removeDir(dir)
  createDir(dir / "vids")
  writeFile(dir / "vids" / "a.mp4", "x")

  test "different spellings of one path match":
    var s = newCheckpoint("t.toml", dir / "vids", 1)
    s.markCompleted(dir / "vids" / "a.mp4")
    let spelled = dir / "vids" / "." / ".." / "vids" / "a.mp4"
    check pendingFiles(s, @[spelled]).len == 0
    check s.isCompleted(spelled)
    when defined(windows):
      check s.isCompleted((dir / "VIDS" / "A.mp4"))
    # A relative spelling from inside the folder.
    let old = getCurrentDir()
    setCurrentDir(dir)
    try:
      check s.isCompleted("vids" / "a.mp4")
      check s.isCompleted("." / "vids" / ".." / "vids" / "a.mp4")
    finally:
      setCurrentDir(old)

  test "template or input mismatch is detected":
    let s = newCheckpoint(dir / "t.toml", dir / "vids", 1)
    check checkpointMismatch(s, dir / "." / "t.toml", dir / "vids" / "") == ""
    check "template" in checkpointMismatch(s, dir / "other.toml", dir / "vids")
    check "input" in checkpointMismatch(s, dir / "t.toml", dir / "elsewhere")
    # Unknown values (older checkpoints, test configs) never count as a mismatch.
    check checkpointMismatch(newCheckpoint("", "", 0), dir / "t.toml", dir) == ""

  test "single-file runs get their own checkpoint":
    check checkpointPath(dir / "vids") == dir / "vids" / ".honeyclip-batch.json"
    check checkpointPath(dir / "vids" / "a.mp4") == dir / "vids" / ".honeyclip-batch.a.mp4.json"

  test "resume with another spelling or template":
    # Needs no honeyclip.exe: a missing exe fails every file quickly.
    let root = dir / "run"
    createDir(root)
    writeFile(root / "x.mp4", "x")
    let tm = BatchTemplate(edit: "none", outputSuffix: "_e")
    let tpl = dir / "t.toml"
    discard runBatch(BatchConfig(tmpl: tm, inputPath: root, jobs: 1,
      exePath: root / "no such.exe", templatePath: tpl))
    # Pretend x.mp4 completed under the first spelling, with its output present.
    var st = loadCheckpoint(checkpointPath(root))
    st.markCompleted(root / "x.mp4")
    saveCheckpoint(st, checkpointPath(root))
    writeFile(root / "x_e.mp4", "done")
    let other = root / ".." / "run" / ""
    let rep = runBatch(BatchConfig(tmpl: tm, inputPath: other, jobs: 1, resume: true,
      exePath: root / "no such.exe", templatePath: tpl))
    check rep.results.len == 0
    check rep.completed.len == 1
    # A different template ignores the checkpoint and redoes everything.
    let rep2 = runBatch(BatchConfig(tmpl: tm, inputPath: root, jobs: 1, resume: true,
      exePath: root / "no such.exe", templatePath: dir / "other.toml"))
    check rep2.results.len == 1
