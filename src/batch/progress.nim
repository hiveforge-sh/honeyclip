## Per-file batch progress: pure formatters plus a lock-protected sink that
## malebolgia workers can share through a `ptr BatchProgress` (D-20).
## Elapsed time is wall-clock (epochTime).

import std/[locks, strformat, strutils, times, terminal]

type
  WriteProc* = proc (s: string) {.gcsafe, nimcall.}

  BatchProgress* = object
    lock*: Lock
    total*, done*, failed*: int
    startedAt*: float
    tty*: bool
    write*: WriteProc

proc fmtDur*(secs: float): string =
  ## m:ss, or h:mm:ss from one hour up; rounds down.
  let s = max(0, int(secs))
  let h = s div 3600
  let m = (s mod 3600) div 60
  let sec = s mod 60
  if h > 0: &"{h}:{m:02}:{sec:02}"
  else: &"{m}:{sec:02}"

proc formatBatchStatus*(done, total, failed: int, elapsed: float): string =
  let pct = if total <= 0: 100 else: min(100, done * 100 div total)
  let eta =
    if done <= 0: "--:--"
    else: fmtDur(elapsed / done.float * max(0, total - done).float)
  result = &"[batch] {done}/{total} {pct}% elapsed {fmtDur(elapsed)} ETA {eta}"
  if failed > 0: result.add &" ({failed} failed)"

proc formatResultLine*(name: string, ok: bool, secs: float, err: string,
                       notice = ""): string =
  ## `notice` tells the user about a step that was skipped on a successful
  ## file, e.g. captions on a clip without speech (WR-12), or how face
  ## detection ran (GPU notices, also on failed files: WR-04).
  if ok:
    result = &"[batch] OK   {name} ({secs:.1f}s)"
  else:
    result = &"[batch] FAIL {name} ({secs:.1f}s): {err}"
  if notice.len > 0: result.add &" [{notice}]"

proc formatFailureSummary*(failed: seq[tuple[path, err: string]]): string =
  if failed.len == 0: return ""
  result = &"[batch] {failed.len} file(s) failed:"
  for f in failed:
    result.add &"\n  {f.path}: {f.err}"

proc stdoutWrite*(s: string) {.gcsafe, nimcall.} =
  stdout.writeLine(s)
  stdout.flushFile()

proc initProgress*(p: ptr BatchProgress, total: int, tty = isatty(stdout)) =
  initLock(p.lock)
  p.total = total
  p.done = 0
  p.failed = 0
  p.startedAt = epochTime()
  p.tty = tty
  p.write = stdoutWrite

proc fileDone*(p: ptr BatchProgress, name: string, ok: bool, secs: float, err: string,
               notice = "") =
  ## Safe to call concurrently. Emits a result line then a status line,
  ## always newline-terminated (no carriage returns, TTY or not).
  acquire(p.lock)
  try:
    inc p.done
    if not ok: inc p.failed
    p.write(formatResultLine(name, ok, secs, err, notice))
    p.write(formatBatchStatus(p.done, p.total, p.failed, epochTime() - p.startedAt))
  finally:
    release(p.lock)

proc progressNote*(p: ptr BatchProgress, line: string) =
  ## One line from a worker thread (GPU notices); serialised with fileDone.
  if p == nil:
    stdoutWrite(line)
    return
  acquire(p.lock)
  try:
    p.write(line)
  finally:
    release(p.lock)

proc deinitProgress*(p: ptr BatchProgress) =
  deinitLock(p.lock)
