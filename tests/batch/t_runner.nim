import std/[unittest, strutils, os, times, locks, json, algorithm]
import batch/[runner, templates, exec, checkpoint, gpugate, progress]
import util/[exe, engagepath]
import ml/backend

proc gen(args: seq[string]) =
  let (o, c) = runCaptured(ffmpegBin(), @FfmpegQuiet & args)
  doAssert c == 0, o

proc mkClip(path: string) =
  gen(@["-f", "lavfi", "-i", "testsrc=size=160x120:rate=25:duration=1",
        "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=44100:duration=1",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", path])

# Child honeyclip needs pcre64.dll from the nim toolchain on PATH.
for d in walkDirs(getHomeDir() / ".choosenim" / "toolchains" / "nim-*"):
  putEnv("PATH", d / "bin" & PathSep & getEnv("PATH"))

let hcExe = getCurrentDir() / "honeyclip.exe"
let haveExe = fileExists(hcExe) and ffmpegBin() != ""

# processOneFile runs in this test binary, not in honeyclip.exe, so its
# bundledFfmpegBin() looks beside tests/batch and finds no ffmpeg-hc (D-02).
# Point it at the ffmpeg-hc that belongs to the honeyclip under test.
if getEnv("HONEYCLIP_BRAND_FFMPEG") == "":
  for p in [getCurrentDir() / addFileExt("ffmpeg-hc", ExeExt),
            getCurrentDir() / "build" / "bin" / addFileExt("ffmpeg-hc", ExeExt)]:
    if fileExists(p):
      putEnv("HONEYCLIP_BRAND_FFMPEG", p)
      break

var gLines: seq[string]
var gLock: Lock
initLock(gLock)
proc capture(s: string) {.gcsafe, nimcall.} =
  {.cast(gcsafe).}:
    withLock gLock:
      gLines.add s

proc freshDir(name: string): string =
  result = getTempDir() / name
  removeDir(result)
  createDir(result)

suite "argv builders":
  test "engageArgs":
    check engageArgs("C:/in dir/a.mkv", BatchTemplate(engage: "50", noFaces: true,
      noTranscript: true)) == @["engage", "C:/in dir/a.mkv", "-q", "-o",
        "C:/in dir/a.mkv.engage.json", "--no-faces", "--no-transcript"]
    check engageArgs("C:/in dir/a.mkv", BatchTemplate(engage: "50")) ==
      @["engage", "C:/in dir/a.mkv", "-q", "-o", "C:/in dir/a.mkv.engage.json"]
  test "engageArgs gpu":
    let e = engageArgs("a.mkv", BatchTemplate(engage: "50"), "cuda")
    check e[^2 ..^ 1] == @["--gpu", "cuda"]
    check "--gpu" notin engageArgs("a.mkv", BatchTemplate(engage: "50", noFaces: true), "cuda")
  test "effectiveWorkers":
    check effectiveWorkers(2, 10) == 2
    check effectiveWorkers(5, 3) == 3
    check effectiveWorkers(0, 1) == 1
    check effectiveWorkers(100, 100) <= 8
  test "editorArgs":
    check editorArgs("in.mp4", "out.mp4", BatchTemplate(edit: "audio", whenSilent: "cut()")) ==
      @["--edit", "audio", "--when-silent", "cut", "-o", "out.mp4", "--no-open",
        "--progress", "none", "-q", "in.mp4"]
  test "engageFresh":
    let d = freshDir("hc t25 fresh")
    defer: removeDir(d)
    let inp = d / "a.mp4"
    writeFile(inp, "x")
    let tm = BatchTemplate(engage: "50")
    check not engageFresh(inp, tm)
    writeFile(d / "a.mp4.engage.json",
      """{"segments": [], "analysis": {"no_faces": false, "no_transcript": false}}""")
    setLastModificationTime(inp, getTime() - initDuration(minutes = 5))
    check engageFresh(inp, tm)
    setLastModificationTime(d / "a.mp4.engage.json", getTime() - initDuration(minutes = 10))
    check not engageFresh(inp, tm)
  test "engage cache must match noFaces / noTranscript (WR-05)":
    let d = freshDir("hc t25 engopts")
    defer: removeDir(d)
    let inp = d / "a.mp4"
    writeFile(inp, "x")
    setLastModificationTime(inp, getTime() - initDuration(minutes = 5))
    let j = d / "a.mp4.engage.json"
    writeFile(j, """{"segments": [], "analysis": {"no_faces": true, "no_transcript": false}}""")
    check engageFresh(inp, BatchTemplate(engage: "50", noFaces: true))
    check not engageFresh(inp, BatchTemplate(engage: "50"))
    check not engageFresh(inp, BatchTemplate(engage: "50", noFaces: true, noTranscript: true))
    # No analysis record (older version or hand-made): never trusted.
    writeFile(j, """{"segments": []}""")
    check not engageFresh(inp, BatchTemplate(engage: "50"))
    writeFile(j, "not json")
    check not engageFresh(inp, BatchTemplate(engage: "50"))
  test "engage JSON is per file, not per stem (CR-02)":
    let d = freshDir("hc t25 engpath")
    defer: removeDir(d)
    let mp4 = d / "talk.mp4"
    let mov = d / "talk.mov"
    writeFile(mp4, "x")
    check engageJsonPath(mp4) != engageJsonPath(mov)
    check engageJsonPath(mp4) == d / "talk.mp4.engage.json"
    # A sibling's fresh JSON never makes this input look fresh.
    writeFile(mov, "x")
    setLastModificationTime(mov, getTime() - initDuration(minutes = 5))
    writeFile(engageJsonPath(mp4), "{}")
    check not engageFresh(mov, BatchTemplate(engage: "50"))
    # Legacy <stem>.engage.json is read only when no same-stem sibling exists.
    removeFile(engageJsonPath(mp4))
    writeFile(d / "talk.engage.json", "{}")
    check resolveEngageJson(mp4) == engageJsonPath(mp4)   # talk.mov exists
    removeFile(mov)
    check resolveEngageJson(mp4) == d / "talk.engage.json"
    writeFile(engageJsonPath(mp4), "{}")
    check resolveEngageJson(mp4) == engageJsonPath(mp4)   # new name wins

suite "step timeout (WR-14)":
  test "opt-in from HONEYCLIP_BATCH_STEP_TIMEOUT minutes":
    check stepTimeoutFromEnv("") == (0, "")
    check stepTimeoutFromEnv(" 90 ").ms == 90 * 60_000
    check stepTimeoutFromEnv("0.5").ms == 30_000
    check stepTimeoutFromEnv("0").ms == 0
    check "not a positive number" in stepTimeoutFromEnv("abc").warning
    check stepTimeoutFromEnv("-3").ms == 0
  test "runBatch announces a configured timeout":
    let root = freshDir("hc t25 timeout")
    defer: removeDir(root)
    writeFile(root / "a.mp4", "x")
    gLines = @[]
    discard runBatch(BatchConfig(tmpl: BatchTemplate(edit: "none", outputSuffix: "_e"),
      inputPath: root, jobs: 1, exePath: root / "no such.exe", progressWrite: capture,
      stepTimeoutMs: 120_000))
    check "[batch] Notice: each step is stopped after 2 min (HONEYCLIP_BATCH_STEP_TIMEOUT)" in gLines
    gLines = @[]
    discard runBatch(BatchConfig(tmpl: BatchTemplate(edit: "none", outputSuffix: "_e"),
      inputPath: root, jobs: 1, exePath: root / "no such.exe", progressWrite: capture,
      stepTimeoutMs: -1))
    for l in gLines: check "stopped after" notin l

suite "processOneFile":
  test "pipeline against built honeyclip.exe":
    if not haveExe:
      echo "SKIPPED: no honeyclip.exe/ffmpeg"
      skip()
    else:
      echo "integration RUNNING with ", hcExe
      let root = freshDir("hc t25 one")
      defer: removeDir(root)
      let inD = root / "in dir"
      let outD = root / "out dir"
      createDir(inD)
      let inp = inD / "a.mp4"
      mkClip(inp)
      let tm = BatchTemplate(edit: "none", outputSuffix: "_e")
      let r = processOneFile(inp, tm, inD, outD, hcExe, "")
      check r.success
      if not r.success: echo r.error
      check fileExists(r.outputPath)
      check r.outputPath.startsWith(outD)
      check r.durationMs > 0

      let bad = BatchTemplate(edit: "none", whenSilent: "explode", outputSuffix: "_x")
      let rb = processOneFile(inp, bad, inD, outD, hcExe, "")
      check not rb.success
      check rb.error.startsWith("edit: ")
      check "Error!" in rb.error

      let logo = root / "logo.png"
      gen(@["-f", "lavfi", "-i", "color=c=red:s=32x32", "-frames:v", "1", logo])
      var wm = BatchTemplate(edit: "none", outputSuffix: "_w")
      wm.brand.watermark = WatermarkConfig(enabled: true, imagePath: logo,
        position: "bottom-right", offsetX: 10, offsetY: 10, scale: 0.2, opacity: 1.0)
      let rw = processOneFile(inp, wm, inD, outD, hcExe, "")
      check rw.success
      if not rw.success: echo rw.error
      check fileExists(outD / "a_w.mp4")
      check not fileExists(outD / "a_w.brand0.mp4")

      let intro = root / "intro.mp4"
      writeFile(intro, "not a video")
      var io = BatchTemplate(edit: "none", outputSuffix: "_i")
      io.brand.introOutro.introPath = intro
      let ri = processOneFile(inp, io, inD, outD, hcExe, "")
      check not ri.success
      check ri.error.startsWith("intro/outro: ")
      # WR-04: a failed brand step leaves nothing at the output name, and no temp.
      check not fileExists(ri.outputPath)
      for k, f in walkDir(outD):
        check ".brand" notin extractFilename(f)

      # A watermark that fails after captions/edit also leaves nothing behind.
      let badLogo = root / "bad logo.png"
      writeFile(badLogo, "not an image")
      var wb = wm
      wb.outputSuffix = "_wb"
      wb.brand.watermark.imagePath = badLogo
      let rwb = processOneFile(inp, wb, inD, outD, hcExe, "")
      check not rwb.success
      check rwb.error.startsWith("watermark: ")
      check not fileExists(outD / "a_wb.mp4")
      for k, f in walkDir(outD):
        check ".brand" notin extractFilename(f)

suite "runBatch":
  test "checkpoint write failure warns once (WR-07)":
    # Needs no honeyclip.exe: a missing exe fails every file quickly, and the
    # checkpoint is still written after each one.
    let root = freshDir("hc t25 cpwarn")
    defer: removeDir(root)
    for n in ["a", "b", "c"]: writeFile(root / (n & ".mp4"), "x")
    # A directory where the checkpoint's temp file goes makes every save fail.
    createDir(checkpointPath(root) & ".tmp")
    gLines = @[]
    let rep = runBatch(BatchConfig(tmpl: BatchTemplate(edit: "none", outputSuffix: "_e"),
      inputPath: root, jobs: 2, exePath: root / "no such honeyclip.exe",
      progressWrite: capture))
    check rep.failedCount == 3
    var warns = 0
    for l in gLines:
      if "could not write checkpoint" in l:
        inc warns
        check "--resume will not work" in l
        check checkpointPath(root) in l
    check warns == 1

  test "workers, progress, checkpoint, resume":
    if not haveExe:
      echo "SKIPPED: no honeyclip.exe/ffmpeg"
      skip()
    else:
      let root = freshDir("hc t25 batch")
      defer: removeDir(root)
      let inD = root / "in dir"
      let outD = root / "out dir"
      createDir(inD)
      mkClip(inD / "good1.mp4")
      mkClip(inD / "good2.mp4")
      writeFile(inD / "bad.mp4", "this is not a video")
      let tm = BatchTemplate(edit: "none", outputSuffix: "_e")
      gLines = @[]
      let cfg = BatchConfig(tmpl: tm, inputPath: inD, outputDir: outD, jobs: 2,
                            exePath: hcExe, progressWrite: capture)
      let rep = runBatch(cfg)
      check rep.results.len == 3
      check rep.failedCount == 1
      check rep.total == 3
      check rep.failed[0].error.contains("Error!")
      check rep.completed.len == 2
      let st = loadCheckpoint(checkpointPath(inD))
      check st.completed.len == 2
      check st.failed.len == 1
      let all = gLines.join("\n")
      check "3/3" in all
      check "100%" in all
      check "ETA" in all
      check '\r' notin all

      # resume: replace the bad clip
      let g1 = outD / "good1_e.mp4"
      let m1 = getLastModificationTime(g1)
      sleep(1100)
      removeFile(inD / "bad.mp4")
      mkClip(inD / "bad.mp4")
      let rep2 = runBatch(BatchConfig(tmpl: tm, inputPath: inD, outputDir: outD,
        jobs: 2, resume: true, exePath: hcExe, progressWrite: capture))
      check rep2.results.len == 1
      check rep2.failedCount == 0
      check rep2.completed.len == 3
      check getLastModificationTime(g1) == m1
      check loadCheckpoint(checkpointPath(inD)).failed.len == 0

      # nothing pending
      let rep3 = runBatch(BatchConfig(tmpl: tm, inputPath: inD, outputDir: outD,
        jobs: 2, resume: true, exePath: hcExe, progressWrite: capture))
      check rep3.results.len == 0
      check rep3.completed.len == 3

      # deleted output is reprocessed
      removeFile(g1)
      let rep4 = runBatch(BatchConfig(tmpl: tm, inputPath: inD, outputDir: outD,
        jobs: 2, resume: true, exePath: hcExe, progressWrite: capture))
      check rep4.results.len == 1
      check fileExists(g1)

      # corrupt checkpoint starts fresh
      writeFile(checkpointPath(inD), "{ not json")
      let rep5 = runBatch(BatchConfig(tmpl: tm, inputPath: inD, outputDir: outD,
        jobs: 2, resume: true, exePath: hcExe, progressWrite: capture))
      check rep5.results.len == 3
      check rep5.completed.len == 3

  test "-j 1 never overlaps":
    if not haveExe:
      skip()
    else:
      let root = freshDir("hc t25 j1")
      defer: removeDir(root)
      let inD = root / "in"
      createDir(inD)
      for n in ["a", "b", "c"]: mkClip(inD / (n & ".mp4"))
      let tm = BatchTemplate(edit: "none", outputSuffix: "_e")
      let rep = runBatch(BatchConfig(tmpl: tm, inputPath: inD, outputDir: root / "out",
        jobs: 1, exePath: hcExe, progressWrite: capture))
      check rep.results.len == 3
      var rs = rep.results
      rs.sort(proc (x, y: BatchResult): int = cmp(x.startedAt, y.startedAt))
      for i in 1 ..< rs.len:
        check rs[i].startedAt >= rs[i - 1].endedAt

  test "in-place runs never reprocess their own outputs":
    if not haveExe:
      skip()
    else:
      let root = freshDir("hc t25 inplace")
      defer: removeDir(root)
      mkClip(root / "x.mp4")
      mkClip(root / "y.mp4")
      let tm = BatchTemplate(edit: "none", outputSuffix: "_e")
      let rep = runBatch(BatchConfig(tmpl: tm, inputPath: root, jobs: 2,
        exePath: hcExe, progressWrite: capture))
      check rep.total == 2
      check rep.results.len == 2
      writeFile(root / "x.brand2.mp4", "junk")
      let rep2 = runBatch(BatchConfig(tmpl: tm, inputPath: root, jobs: 2,
        exePath: hcExe, progressWrite: capture))
      check rep2.total == 2
      let rep3 = runBatch(BatchConfig(tmpl: tm, inputPath: root, jobs: 2, resume: true,
        exePath: hcExe, progressWrite: capture))
      check rep3.total == 2
      check rep3.results.len == 0
      check not fileExists(root / "x_e_e.mp4")

suite "--check worker sizing (IN-02)":
  test "plannedPendingCount follows the checkpoint like runBatch":
    let root = freshDir("hc pending count")
    defer: removeDir(root)
    let inD = root / "in"
    createDir(inD)
    let files = @[inD / "a.mp4", inD / "b.mp4", inD / "c.mp4"]
    for f in files: writeFile(f, "x")
    let tp = root / "t.toml"
    let always = proc (p: string): bool = true
    check plannedPendingCount(files, inD, tp, false, always) == 3
    check plannedPendingCount(files, inD, tp, true, always) == 3  # no checkpoint
    var st = newCheckpoint(tp, inD, files.len)
    st.markCompleted(files[0])
    st.markCompleted(files[1])
    st.saveCheckpoint(checkpointPath(inD))
    defer: removeFile(checkpointPath(inD))
    check plannedPendingCount(files, inD, tp, true, always) == 1
    check plannedPendingCount(files, inD, tp, false, always) == 3
    # a completed file whose output is gone is processed again
    let never = proc (p: string): bool = false
    check plannedPendingCount(files, inD, tp, true, never) == 3
    # a checkpoint for another template is ignored, as in runBatch
    check plannedPendingCount(files, inD, root / "other.toml", true, always) == 3

suite "gpu counters (WR-04)":
  test "tallyGpu keeps closed, overflow and failed retries apart":
    var rep = BatchReport(results: @[
      BatchResult(path: "ok-retry", success: true, gpuRetried: true),
      BatchResult(path: "bad-retry", success: false, gpuRetryFailed: true),
      BatchResult(path: "recovered", success: true, gpuRecovered: true),
      BatchResult(path: "overflow", success: true, gpuOverflow: true),
      BatchResult(path: "closed1", success: true, gpuClosed: true),
      BatchResult(path: "closed2", success: false, gpuClosed: true),
      BatchResult(path: "plain", success: true),
      # retry worked, edit failed later: still a successful CPU fallback
      BatchResult(path: "edit-failed", success: false, gpuRetried: true)])
    tallyGpu(rep)
    check rep.gpuRetried == 2
    check rep.gpuRetryFailed == 1
    check rep.gpuRecovered == 1
    check rep.gpuOverflow == 1
    check rep.gpuClosed == 2
    check formatGpuSummary(rep.gpuRetried, rep.gpuRecovered, rep.gpuOverflow,
                           rep.gpuClosed, rep.gpuRetryFailed) ==
      "[batch] GPU: 3 file(s) fell back to CPU (2 retried on CPU after a GPU failure, 1 recovered in-process); 1 failed on GPU and again on CPU; 1 ran on CPU (no free CUDA slot); 2 ran on CPU (CUDA unavailable earlier in this run)"

  test "closed gate: file runs on CPU, counted as closed, not overflow":
    if not haveExe:
      echo "SKIPPED: no honeyclip.exe/ffmpeg"
      skip()
    elif not gpuIsGated(gcAuto):
      skip()
    else:
      let root = freshDir("hc gpu closed")
      defer: removeDir(root)
      let inD = root / "in"
      createDir(inD)
      mkClip(inD / "a.mp4")
      var g: GpuGate
      initGpuGate(g, 4)
      check g.close()
      gLines = @[]
      let tm = BatchTemplate(edit: "none", engage: "40", noTranscript: true,
                             outputSuffix: "_e")
      let r = processOneFile(inD / "a.mp4", tm, inD, root / "out", hcExe, "", 0,
                             gcCuda, addr g, nil)
      check r.success
      check r.gpuClosed
      check not r.gpuOverflow
      check NoticeClosed in r.notice
      check NoticeOverflow notin r.notice

suite "gpu gate (GPU-05)":
  test "no engage: no GPU line, flags false":
    var g: GpuGate
    initGpuGate(g, 0)
    let root = freshDir("hc gpu noengage")
    defer: removeDir(root)
    let r = processOneFile(root / "missing.mp4", BatchTemplate(edit: "none"),
                           root, root / "out", hcExe, "", 0, gcAuto, addr g, nil)
    check not r.gpuRetried and not r.gpuRecovered and not r.gpuOverflow
    check "CUDA" notin r.notice

  test "cap 0: both files overflow to CPU with log lines":
    if not haveExe:
      echo "SKIPPED: no honeyclip.exe/ffmpeg"
      skip()
    else:
      let root = freshDir("hc gpu overflow")
      defer: removeDir(root)
      let inD = root / "in"
      createDir(inD)
      mkClip(inD / "a.mp4")
      mkClip(inD / "b.mp4")
      let tm = BatchTemplate(edit: "none", engage: "40", noTranscript: true,
                             outputSuffix: "_e")
      var gs = defaultGpuSettings()
      gs.workersOverride = 0
      gs.overrideSource = "--gpu-workers"
      gLines = @[]
      let rep = runBatch(BatchConfig(tmpl: tm, inputPath: inD, outputDir: root / "out",
        jobs: 2, exePath: hcExe, progressWrite: capture, gpu: gs, gpuSet: true))
      check rep.failedCount == 0
      check rep.results.len == 2
      if gpuIsGated(gcAuto):
        check rep.gpuOverflow == 2
        check rep.cudaSlots == 0
        for r in rep.results:
          check r.gpuOverflow
          check NoticeOverflow in r.notice
        let all = gLines.join("\n")
        check "CUDA slots 0 of 2 worker(s)" in all
        var n = 0
        for l in gLines:
          if "no free CUDA slot (cap 0)" in l: inc n
        check n == 2
