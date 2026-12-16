## Per-file brand pipeline: captions -> watermark -> intro/outro join (D-06, D-23).
## Each step is an isolated argv-list pass writing a temp file with a real
## media extension next to the output, then safely replacing the output.

import std/[os, strutils, strformat, tempfiles, json]
import ./templates, ./exec
import ../brand/[watermark, concat]
import ../media
import ../util/videocodec
import ../util/exe
import ../transcript/types as ttypes

type
  BrandCtx* = object
    exePath*, ffmpeg*, whisperModel*: string  ## ffmpeg: bundledFfmpegBin() (D-02)
    timeoutMs*: int     ## per subprocess; 0 = none (WR-14)
  StepResult* = tuple[ok: bool, step: string, err: string, notice: string]
    ## `notice` (on success) names steps that were skipped, e.g. captions on
    ## a clip with no speech or no audio (WR-12).

proc brandTempPath*(output: string, n: int): string =
  let (_, name, ext) = splitFile(output)
  let leaf = &"{name}.brand{n}{ext}"
  # Keep the caller's directory text (and separators) verbatim.
  output[0 ..< output.len - name.len - ext.len] & leaf

proc transcriptArgs*(video, model, outDir: string): seq[string] =
  @["transcript", video, model, "--single-speaker", "--no-backup", "-o", outDir]

proc captionBurnArgs*(input, transcript, output: string,
                      style: CaptionStyleConfig): seq[string] =
  let preset = if style.preset.len == 0: "traditional" else: style.preset
  result = @["caption", "burn", "-i", input, "-t", transcript, "-o", output,
             "--style", preset]
  if style.fontPath.len > 0: result.add @["--font", style.fontPath]
  if style.fontSize > 0: result.add @["--fontsize", $style.fontSize]
  if style.color.len > 0: result.add @["--color", style.color]
  if style.position.len > 0: result.add @["--position", style.position]
  # Explicit false must reach the CLI too, or a preset's default stays on (WR-03).
  if style.outline.isSome:
    result.add(if style.outline.get: "--outline" else: "--no-outline")
  if style.shadow.isSome:
    result.add(if style.shadow.get: "--shadow" else: "--no-shadow")
  if style.backgroundBox.isSome:
    result.add(if style.backgroundBox.get: "--box" else: "--no-box")

proc replaceOutput*(tmp, final: string): string =
  ## Backup-then-move with restore on failure. Returns "" on success.
  if not fileExists(tmp):
    return &"brand temp file missing: {tmp}"
  let (dir, name, ext) = splitFile(final)
  let leaf = &"{name}.brandbak{ext}"
  let bak = if dir.len == 0: leaf else: dir / leaf
  var movedBak = false
  try:
    if fileExists(final):
      moveFile(final, bak)
      movedBak = true
    moveFile(tmp, final)
    if movedBak: removeFile(bak)
    return ""
  except CatchableError as e:
    try:
      if movedBak and not fileExists(final) and fileExists(bak):
        moveFile(bak, final)
    except CatchableError:
      discard
    return e.msg

proc probeClip*(path: string): ClipProps =
  let info = initMediaInfo(path)
  if info.v.len == 0:
    raise newException(ValueError, &"no video stream in {path}")
  let v = info.v[0]
  result.width = int(v.width)
  result.height = int(v.height)
  result.fps = $int(v.avg_rate.num) & "/" & $int(v.avg_rate.den)
  result.duration = info.duration
  if info.a.len > 0:
    result.hasAudio = true
    result.sampleRate = int(info.a[0].sampleRate)
    result.channels = int(info.a[0].channels)

proc cleanTmp*(p: string) =
  try:
    if fileExists(p): removeFile(p)
  except CatchableError:
    discard

proc anyBrandSteps*(b: BrandConfig): bool =
  ## True when runBrandSteps would change the file.
  b.captionStyle.enabled or b.watermark.enabled or
    b.introOutro.introPath.len > 0 or b.introOutro.outroPath.len > 0

proc captionSkipReason*(transcriptOutput: string): string =
  ## Non-empty when a failed `honeyclip transcript` only means "nothing to
  ## caption" (no speech), which must not fail the file (WR-12).
  if NoTranscriptContent in transcriptOutput: "captions skipped: no speech found"
  else: ""

const NonSpeechWords = ["BLANKAUDIO", "SILENCE", "MUSIC", "NOSPEECH", "INAUDIBLE", "NOISE"]

proc isNonSpeechOnly*(words: seq[string]): bool =
  ## True when whisper's words are only its non-speech markers, which it
  ## emits for silent or music-only audio instead of nothing: `[BLANK_AUDIO]`
  ## (often split into "BL" "ANK" "AUD" "IO"), `(chimes)`, `[Music]`, `*sigh*`,
  ## `♪`. Burning those as captions is wrong, so they count as no speech (WR-12).
  var joined = words.join("")
  # Drop bracketed / parenthesised / starred descriptions.
  for (o, c) in [('[', ']'), ('(', ')'), ('*', '*')]:
    while true:
      let i = joined.find(o)
      if i < 0: break
      let j = joined.find(c, i + 1)
      if j < 0:
        joined = joined[0 ..< i]
        break
      joined = joined[0 ..< i] & joined[j + 1 .. ^1]
  var letters = ""
  for ch in joined:
    if ch in {'A'..'Z', 'a'..'z', '0'..'9'}: letters.add ch.toUpperAscii
  for w in NonSpeechWords:
    letters = letters.replace(w, "")
  letters.len == 0

