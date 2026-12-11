## honeyclip voiceover subcommand
##
## AI voice-over: turns a script (.txt, .srt, .vtt or a honeyclip transcript
## .json) into narration audio with Piper (local) or ElevenLabs (cloud), and
## optionally mixes it into a video.

import std/[math, parseopt, strutils, os, terminal, unicode]
import ../voice/[script, provider, elevenlabs_tts, catalog, paths, pipeline, mix]
import ../analyze/audio_enhance
import ../util/exe
import ../config
import ../http_client
import ../log

const helpText* = """usage: honeyclip voiceover SCRIPT [options]

Generate AI voice-over narration from a script.

Arguments:
  SCRIPT                  Script file: .txt (read continuously), or .srt /
                            .vtt / honeyclip transcript .json (each line is
                            placed at its timestamp). Lines that run long are
                            sped up to 1.25x, then later lines are pushed back
                            with a warning; short lines are followed by silence.

Options:
  --backend=BACKEND       auto | local | elevenlabs (default: auto)
                            auto        local Piper if installed with the voice,
                                        else ElevenLabs if a key is set (warns
                                        that the text is uploaded)
                            local       Piper (pip install piper-tts)
                            elevenlabs  ELEVENLABS_API_KEY or [elevenlabs] apiKey
                                        in config.toml (paid)
  --voice NAME            Voice: a Piper voice name, or an ElevenLabs name/ID
                            (default: en_US-lessac-medium or [voiceover] voice)
  --list-voices           List installed and downloadable Piper voices, or the
                            account's voices with --backend=elevenlabs
  --lang CODE             Language for --list-voices (default: en; `all` lists
                            every language)
  --download-voice NAME   Show the size, then download a Piper voice
  --video FILE            Mix the narration into this video
  --mix MODE              duck | replace | track (default: duck); needs --video
                            duck     lower the original audio under the narration
                            replace  use only the narration as audio
                            track    add the narration as a separate audio track
  -o, --output PATH       Output path (default: {script}.voiceover.wav, or
                            {video}.voiceover.{ext} with --video)
  --speed X               Speaking speed: 0.5-2.0 local, 0.7-1.2 elevenlabs
                            (default: 1.0)

Piper only:
  --length-scale X        Phoneme length (alternative to --speed)
  --noise-scale X         Generator noise
  --noise-w X             Phoneme width noise

ElevenLabs only:
  --stability X           Voice stability, 0-1
  --style X               Style exaggeration, 0-1
  --model ID              Model, e.g. eleven_multilingual_v2

  --yes                   Skip the ElevenLabs cost confirmation
  -q, --quiet             Suppress progress output
  --debug                 Show debug information
  --help                  Show this help

Examples:
  honeyclip voiceover script.txt
  honeyclip voiceover script.srt --voice en_US-amy-medium -o narration.wav
  honeyclip voiceover --list-voices
  honeyclip voiceover --download-voice en_US-lessac-medium

Re-voice a video from its own transcript:
  honeyclip transcript video.mp4
  honeyclip voiceover video.srt --video video.mp4 --mix replace
"""

type
  VoiceoverOptions* = object
    scriptPath*: string
    backend*: string
    voice*: string
    listVoices*: bool
    downloadVoice*: string
    lang*: string
    video*: string
    mix*: MixMode
    mixGiven*: bool
    outputPath*: string
    tts*: TtsOptions
    autoYes*: bool
    quiet*: bool
    debug*: bool
    helpShown*: bool

proc parseFloatFlag(name, v: string): float =
  try:
    result = parseFloat(v)
  except ValueError:
    raise newException(ValueError, "invalid value for --" & name & ": " & v)
  if result.classify in {fcNan, fcInf, fcNegInf}:  # WR-04: NaN passes every range check
    raise newException(ValueError, "invalid value for --" & name & ": " & v)

proc isSamePath*(a, b: string): bool =
  ## Same file, ignoring case on Windows (WR-03), or the same existing file
  ## reached through different paths (links, 8.3 names).
  if a == "" or b == "": return false
  if cmpPaths(absolutePath(a), absolutePath(b)) == 0: return true
  try:
    fileExists(a) and fileExists(b) and sameFile(a, b)
  except OSError:
    false

