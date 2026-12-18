## Output side of `voiceover`: loudness-normalize the narration (D-12) and mix
## it into a video (duck / replace / track, D-09..D-11). Commands are pure
## string builders; every path and filter graph goes through quoteShell.
## Narration is anchored to timeline zero: no itsoffset is ever applied to it.
import std/[os, osproc, strutils, strformat]
import ../util/exe
import ../audio/[render, ffmpeg_chain]
import ../log

const
  duckThreshold* = 0.03
  duckRatio* = 4
  duckAttackMs* = 15
  duckReleaseMs* = 300

type MixMode* = enum
  mmDuck = "duck", mmReplace = "replace", mmTrack = "track"

proc parseMixMode*(s: string): MixMode =
  case s.toLowerAscii.strip
  of "duck": mmDuck
  of "replace": mmReplace
  of "track": mmTrack
  else: raise newException(ValueError, "unknown mix mode: " & s &
                           " (expected duck, replace or track)")

proc duckFilterGraph*(rate: int; layout: string): string =
  let r = if rate <= 0: 48000 else: rate
  let l = if layout.len == 0: "stereo" else: layout
  &"[1:a]aformat=sample_rates={r}:channel_layouts={l},asplit=2[sc][nar];" &
  &"[0:a:0]aformat=sample_rates={r}:channel_layouts={l}[orig];" &
  &"[orig][sc]sidechaincompress=threshold={duckThreshold}:ratio={duckRatio}:" &
  &"attack={duckAttackMs}:release={duckReleaseMs}:makeup=1[ducked];" &
  "[ducked][nar]amix=inputs=2:normalize=0:duration=first[aout]"

proc head(video, narration: string): string =
  quoteShell(ffmpegBin()) & " -hide_banner -loglevel error -y -i " &
    quoteShell(video) & " -i " & quoteShell(narration)

proc extraMaps(keepExtra: bool): string =
  if keepExtra: " -map 0:s? -map 0:t? -c:s copy -c:t copy -map_chapters 0"
  else: " -map_chapters 0"

proc encoderFor(outPath: string; idx, channels: int): string =
  if outPath.splitFile.ext.toLowerAscii == ".webm":
    &"libopus -b:a:{idx} 160k"
  else:
    &"aac -b:a:{idx} {aacBitrateK(channels)}k"

proc buildDuckCmd*(video, narration, outPath: string; rate: int; layout: string;
                   trackCount: int; channels: int; keepExtra = true): string =
  var maps = " -map 0:v? -map " & quoteShell("[aout]")
  for i in 1 ..< trackCount:
    maps.add &" -map 0:a:{i}"
  result = head(video, narration) & " -filter_complex " &
    quoteShell(duckFilterGraph(rate, layout)) & maps & extraMaps(keepExtra) &
    " -c:v copy"
  if trackCount > 1: result.add " -c:a copy"
  result.add " -c:a:0 " & encoderFor(outPath, 0, channels) & " " & quoteShell(outPath)

proc buildTrackCmd*(video, narration, outPath: string; trackCount: int;
                    channels: int; keepExtra = true): string =
  let n = max(trackCount, 0)
  let maps = " -map 0:v?" & (if n > 0: " -map 0:a" else: "") & " -map 1:a"
  head(video, narration) & maps & extraMaps(keepExtra) & " -c copy" &
    &" -c:a:{n} " & encoderFor(outPath, n, channels) &
    &" -metadata:s:a:{n} title=Voice-over -metadata:s:a:{n} language=eng " &
    quoteShell(outPath)

proc buildTrimCmd*(inWav, outWav: string; durSec: float): string =
  quoteShell(ffmpegBin()) & " -hide_banner -loglevel error -y -i " &
    quoteShell(inWav) & &" -t {durSec:.3f} " & quoteShell(outWav)

proc buildPadCmd*(inWav, outWav: string; durSec: float): string =
  ## Pad the narration with trailing silence up to the whole video duration
  ## (F-10), so sidechaincompress/amix and the narration track run to the end.
  quoteShell(ffmpegBin()) & " -hide_banner -loglevel error -y -i " &
    quoteShell(inWav) & &" -af apad=whole_dur={durSec:.3f} " & quoteShell(outWav)