proc transcriptWords(path: string): seq[string] =
  let j = parseFile(path)
  for w in j{"words"}.getElems():
    result.add w{"text"}.getStr()

template fail(step, msg: string): StepResult = (false, step, msg, "")

proc runBrandSteps*(outputPath: string, brand: BrandConfig,
                    ctx: BrandCtx): StepResult =
  var notices: seq[string]
  # (1) captions. A clip with no audio or no speech keeps going without
  # captions (watermark and intro/outro still apply) and says so (WR-12).
  if brand.captionStyle.enabled:
    let tmp = brandTempPath(outputPath, 1)
    var work = ""
    try:
      block captions:
        if not probeClip(outputPath).hasAudio:
          notices.add "captions skipped: no audio"
          break captions
        work = createTempDir("hc_cap_", "")
        let (o1, c1) = runCaptured(ctx.exePath,
          transcriptArgs(outputPath, ctx.whisperModel, work), timeoutMs = ctx.timeoutMs)
        if c1 != 0:
          let skip = captionSkipReason(o1)
          if skip.len > 0:
            notices.add skip
            break captions
          return fail("captions", failureText(o1, c1))
        let stem = splitFile(outputPath).name
        if isNonSpeechOnly(transcriptWords(work / (stem & ".json"))):
          notices.add "captions skipped: no speech found"
          break captions
        let (o2, c2) = runCaptured(ctx.exePath,
          captionBurnArgs(outputPath, work / (stem & ".json"), tmp, brand.captionStyle),
          timeoutMs = ctx.timeoutMs)
        if c2 != 0:
          cleanTmp(tmp)
          return fail("captions", failureText(o2, c2))
        let e = replaceOutput(tmp, outputPath)
        if e.len > 0:
          cleanTmp(tmp)
          return fail("captions", e)
    except CatchableError as e:
      cleanTmp(tmp)
      return fail("captions", e.msg)
    finally:
      if work.len > 0:
        try: removeDir(work)
        except CatchableError: discard

  # (2) watermark (main clip only, D-03)
  if brand.watermark.enabled:
    if ctx.ffmpeg == "":
      return fail("watermark", NoBrandFfmpegMsg)
    let tmp = brandTempPath(outputPath, 2)
    try:
      let w = brand.watermark
      let main = probeClip(outputPath)
      let graph = buildWatermarkGraph(parseWatermarkPosition(w.position),
        w.offsetX, w.offsetY, w.scale, w.opacity, main.width)
      let argv = @FfmpegQuiet & @["-i", outputPath, "-i", w.imagePath,
        "-filter_complex", graph, "-map", "[v]", "-map", "0:a?", "-c:a", "copy"] &
        videoEncodeArgs(tmp) & @[tmp]
      let (o, c) = runCaptured(ctx.ffmpeg, argv, timeoutMs = ctx.timeoutMs)
      if c != 0:
        cleanTmp(tmp)
        return fail("watermark", failureText(o, c))
      let e = replaceOutput(tmp, outputPath)
      if e.len > 0:
        cleanTmp(tmp)
        return fail("watermark", e)
    except CatchableError as e:
      cleanTmp(tmp)
      return fail("watermark", e.msg)

  # (3) intro/outro join (D-04)
  let io = brand.introOutro
  if io.introPath.len > 0 or io.outroPath.len > 0:
    if ctx.ffmpeg == "":
      return fail("intro/outro", NoBrandFfmpegMsg)
    let tmp = brandTempPath(outputPath, 3)
    try:
      var paths: seq[string]
      var clips: seq[ClipProps]
      var mainIndex = 0
      if io.introPath.len > 0:
        paths.add io.introPath
        clips.add probeClip(io.introPath)
        mainIndex = 1
      paths.add outputPath
      clips.add probeClip(outputPath)
      if io.outroPath.len > 0:
        paths.add io.outroPath
        clips.add probeClip(io.outroPath)
      let (graph, hasAudio) = buildJoinGraph(clips, mainIndex)
      var argv = @FfmpegQuiet
      for p in paths: argv.add @["-i", p]
      argv.add @["-filter_complex", graph, "-map", "[v]"]
      if hasAudio: argv.add @["-map", "[a]"]
      # Encoders that fit the output container (WR-13).
      argv.add videoEncodeArgs(tmp)
      if hasAudio: argv.add audioEncodeArgs(tmp)
      argv.add tmp
      let (o, c) = runCaptured(ctx.ffmpeg, argv, timeoutMs = ctx.timeoutMs)
      if c != 0:
        cleanTmp(tmp)
        return fail("intro/outro", failureText(o, c))
      let e = replaceOutput(tmp, outputPath)
      if e.len > 0:
        cleanTmp(tmp)
        return fail("intro/outro", e)
    except CatchableError as e:
      cleanTmp(tmp)
      return fail("intro/outro", e.msg)

  result = (true, "", "", notices.join("; "))