proc parseArgs*(args: seq[string]): tuple[opts: VoiceoverOptions, code: int] =
  ## Pure argument parsing: exit code 0 to continue (or after --help), 2 on
  ## usage errors.
  result.opts.backend = "auto"
  result.opts.lang = "en"
  result.opts.mix = mmDuck
  result.opts.tts = defaultTtsOptions()
  const valueFlags = ["-o", "--output", "--backend", "--voice",
                      "--download-voice", "--lang", "--video", "--mix",
                      "--speed", "--length-scale", "--noise-scale",
                      "--noise-w", "--stability", "--style", "--model"]
  var joined: seq[string]
  var i = 0
  while i < args.len:
    if args[i] in valueFlags:
      if i + 1 >= args.len:  # WR-05: a value flag at the end has no value
        stderr.writeLine "missing value for " & args[i]
        return (result.opts, 2)
      joined.add args[i] & "=" & args[i + 1]
      i += 2
    else:
      joined.add args[i]
      i += 1
  var p = initOptParser(joined)
  try:
    while true:
      p.next()
      case p.kind
      of cmdEnd: break
      of cmdShortOption, cmdLongOption:
        case p.key.toLowerAscii
        of "backend": result.opts.backend = p.val
        of "voice": result.opts.voice = p.val
        of "list-voices": result.opts.listVoices = true
        of "download-voice": result.opts.downloadVoice = p.val
        of "lang": result.opts.lang = p.val
        of "video": result.opts.video = p.val
        of "mix":
          result.opts.mix = parseMixMode(p.val)
          result.opts.mixGiven = true
        of "o", "output": result.opts.outputPath = p.val
        of "speed": result.opts.tts.speed = parseFloatFlag("speed", p.val)
        of "length-scale": result.opts.tts.lengthScale = parseFloatFlag("length-scale", p.val)
        of "noise-scale": result.opts.tts.noiseScale = parseFloatFlag("noise-scale", p.val)
        of "noise-w": result.opts.tts.noiseW = parseFloatFlag("noise-w", p.val)
        of "stability": result.opts.tts.stability = parseFloatFlag("stability", p.val)
        of "style": result.opts.tts.style = parseFloatFlag("style", p.val)
        of "model": result.opts.tts.model = p.val
        of "yes": result.opts.autoYes = true
        of "q", "quiet": result.opts.quiet = true
        of "debug": result.opts.debug = true
        of "help":
          echo helpText
          result.opts.helpShown = true
          return (result.opts, 0)
        else:
          stderr.writeLine "unknown flag: " & p.key
          stderr.writeLine helpText
          return (result.opts, 2)
      of cmdArgument:
        if result.opts.scriptPath == "":
          result.opts.scriptPath = p.key
        else:
          stderr.writeLine "unexpected arg: " & p.key
          return (result.opts, 2)
  except ValueError as e:
    stderr.writeLine e.msg
    return (result.opts, 2)
  if result.opts.listVoices and result.opts.downloadVoice != "":
    stderr.writeLine "--list-voices and --download-voice are mutually exclusive"
    return (result.opts, 2)
  if result.opts.mixGiven and result.opts.video == "":
    stderr.writeLine "--mix needs --video"
    return (result.opts, 2)
  result.code = 0

