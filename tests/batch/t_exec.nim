import std/[unittest, os, strutils]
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
