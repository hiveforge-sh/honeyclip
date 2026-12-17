import std/[unittest, os, strutils, times]
import batch/exec, util/exe

suite "errorTail":
  test "recovers error after progress CRs":
    check errorTail("frame= 10\r" & " ".repeat(80) & "\rError! Invalid action: cut()\n") == "Error! Invalid action: cut()"
  test "last Error! wins":
    check errorTail("Error! one\nError! two\n") == "Error! two"
  test "last 5 lines":
    check errorTail("a\nb\nc\nd\ne\nf\ng\n") == "c | d | e | f | g"
  test "empty and progress ignored":
    check errorTail("") == ""
    check errorTail("frame= 1\nsize= 2\n") == ""

suite "runCaptured":
  test "ffmpeg -version":
    let ff = ffmpegBin()
    if ff.len == 0: skip()
    else:
      let (o, c) = runCaptured(ff, @["-hide_banner", "-version"])
      check c == 0
      check "ffmpeg version" in o
  test "spaces in exe and args":
    let ff = ffmpegBin()
    if ff.len == 0: skip()
    else:
      let dir = getTempDir() / "hc_t25_exec" / "bin dir"
      createDir(dir)
      let tool = dir / "ff tool.exe"
      var copied = true
      try: writeFile(tool, readFile(ff))  # readFile follows symlinks (WinGet link)
      except CatchableError: copied = false
      when not defined(windows):
        # writeFile makes a plain file; the copy must stay executable.
        if copied: setFilePermissions(tool, getFilePermissions(ff) + {fpUserExec})
      # A launcher shim (Chocolatey's ffmpeg.exe) finds its target relative to
      # itself, so a copy of it cannot run anywhere else.
      if copied and runCaptured(tool, @["-hide_banner", "-version"],
                                timeoutMs = 30_000).code != 0:
        echo "  (skipped: a copy of ", ff, " does not run on its own)"
        copied = false
      if not copied: skip()
      else:
        let (o, c) = runCaptured(tool, @["-hide_banner", "-i", getTempDir() / "in dir" / "missing file.mp4"])
        check c != 0
        check "missing file.mp4" in o
        removeDir(getTempDir() / "hc_t25_exec")
  test "missing exe does not raise":
    let (o, c) = runCaptured(getTempDir() / "no_such_exe_hc.exe", @[])
    check c != 0
    check o.len > 0

suite "failureText (WR-11)":
  test "falls back to the exit code when there is no output":
    check failureText("", 1) == "exited with exit code 1 and no output"
    check failureText("frame= 1\n", 3) == "exited with exit code 3 and no output"
    # 0xC0000005 (access violation) as Windows reports it.
    check failureText("", int(cast[int32](0xC0000005'u32))) ==
      "exited with exit code 0xC0000005 and no output"
  test "prefers the real error":
    check failureText("Error! bad\n", 1) == "Error! bad"
  test "start-up failures name the likely cause":
    let dll = failureText("", int(cast[int32](0xC0000135'u32)))
    check "0xC0000135" in dll and "DLL it needs is missing" in dll
    let so = failureText("ffmpeg-hc: error while loading shared libraries: " &
      "libcudart.so.12: cannot open shared object file", 127)
    check "libcudart.so.12" in so and "shared library it needs is missing" in so
    check startFailureHint(1, "Error! bad") == ""
    check startFailureHint(int(cast[int32](0xC0000005'u32)), "") == ""

suite "runCaptured timeout (WR-14)":
  test "a hung child is stopped and reported":
    let ff = ffmpegBin()
    if ff == "":
      skip()
    else:
      # -re reads a 30 s source in real time, printing nothing (-loglevel error).
      let t0 = epochTime()
      let (o, c) = runCaptured(ff, @["-hide_banner", "-loglevel", "error", "-nostdin",
        "-re", "-f", "lavfi", "-i", "anullsrc=d=30", "-f", "null", "-"], timeoutMs = 1500)
      check c == TimedOutCode
      check epochTime() - t0 < 10.0
      check errorTail(o) == "Error! timed out after 1s and was stopped"
  test "a child that prints a little, then hangs, is still stopped":
    # On POSIX the timeout loop once read through a buffered stream that
    # waited for a full 4 KB, so a short line followed by silence blocked it
    # past the deadline (macOS smoke run 49990315700 hung 60 min).
    let ff = ffmpegBin()
    if ff == "":
      skip()
    else:
      let t0 = epochTime()
      let (o, c) = runCaptured(ff, @["-hide_banner", "-loglevel", "info", "-nostats",
        "-nostdin", "-re", "-f", "lavfi", "-i", "anullsrc=d=30", "-f", "null", "-"],
        timeoutMs = 1500)
      check c == TimedOutCode
      check epochTime() - t0 < 10.0
      check "anullsrc" in o
  test "a child that finishes in time keeps its full output":
    let ff = ffmpegBin()
    if ff == "":
      skip()
    else:
      let (o0, c0) = runCaptured(ff, @["-hide_banner", "-version"])
      let (o, c) = runCaptured(ff, @["-hide_banner", "-version"], timeoutMs = 60_000)
      check c == 0
      check c0 == 0
      check o == o0
  test "timeoutText":
    check timeoutText(90_000) == "90s"
    check timeoutText(120_000) == "2 min"