proc normalizeNarration*(inWav, outWav: string): bool =
  ## D-12: Phase 22 step, one linear gain to -16 LUFS plus the -2 dB limiter.
  runLoudnormTwoPassSubprocess(inWav, outWav)

proc runMix(cmdFor: proc (keepExtra: bool): string; outPath: string;
            err: var string): bool =
  let (o1, c1) = execCmdEx(cmdFor(true))
  if c1 == 0 and fileExists(outPath): return true
  let (o2, c2) = execCmdEx(cmdFor(false))
  if c2 == 0 and fileExists(outPath):
    warning "Subtitle/attachment streams could not be copied into " &
      outPath.splitFile.ext & " output; they were left out"
    return true
  let o = if o2.len > 0: o2 else: o1
  err = if o.len > 400: o[o.len - 400 .. ^1] else: o
  false

proc mixNarration*(video, narrationWav, outPath: string;
                   mode: MixMode): tuple[ok: bool, err: string] =
  ## Mix the narration into `video`. Narration longer than the video is
  ## trimmed to it; narration shorter than the video is padded with silence
  ## to the video duration so every mode's audio covers the whole video
  ## (F-10). Narration stays anchored at timeline zero (no itsoffset).
  if not fileExists(video):
    return (false, "could not read video: " & video)
  let pv = probeAudio(video)
  if pv.durationSec <= 0 and pv.audioTracks == 0:
    # No Duration line at all: FFmpeg could not read it.
    let (o, _) = execCmdEx(quoteShell(ffmpegBin()) & " -hide_banner -i " & quoteShell(video))
    if "Duration:" notin o:
      return (false, "could not read video: " & video)
  var narr = narrationWav
  var temp = ""  # the trim or pad temp file, whichever was created
  defer:
    if temp.len > 0 and fileExists(temp): discard tryRemoveFile(temp)
  let pn = probeAudio(narrationWav)
  if pv.durationSec > 0 and pn.durationSec > pv.durationSec + 0.05:
    temp = narrationWav.changeFileExt("") & "_trim.wav"
    let (_, code) = execCmdEx(buildTrimCmd(narrationWav, temp, pv.durationSec))
    if code == 0 and fileExists(temp): narr = temp
  elif pv.durationSec > 0 and pn.durationSec > 0 and
       pn.durationSec < pv.durationSec - 0.05:
    temp = narrationWav.changeFileExt("") & "_pad.wav"
    let (o, code) = execCmdEx(buildPadCmd(narrationWav, temp, pv.durationSec))
    if code != 0 or not fileExists(temp):
      let tail = if o.len > 400: o[o.len - 400 .. ^1] else: o
      return (false, "could not pad narration to the video length: " & tail.strip)
    narr = temp
  var eff = mode
  if pv.audioTracks == 0 and mode in {mmDuck, mmTrack}:
    warning "voiceover: " & video &
      " has no audio; the narration becomes its only audio track"
    eff = mmReplace
  var err = ""
  case eff
  of mmReplace:
    if muxEnhancedAudio(video, narr, outPath, trackCount = 1,
                        channels = max(pv.channels, 1)):
      return (true, "")
    err = "ffmpeg failed to mix narration (replace)"
    return (false, err)
  of mmDuck:
    let layout =
      if pv.layout.len > 0: pv.layout
      elif pv.channels == 1: "mono"
      else: "stereo"
    let tc = max(pv.audioTracks, 1)
    let ch = max(pv.channels, 2)
    if runMix(proc (k: bool): string =
                buildDuckCmd(video, narr, outPath, pv.sampleRate, layout, tc, ch, k),
              outPath, err):
      return (true, "")
  of mmTrack:
    let tc = pv.audioTracks
    if runMix(proc (k: bool): string =
                buildTrackCmd(video, narr, outPath, tc, 2, k),
              outPath, err):
      return (true, "")
  (false, "ffmpeg failed to mix narration (" & $mode & "): " & err)
