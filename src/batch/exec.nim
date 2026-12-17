## Argv-list subprocess runner with real-error extraction (D-15, D-16).
## Never goes through a shell, so paths with spaces and metacharacters are safe.

import std/[osproc, streams, strutils, times, os]
when not defined(windows):
  import std/posix

const FfmpegQuiet* = ["-hide_banner", "-loglevel", "error", "-nostdin", "-y"]

const TimedOutCode* = 124

proc timeoutText*(ms: int): string =
  let s = ms div 1000
  if s >= 60 and s mod 60 == 0: $(s div 60) & " min" else: $s & "s"

proc readAvailable(p: Process, buf: var string): int =
  ## One read of whatever the child has written, never waiting for more.
  ## Stream.readData on POSIX is fread, which blocks until the whole buffer
  ## is filled or EOF, so a child that prints a short line and then stalls
  ## would hold the timeout loop past its deadline. read(2) returns what is
  ## there. 0 at EOF or on error.
  when defined(windows):
    result = p.outputStream.readData(addr buf[0], buf.len)
  else:
    let n = posix.read(p.outputHandle.cint, addr buf[0], buf.len)
    result = if n < 0: 0 else: int(n)

proc readable(p: Process): bool =
  ## True when a read would not block: data is waiting, or the pipe is at EOF.
  ## osproc.hasData on POSIX calls select() with no timeout, so it blocks
  ## until the child writes; a silent, hung child held the loop until it
  ## exited and the deadline never fired (Linux smoke run 50102656347).
  when defined(windows):
    result = p.hasData
  else:
    var fd = TPollfd(fd: p.outputHandle.cint, events: POLLIN)
    result = posix.poll(addr fd, 1, 0) > 0

proc runCaptured*(exe: string, args: seq[string], workDir = "",
                  timeoutMs = 0): tuple[output: string, code: int] =
  ## Runs `exe` (absolute path) with `args` as an argv list; stderr is merged
  ## into stdout. stdin is closed at once so the child can never block on it.
  ## `timeoutMs` > 0 kills the child once it has run that long and returns
  ## code 124 with a final "Error! timed out ..." line (WR-14). 0 (the
  ## default) never times out, so long legitimate encodes are never cut.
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
    if timeoutMs <= 0:
      while true:
        let n = outp.readData(addr buf[0], buf.len)
        if n <= 0: break
        output.add buf[0 ..< n]
      let code = p.waitForExit()
      result = (output, code)
    else:
      # Poll so a silent, hung child cannot block the read past the deadline.
      let deadline = epochTime() + timeoutMs.float / 1000.0
      var timedOut = false
      while true:
        if p.readable:
          let n = p.readAvailable(buf)
          if n <= 0: break
          output.add buf[0 ..< n]
        elif not p.running:
          while p.readable:
            let n = p.readAvailable(buf)
            if n <= 0: break
            output.add buf[0 ..< n]
          break
        elif epochTime() >= deadline:
          timedOut = true
          p.kill()
          break
        else:
          sleep(25)
      if timedOut:
        discard p.waitForExit(5000)
        result = (output & "\nError! timed out after " & timeoutText(timeoutMs) &
                  " and was stopped", TimedOutCode)
      else:
        result = (output, p.waitForExit())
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

const ProbeTimeoutMs* = 10_000
  ## Diagnostic tools (nvidia-smi) can block indefinitely on a wedged driver
  ## or a GPU in reset; they are stopped after this long (WR-05).

proc runProbe*(exe: string, args: seq[string],
               timeoutMs = ProbeTimeoutMs): tuple[output: string, code: int, err: string] =
  ## Runs a short diagnostic tool with a deadline; the process is killed when
  ## it expires. `err` is "" only for exit code 0, else a short reason such
  ## as "nvidia-smi timed out after 10s" or "nvidia-smi failed (exit code 9)".
  let name = extractFilename(exe).changeFileExt("")
  if exe.len == 0: return ("", 127, "not found")
  let (o, c) = runCaptured(exe, args, timeoutMs = timeoutMs)
  if c == TimedOutCode and o.endsWith(" and was stopped"):
    (o, c, name & " timed out after " & timeoutText(timeoutMs))
  elif c != 0:
    (o, c, name & " failed (" & exitCodeText(c) & ")")
  else:
    (o, 0, "")

proc startFailureHint*(code: int, output: string): string =
  ## Why a program most likely could not start, from its Windows NTSTATUS
  ## exit code or the POSIX loader's message; "" when nothing points to a
  ## start-up failure.
  case uint32(cast[uint](code) and 0xFFFF_FFFF'u)
  of 0xC0000135'u32:
    "a DLL it needs is missing (for ffmpeg-hc.exe, the MinGW runtime DLLs " &
      "must sit beside it)"
  of 0xC0000139'u32: "a DLL it loaded is the wrong version (entry point not found)"
  of 0xC000007B'u32: "it, or a DLL it loads, is built for another platform"
  else:
    if "error while loading shared libraries" in output:
      "a shared library it needs is missing"
    elif "Exec format error" in output or "exec format error" in output:
      "it is built for another OS or CPU"
    else: ""

proc failureText*(output: string, code: int): string =
  ## errorTail(output), or "exited with <exit code>" when the child printed
  ## nothing useful (a crash or a missing DLL), so a failure is never blank
  ## (WR-11). A likely start-up cause (missing DLL, missing shared library)
  ## is named after it.
  result = errorTail(output)
  if result.len == 0:
    result = "exited with " & exitCodeText(code) & " and no output"
  let hint = startFailureHint(code, output)
  if hint.len > 0:
    result.add "; " & hint
