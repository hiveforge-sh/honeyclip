## Piper local TTS wrapper: detection, option mapping, pure command builder.
## Piper is an external program (GPL), invoked and never linked or bundled
## (AR-23-01). Script text is delivered on stdin only, never in argv (T-23-01).
import std/[os, osproc, strutils, strformat, math]
import ../analyze/audio_enhance  # findExeOnPath
import ../audio/deepfilter       # pythonExe
import ../config

type
  PiperOpts* = object
    ## -1.0 means "not set": the flag is omitted.
    lengthScale*, noiseScale*, noiseW*: float
    sentenceSilence*: float

const piperInstallHint* =
  "Piper is not installed. Install it with `pip install piper-tts` " &
  "(honeyclip then runs `python -m piper_tts`), or unpack the archived " &
  "standalone release from " &
  "https://github.com/rhasspy/piper/releases/tag/2023.11.14-2 and put " &
  "`piper` on PATH or set HONEYCLIP_PIPER to its path."

proc defaultPiperOpts*(): PiperOpts =
  PiperOpts(lengthScale: -1.0, noiseScale: -1.0, noiseW: -1.0,
            sentenceSilence: 0.2)

proc whichPiper*(): string =
  ## Quoted command prefix, or "". Order: HONEYCLIP_PIPER / [voiceover] piper
  ## (trusted as an explicit choice), `piper` on PATH, `python -m piper_tts`.
  try:
    let o = resolvePiperOverride()
    if o != "":
      return (if fileExists(o): quoteShell(o) else: "")
    let exe = findExeOnPath("piper")
    if exe != "":
      let (_, c1) = execCmdEx(quoteShell(exe) & " --help")
      if c1 == 0:
        return quoteShell(exe)
    let py = pythonExe()
    if py != "":
      let (_, c2) = execCmdEx(quoteShell(py) & " -m piper_tts --help")
      if c2 == 0:
        return quoteShell(py) & " -m piper_tts"
  except CatchableError:
    discard
  return ""

proc isPiperAvailable*(): bool =
  try: whichPiper() != ""
  except CatchableError: false

proc speedToLengthScale*(speed: float): float =
  round(1.0 / speed, 3)

proc validatePiperOpts*(speed, lengthScale, noiseScale, noiseW: float): string =
  ## "" when ok, else a usage message.
  if speed < 0.5 or speed > 2.0:
    return "--speed must be between 0.5 and 2.0 for the local (Piper) backend"
  if lengthScale != -1.0 and (lengthScale < 0.25 or lengthScale > 4.0):
    return "--length-scale must be between 0.25 and 4.0"
  if noiseScale != -1.0 and (noiseScale < 0.0 or noiseScale > 2.0):
    return "--noise-scale must be between 0.0 and 2.0"
  if noiseW != -1.0 and (noiseW < 0.0 or noiseW > 2.0):
    return "--noise-w must be between 0.0 and 2.0"
  if speed != 1.0 and lengthScale != -1.0:
    return "--speed and --length-scale both set the speaking rate; use one"
  return ""

proc buildPiperCmd*(prefix, model, outWav: string; opts: PiperOpts): string =
  ## Pure; uses only the underscore flag spellings both Piper flavors accept.
  result = prefix & " -m " & quoteShell(model) & " -f " & quoteShell(outWav)
  if opts.lengthScale >= 0: result &= &" --length_scale {opts.lengthScale:.3f}"
  if opts.noiseScale >= 0: result &= &" --noise_scale {opts.noiseScale:.3f}"
  if opts.noiseW >= 0: result &= &" --noise_w {opts.noiseW:.3f}"
  if opts.sentenceSilence > 0:
    result &= &" --sentence_silence {opts.sentenceSilence:.3f}"

proc runPiper*(prefix, model, outWav, text: string; opts: PiperOpts
              ): tuple[ok: bool, err: string] =
  ## Synthesise one unit. Text goes to Piper on stdin only (T-23-01).
  if prefix == "":
    return (false, piperInstallHint)
  # The new Piper CLI treats each stdin line as its own utterance.
  let line = text.replace("\r\n", " ").replace("\r", " ").replace("\n", " ").strip()
  try:
    putEnv("PYTHONUTF8", "1")
    createDir(outWav.parentDir)
    let (output, code) = execCmdEx(buildPiperCmd(prefix, model, outWav, opts),
                                   input = line & "\n")
    if code != 0:
      let tail = if output.len > 600: output[output.len - 600 .. ^1] else: output
      return (false, "Piper failed (exit " & $code & "): " & tail.strip())
    if not fileExists(outWav) or getFileSize(outWav) == 0:
      return (false, "Piper finished but wrote no audio to " & outWav)
    return (true, "")
  except CatchableError as e:
    return (false, "Piper could not run: " & e.msg)
