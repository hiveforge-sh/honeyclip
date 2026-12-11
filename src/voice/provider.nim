## VoiceProvider variant, backend selection (D-06), per-backend knob
## validation (D-16) and the single synthesizeUnit dispatch.
import std/[strutils, os]
from ../audio/provider import alwaysWarn
import ../audio/elevenlabs
import ../http_client
import ./[piper, paths, elevenlabs_tts]

type
  VoiceProviderKind* = enum vpLocal, vpElevenlabs
  VoiceProvider* = object
    fromAuto*: bool  ## chosen by --backend=auto
    case kind*: VoiceProviderKind
    of vpLocal:
      piperCmd*, modelPath*, voiceName*: string
    of vpElevenlabs:
      apiKey*: string
  TtsOptions* = object
    ## -1.0 / "" = not given.
    speed*: float
    lengthScale*, noiseScale*, noiseW*, stability*, style*: float
    model*: string

proc defaultTtsOptions*(): TtsOptions =
  TtsOptions(speed: 1.0, lengthScale: -1.0, noiseScale: -1.0, noiseW: -1.0,
             stability: -1.0, style: -1.0, model: "")

proc voiceBackendName*(k: VoiceProviderKind): string =
  case k
  of vpLocal: "local (Piper)"
  of vpElevenlabs: "elevenlabs"

proc resolveVoiceProvider*(forceBackend, apiKey, piperCmd, voiceName,
                           voicesDir: string;
                           voiceInstalled: bool): VoiceProvider =
  ## Core logic with Piper/voice availability injected (deterministic tests).
  let missingVoiceMsg = "Piper voice '" & voiceName &
    "' is not installed. Run: honeyclip voiceover --download-voice " & voiceName
  let keyMsg = "set ELEVENLABS_API_KEY or [elevenlabs] apiKey in config.toml"
  case forceBackend.toLowerAscii
  of "local":
    if not isSafeVoiceName(voiceName):
      raise newException(ValueError, "invalid voice name: " & voiceName)
    if piperCmd == "":
      raise newException(ValueError,
        "Backend 'local' requires Piper. " & piperInstallHint)
    if not voiceInstalled:
      raise newException(ValueError, missingVoiceMsg)
    return VoiceProvider(kind: vpLocal, piperCmd: piperCmd,
      modelPath: voiceFiles(voicesDir, voiceName).onnx, voiceName: voiceName)
  of "elevenlabs":
    if apiKey == "":
      raise newException(ValueError,
        "Backend 'elevenlabs' requires an API key: " & keyMsg)
    return VoiceProvider(kind: vpElevenlabs, apiKey: apiKey)
  of "auto", "":
    let safe = isSafeVoiceName(voiceName)
    if piperCmd != "" and voiceInstalled and safe:
      return VoiceProvider(kind: vpLocal, fromAuto: true, piperCmd: piperCmd,
        modelPath: voiceFiles(voicesDir, voiceName).onnx, voiceName: voiceName)
    let why = if piperCmd == "": "Piper not installed" else: missingVoiceMsg
    if apiKey != "":
      alwaysWarn "--backend=auto: the local engine is not usable (" & why &
        "), so your script text will be uploaded to ElevenLabs (" &
        elevenlabsBaseUrl() & ") for synthesis"
      return VoiceProvider(kind: vpElevenlabs, apiKey: apiKey, fromAuto: true)
    raise newException(ValueError,
      "No text-to-speech backend is available. Local: " &
      (if piperCmd == "":
         piperInstallHint & " Then run honeyclip voiceover --download-voice " &
           voiceName & "."
       else: missingVoiceMsg) &
      " Cloud: " & keyMsg & " (ElevenLabs, paid).")
  else:
    raise newException(ValueError, "Unknown --backend: " & forceBackend &
      " (expected auto, local or elevenlabs)")

proc resolveVoiceProvider*(forceBackend, apiKey, voiceName,
                           voicesDir: string): VoiceProvider =
  ## Detects Piper lazily (only when the backend may need it).
  let needsPiper = forceBackend.toLowerAscii in ["local", "auto", ""]
  let cmd = if needsPiper: whichPiper() else: ""
  let installed = needsPiper and isVoiceInstalled(voicesDir, voiceName)
  resolveVoiceProvider(forceBackend, apiKey, cmd, voiceName, voicesDir,
                       installed)

proc validateKnobs*(kind: VoiceProviderKind; o: TtsOptions): string =
  ## "" = ok. Reports the first problem found.
  case kind
  of vpLocal:
    if o.stability != -1.0:
      return "--stability applies only to --backend=elevenlabs; the active backend is local (Piper)"
    if o.style != -1.0:
      return "--style applies only to --backend=elevenlabs; the active backend is local (Piper)"
    if o.model != "":
      return "--model applies only to --backend=elevenlabs; the active backend is local (Piper)"
    return validatePiperOpts(o.speed, o.lengthScale, o.noiseScale, o.noiseW)
  of vpElevenlabs:
    if o.lengthScale != -1.0:
      return "--length-scale applies only to --backend=local (Piper); the active backend is elevenlabs"
    if o.noiseScale != -1.0:
      return "--noise-scale applies only to --backend=local (Piper); the active backend is elevenlabs"
    if o.noiseW != -1.0:
      return "--noise-w applies only to --backend=local (Piper); the active backend is elevenlabs"
    for c in o.model:
      if c notin {'A'..'Z', 'a'..'z', '0'..'9', '_'}:
        return "--model must be an ElevenLabs model id such as eleven_multilingual_v2"
    return validateTtsSettings(o.speed, o.stability, o.style)

proc maxUnitChars*(kind: VoiceProviderKind): int =
  case kind
  of vpLocal: 500
  of vpElevenlabs: 4000

proc toPiperOpts*(o: TtsOptions): PiperOpts =
  let ls =
    if o.lengthScale >= 0: o.lengthScale
    elif abs(o.speed - 1.0) > 1e-9: speedToLengthScale(o.speed)
    else: -1.0
  PiperOpts(lengthScale: ls, noiseScale: o.noiseScale, noiseW: o.noiseW,
            sentenceSilence: 0.2)

proc toTtsSettings*(o: TtsOptions): TtsSettings =
  TtsSettings(
    modelId: (if o.model != "": o.model else: defaultTtsModel),
    stability: (if o.stability >= 0: o.stability else: 0.5),
    similarityBoost: 0.75,
    style: (if o.style >= 0: o.style else: 0.0),
    speed: o.speed, speakerBoost: true)

proc synthesizeUnit*(p: VoiceProvider; http: HttpClientLike;
                     text, outBase: string; o: TtsOptions;
                     elVoiceId: string
                    ): tuple[ok: bool, path: string, isRaw: bool, err: string] =
  case p.kind
  of vpLocal:
    let path = outBase & ".wav"
    let r = runPiper(p.piperCmd, p.modelPath, path, text, toPiperOpts(o))
    return (r.ok, path, false, r.err)
  of vpElevenlabs:
    let path = outBase & ".raw"
    let r = elevenlabsTts(http, p.apiKey, elVoiceId, text, path,
                          toTtsSettings(o))
    return (r.ok, path, true, r.err)
