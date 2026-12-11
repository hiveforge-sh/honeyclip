## Deterministic narration timeline: a pure placement planner over integer
## milliseconds, PCM assembly into one buffer, a WAV writer, and the FFmpeg
## command that converts a synthesized clip into raw mono s16le at 24 kHz.

import std/[math, strformat, strutils, os, osproc]
import ../util/exe

const
  maxSpeedup* = 1.25      ## cap on time-stretching an overrunning line (D-02)
  narrationRate* = 24000  ## narration sample rate, mono s16le

type
  Slot* = object
    startMs*: int64   ## requested start; -1 means sequential (cursor + gapMs)
    durMs*: int64     ## natural speech duration
    gapMs*: int64     ## gap before this unit when sequential
  Placement* = object
    idx*: int
    requestedMs*: int64
    startMs*: int64
    tempo*: float
    endMs*: int64
    movedMs*: int64

proc planPlacement*(slots: openArray[Slot]; cap = maxSpeedup): seq[Placement] =
  ## Rules (D-02/D-03):
  ## - tempo is always >= 1.0: speech is never slowed; an underrun is followed
  ##   by silence and the next line stays anchored to its timestamp.
  ## - a line that would run past the NEXT TIMED slot's start is sped up by
  ##   durMs/available, capped at `cap`.
  ## - if it still overruns, following lines are pushed back (cascading);
  ##   movedMs records how far each line moved from its requested start.
  ## - sequential slots (startMs < 0) are never stretched; they play back to
  ##   back separated by gapMs.
  ## - the last line has no next start and is never stretched.
  var cursor = 0'i64
  for i, s in slots:
    let requested = if s.startMs < 0: cursor + s.gapMs else: s.startMs
    let start = max(requested, cursor)
    var tempo = 1.0
    if i + 1 < slots.len and slots[i + 1].startMs >= 0 and
       start + s.durMs > slots[i + 1].startMs:
      let avail = slots[i + 1].startMs - start
      tempo = if avail <= 0: cap else: min(cap, s.durMs.float / avail.float)
    tempo = max(tempo, 1.0)
    tempo = round(tempo * 10000) / 10000
    let endMs = start + int64(round(s.durMs.float / tempo))
    result.add Placement(idx: i, requestedMs: requested, startMs: start,
                         tempo: tempo, endMs: endMs, movedMs: start - requested)
    cursor = endMs

proc fmtMs(ms: int64): string =
  let h = ms div 3_600_000
  let m = (ms div 60_000) mod 60
  let s = (ms div 1000) mod 60
  let r = ms mod 1000
  &"{h:02}:{m:02}:{s:02}.{r:03}"

proc formatMovedWarning*(placements: openArray[Placement]): string =
  ## "" when nothing moved.
  var lines: seq[string]
  for p in placements:
    if p.movedMs > 0:
      let secs = p.movedMs.float / 1000.0
      lines.add &"  line {p.idx + 1} at {fmtMs(p.requestedMs)} moved +{secs:.3f}s"
  if lines.len == 0: return ""
  "voiceover: some lines ran long even at 1.25x and were pushed back; " &
    "shorten them to stay in sync:\n" & lines.join("\n")

proc clippedLines*(placements: openArray[Placement]; limitMs: int64): seq[int] =
  ## 1-based indices of placements whose speech ends after limitMs.
  for p in placements:
    if p.endMs > limitMs: result.add p.idx + 1

proc rawDurationMs*(byteLen: int64): int64 =
  byteLen div 2 div (narrationRate div 1000)

proc assemblePcm*(clips: openArray[tuple[startMs: int64, pcm: string]]): string =
  ## Places s16le clips at exact sample offsets (24 samples = 48 bytes per ms).
  ## Overlaps: the later clip overwrites.
  const bytesPerMs = (narrationRate div 1000) * 2
  var total = 0'i64
  for c in clips:
    total = max(total, c.startMs * bytesPerMs + (c.pcm.len.int64 and not 1'i64))
  if total <= 0: return ""
  result = newString(total.int)
  for c in clips:
    let n = c.pcm.len and not 1
    if n > 0:
      copyMem(addr result[(c.startMs * bytesPerMs).int], unsafeAddr c.pcm[0], n)

proc addU32(s: var string; x: uint32) =
  for i in 0 ..< 4: s.add char((x shr (8 * i)) and 0xff)

proc addU16(s: var string; x: uint16) =
  for i in 0 ..< 2: s.add char((x shr (8 * i)) and 0xff)

proc writeWav16Mono*(path: string; pcm: string; rate = narrationRate) =
  var h = "RIFF"
  h.addU32 uint32(36 + pcm.len)
  h.add "WAVEfmt "
  h.addU32 16
  h.addU16 1
  h.addU16 1
  h.addU32 uint32(rate)
  h.addU32 uint32(rate * 2)
  h.addU16 2
  h.addU16 16
  h.add "data"
  h.addU32 uint32(pcm.len)
  writeFile(path & ".tmp", h & pcm)
  moveFile(path & ".tmp", path)

proc buildClipToRawCmd*(inPath, outRaw: string; tempo = 1.0;
                        inputIsRaw = false): string =
  result = quoteShell(ffmpegBin()) & " -hide_banner -nostats -loglevel error -y "
  if inputIsRaw: result.add "-f s16le -ar 24000 -ac 1 "
  result.add "-i " & quoteShell(inPath)
  if tempo > 1.0001:
    result.add " -af " & quoteShell(&"atempo={tempo:.4f}")
  result.add " -ac 1 -ar 24000 -f s16le " & quoteShell(outRaw)

proc clipToRaw*(inPath, outRaw: string; tempo = 1.0;
                inputIsRaw = false): tuple[ok: bool, err: string] =
  try:
    let (output, code) = execCmdEx(buildClipToRawCmd(inPath, outRaw, tempo, inputIsRaw))
    if code != 0:
      let tail = if output.len > 400: output[^400 .. ^1] else: output
      return (false, "ffmpeg could not convert clip: " & tail)
    if not fileExists(outRaw) or getFileSize(outRaw) == 0:
      return (false, "ffmpeg wrote no audio for clip")
    return (true, "")
  except CatchableError as e:
    return (false, "ffmpeg could not convert clip: " & e.msg)
