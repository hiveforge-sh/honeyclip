## Narration pipeline: units -> synthesized clips -> raw PCM -> placement ->
## atempo -> one WAV -> loudness -> audio file or video mix.
import std/[os, strutils, strformat]
import ../http_client
import ../log
import ./[script, timing, mix, provider]
import ../audio/[render, ffmpeg_chain]

type
  NarrationResult* = object
    ok*: bool
    wavPath*: string
    placements*: seq[Placement]
    err*: string
    warn*: string  ## the D-02 moved-lines warning ("" when none)

proc fail(msg: string): NarrationResult =
  NarrationResult(ok: false, err: msg)

proc generateNarration*(units: seq[Unit]; format: ScriptFormat;
                        p: VoiceProvider; http: HttpClientLike;
                        o: TtsOptions; elVoiceId, workDir: string
                       ): NarrationResult =
  var raws: seq[string]
  var slots: seq[Slot]
  for i, u in units:
    info &"voiceover: synthesizing {i+1}/{units.len}"
    let s = synthesizeUnit(p, http, u.text, workDir / &"u{i:05}", o, elVoiceId)
    if not s.ok:
      return fail(&"synthesis failed on unit {i+1}: " & s.err)  # D-06: no fallback
    var raw = s.path
    if not s.isRaw:
      raw = workDir / &"u{i:05}.raw"
      let c = clipToRaw(s.path, raw)
      discard tryRemoveFile(s.path)
      if not c.ok:
        return fail(&"could not convert unit {i+1}: " & c.err)
    let durMs = rawDurationMs(getFileSize(raw))
    raws.add raw
    if format != sfTxt:
      slots.add Slot(startMs: u.startMs, durMs: durMs, gapMs: 0)
    else:
      slots.add Slot(startMs: -1, durMs: durMs, gapMs: u.gapMs)
  let pl = planPlacement(slots)
  var clips: seq[tuple[startMs: int64, pcm: string]]
  for i, r in raws:
    var f = r
    if pl[i].tempo > 1.0001:
      f = workDir / &"u{i:05}_t.raw"
      let c = clipToRaw(r, f, pl[i].tempo, inputIsRaw = true)
      if not c.ok:
        return fail(&"could not speed up unit {i+1}: " & c.err)
    clips.add (pl[i].startMs, readFile(f))
  let pcm = assemblePcm(clips)
  clips = @[]
  let rawWav = workDir / "narration_raw.wav"
  writeWav16Mono(rawWav, pcm)
  let warn = formatMovedWarning(pl)
  if warn != "": warning warn  # D-02
  let outWav = workDir / "narration.wav"
  if not normalizeNarration(rawWav, outWav):
    return fail("could not normalize narration loudness")
  NarrationResult(ok: true, wavPath: outWav, placements: pl, warn: warn)

proc defaultOutputPath*(scriptPath, video: string): string =
  if video == "":
    let (d, n, _) = splitFile(scriptPath)
    d / (n & ".voiceover.wav")
  else:
    let (d, n, e) = splitFile(video)
    d / (n & ".voiceover" & e)

proc clippedWarning*(cut: seq[int]): string =
  "voiceover: lines " & cut.join(", ") &
    " run past the end of the video and were cut; shorten them or use a longer video"

proc deliverNarration*(narrationWav: string; placements: seq[Placement];
                       outPath, video: string; mode: MixMode
                      ): tuple[ok: bool, err: string] =
  var ok = false
  var err = ""
  if video == "":
    ok = writeAudioOnly(narrationWav, outPath)
  else:
    let durMs = int64(probeAudio(video).durationSec * 1000)
    if durMs > 0:
      let cut = clippedLines(placements, durMs)
      if cut.len > 0: warning clippedWarning(cut)
    let r = mixNarration(video, narrationWav, outPath, mode)
    ok = r.ok
    err = r.err
  if not ok:
    return (false, "could not write output " & outPath &
            (if err != "": ": " & err else: ""))
  (true, "")
