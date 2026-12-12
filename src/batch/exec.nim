## Argv-list subprocess runner with real-error extraction (D-15, D-16).
## Never goes through a shell, so paths with spaces and metacharacters are safe.

import std/[osproc, streams, strutils]

const FfmpegQuiet* = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y"]

proc runCaptured*(exe: string, args: seq[string], workDir = ""): tuple[output: string, code: int] =
  ## Runs `exe` (absolute path) with `args` as an argv list; stderr is merged
  ## into stdout. stdin is closed at once so the child can never block on it.
  var p: Process
  try:
    p = startProcess(exe, workingDir = workDir, args = args, options = {poStdErrToStdOut})
  except OSError as e:
    return (e.msg, 127)
  except IOError as e:
    return (e.msg, 127)
  try:
    p.inputStream.close()
    # Stream.readAll stops at the first short read, which truncates a child
    # that writes in several small pieces; read until a zero-byte read (EOF).
    var output = ""
    var buf = newString(4096)
    let outp = p.outputStream
    while true:
      let n = outp.readData(addr buf[0], buf.len)
      if n <= 0: break
      output.add buf[0 ..< n]
    let code = p.waitForExit()
    result = (output, code)
  except IOError, OSError:
    result = (getCurrentExceptionMsg(), 127)
  p.close()

proc errorTail*(output: string): string =
  ## The real error line: the last "Error!" line, else the last <=5 non-progress lines.
  var lines: seq[string]
  for raw in output.replace('\r', '\n').split('\n'):
    let l = raw.strip
    if l.len == 0 or l.startsWith("frame=") or l.startsWith("size="): continue
    lines.add l
  for i in countdown(lines.high, 0):
    if lines[i].startsWith("Error!"): return lines[i]
  let start = max(0, lines.len - 5)
  result = lines[start .. ^1].join(" | ")

proc exitCodeText*(code: int): string =
  ## "exit code 1"; Windows NTSTATUS crashes (0xC0000005 etc.) shown in hex.
  if code < 0 or code > 255:
    "exit code 0x" & toHex(uint32(cast[uint](code) and 0xFFFF_FFFF'u))
  else:
    "exit code " & $code

proc failureText*(output: string, code: int): string =
  ## errorTail(output), or "exited with <exit code>" when the child printed
  ## nothing useful (a crash or a missing DLL), so a failure is never blank (WR-11).
  result = errorTail(output)
  if result.len == 0:
    result = "exited with " & exitCodeText(code) & " and no output"