proc run*(args: seq[string]): int =
  let (opts, code) = parseArgs(args)
  if code != 0: return code
  if opts.helpShown: return 0
  if opts.quiet: quiet = true
  if opts.debug: isDebug = true

  let http = newRealHttpClient(timeoutMs = 300_000)
  defer: http.close()
  let tty = isatty(stdin) and isatty(stdout)
  let voicesDir = resolveVoicesDir()
  let apiKey = resolveElevenlabsKey()
  let keyHint = "set ELEVENLABS_API_KEY or [elevenlabs] apiKey in config.toml"

  # --download-voice (D-13: size shown before the download)
  if opts.downloadVoice != "":
    if opts.backend.toLowerAscii == "elevenlabs":
      stderr.writeLine "Error! --download-voice is for local Piper voices; ElevenLabs voices live in your account"
      return 2
    if not isSafeVoiceName(opts.downloadVoice):
      stderr.writeLine "Error! invalid voice name: " & opts.downloadVoice
      return 2
    let cat = fetchCatalog(http)
    if not cat.ok:
      stderr.writeLine "Error! could not load the Piper voice catalog: " & cat.err
      return 1
    let idx = findCatalogVoice(cat.voices, opts.downloadVoice)
    if idx < 0:
      stderr.writeLine "Error! unknown Piper voice: " & opts.downloadVoice &
        ". See honeyclip voiceover --list-voices"
      return 1
    let v = cat.voices[idx]
    if isVoiceInstalled(voicesDir, v.key):
      info "Voice " & v.key & " is already installed"
      return 0
    if not quiet:
      echo "Downloading " & v.key & " (" & catalog.formatSize(voiceDownloadSize(v)) &
           ") to " & voicesDir
    let d = downloadVoice(v, voicesDir, realDownload)
    if not d.ok:
      stderr.writeLine "Error! " & d.err
      return 1
    info "Installed voice " & v.key & "; use --voice " & v.key
    return 0

  # --list-voices
  if opts.listVoices:
    if opts.backend.toLowerAscii == "elevenlabs":
      if apiKey == "":
        stderr.writeLine "Error! listing ElevenLabs voices needs an API key: " & keyHint
        return 1
      let l = listElevenlabsVoices(http, apiKey)
      if not l.ok:
        stderr.writeLine "Error! " & l.err
        return 1
      for v in l.voices:
        echo v.name & "  " & v.id
      return 0
    let installed = installedVoices(voicesDir)
    var voices: seq[CatalogVoice]
    let cat = fetchCatalog(http)
    if cat.ok: voices = cat.voices
    else:
      warning "could not load the voice catalog: " & cat.err &
        "; showing installed voices only"
    echo formatVoiceList(voices, installed, opts.lang)
    return 0

  # Script
  if opts.scriptPath == "":
    if opts.video != "":
      stderr.writeLine "Error! voiceover needs a script; run `honeyclip transcript " &
        opts.video & "` and pass its .srt/.vtt/.json output"
      return 2
    echo helpText
    return 2
  if not fileExists(opts.scriptPath):
    stderr.writeLine "Error! file not found: " & opts.scriptPath
    return 1
  if opts.video != "" and not fileExists(opts.video):
    stderr.writeLine "Error! file not found: " & opts.video
    return 1
  if ffmpegBin() == "":
    stderr.writeLine "Error! ffmpeg not found: set HONEYCLIP_FFMPEG or put ffmpeg on PATH"
    return 1
  var format: ScriptFormat
  var lines: seq[ScriptLine]
  try:
    let l = loadScript(opts.scriptPath)
    format = l.format
    lines = l.lines
  except ValueError as e:
    stderr.writeLine "Error! " & e.msg
    return 1

  let finalOut =
    if opts.outputPath != "": opts.outputPath
    else: defaultOutputPath(opts.scriptPath, opts.video)
  if isSamePath(finalOut, opts.scriptPath) or
     (opts.video != "" and isSamePath(finalOut, opts.video)):
    stderr.writeLine "Error! output would overwrite the input: " & finalOut
    return 1

  # Backend (D-06: no fallback after this point)
  let piperVoice = resolvePiperVoice(opts.voice)
  var p: VoiceProvider
  try:
    p = resolveVoiceProvider(opts.backend, apiKey, piperVoice, voicesDir)
  except ValueError as e:
    stderr.writeLine "Error! " & e.msg
    return 1
  let kerr = validateKnobs(p.kind, opts.tts)
  if kerr != "":
    stderr.writeLine "Error! " & kerr
    return 2

  let units = splitUnits(lines, format, maxUnitChars(p.kind))
  if units.len > 5000:
    stderr.writeLine "Error! script has more than 5000 lines/sentences"
    return 1

  # ElevenLabs: resolve the voice, then gate the cost before any synthesis.
  var elVoiceId = ""
  if p.kind == vpElevenlabs:
    let wanted =
      if opts.voice != "": opts.voice
      else: resolveElevenlabsVoice()
    if wanted == "":
      let l = listElevenlabsVoices(http, p.apiKey)
      if not l.ok or l.voices.len == 0:
        stderr.writeLine "Error! no ElevenLabs voice available: " &
          (if l.err != "": l.err else: "your account has no voices") &
          ". Pass --voice NAME"
        return 1
      elVoiceId = l.voices[0].id
      info "voiceover: using ElevenLabs voice " & l.voices[0].name &
        " (set --voice or [voiceover] elevenlabsVoice)"
    else:
      let r = resolveElevenlabsVoiceId(http, p.apiKey, wanted)
      if not r.ok:
        stderr.writeLine "Error! " & r.err
        return 1
      elVoiceId = r.id
    var chars = 0
    for u in units: chars += runeLen(u.text)
    if not confirmTtsCost(chars, toTtsSettings(opts.tts).modelId, tty, opts.autoYes):
      stderr.writeLine "Error! ElevenLabs cost not confirmed; nothing was sent"
      return 1

  let workDir = try: createPrivateTempDir("honeyclip_voiceover_")
                except OSError as e:
                  stderr.writeLine "Error! could not create a temporary directory: " & e.msg
                  return 1
  defer:
    try: removeDir(workDir) except CatchableError: discard
  info "voiceover: backend " & voiceBackendName(p.kind) & ", " & $units.len & " units"

  # WR-07: disk-full / locked-file errors surface as an "Error!" line, not a stack trace.
  try:
    let r = generateNarration(units, format, p, http, opts.tts, elVoiceId, workDir)
    if not r.ok:
      stderr.writeLine "Error! " & r.err
      return 1
    let d = deliverNarration(r.wavPath, r.placements, finalOut, opts.video, opts.mix)
    if not d.ok:
      stderr.writeLine "Error! " & d.err
      return 1
  except CatchableError as e:
    stderr.writeLine "Error! voiceover failed: " & e.msg
    return 1
  info "Voice-over output: " & finalOut
  return 0

proc main*(args: seq[string]) =
  let code = run(args)
  if code != 0: quit(code)
