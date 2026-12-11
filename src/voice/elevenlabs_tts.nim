## ElevenLabs text-to-speech backend: URL/body builders, per-character cost
## gate, synthesis to raw pcm_24000, voice listing and name resolution.
## T-22-02: the API key is only sent as the xi-api-key header; never logged.
import std/[json, strutils, strformat, uri, os]
import ../http_client
import ../audio/elevenlabs
import ../log

const
  defaultTtsModel* = "eleven_multilingual_v2"
  ttsOutputFormat* = "pcm_24000"
  maxVoicePages = 50

type
  TtsSettings* = object
    modelId*: string
    stability*, similarityBoost*, style*, speed*: float
    speakerBoost*: bool
  ElevenVoice* = object
    id*, name*: string

proc defaultTtsSettings*(): TtsSettings =
  TtsSettings(modelId: defaultTtsModel, stability: 0.5, similarityBoost: 0.75,
              style: 0.0, speed: 1.0, speakerBoost: true)

proc isElevenlabsVoiceId*(s: string): bool =
  if s.len < 16 or s.len > 40: return false
  for c in s:
    if c notin {'a'..'z', 'A'..'Z', '0'..'9'}: return false
  true

proc ttsUrl*(voiceId: string): string =
  if not isElevenlabsVoiceId(voiceId):
    raise newException(ValueError, "invalid ElevenLabs voice id")
  elevenlabsBaseUrl() & "/text-to-speech/" & voiceId & "?output_format=" & ttsOutputFormat

proc voicesUrl*(pageToken = ""): string =
  var root = elevenlabsBaseUrl()
  if root.endsWith("/v1"): root = root[0 ..< root.len - 3]
  result = root & "/v2/voices?page_size=100"
  if pageToken != "":
    result &= "&next_page_token=" & encodeUrl(pageToken, usePlus = false)

proc buildTtsBody*(text: string; s: TtsSettings): string =
  $(%*{
    "text": text,
    "model_id": s.modelId,
    "voice_settings": {
      "stability": s.stability,
      "similarity_boost": s.similarityBoost,
      "style": s.style,
      "speed": s.speed,
      "use_speaker_boost": s.speakerBoost
    }
  })

proc ttsPricePerChar*(modelId: string): float =
  let m = modelId.toLowerAscii
  if m in ["eleven_multilingual_v2", "eleven_v3"]: 0.00008
  elif m.startsWith("eleven_flash") or m.startsWith("eleven_turbo"): 0.00004
  else: 0.0

proc estimateTtsCost*(chars: int; modelId: string): float =
  chars.float * ttsPricePerChar(modelId)

proc confirmTtsCost*(chars: int; modelId: string; isTty, autoYes: bool;
                     readLineFn: proc(): string = nil): bool =
  ## autoYes -> true; <= $1 -> true; non-TTY above $1 -> false; else prompt.
  ## An unknown estimate is never auto-approved.
  if autoYes: return true
  if chars <= 0 or ttsPricePerChar(modelId) == 0.0:
    if not isTty:
      warning "Cannot estimate the ElevenLabs text-to-speech cost for model " &
        modelId & "; pass --yes to continue"
      return false
    echo "ElevenLabs text-to-speech: cost unknown for this request. Continue? [y/N]"
    return readAnswer(readLineFn).strip.toLowerAscii in ["y", "yes"]
  let cost = estimateTtsCost(chars, modelId)
  if cost <= 1.0 + 1e-9: return true
  if not isTty:
    warning &"ElevenLabs would cost ~${cost:.2f} (list price) for {chars} characters; refusing without --yes on non-TTY"
    return false
  echo &"ElevenLabs text-to-speech: {chars} characters, ~${cost:.2f} USD (list price). Continue? [y/N]"
  return readAnswer(readLineFn).strip.toLowerAscii in ["y", "yes"]

proc validateTtsSettings*(speed, stability, style: float): string =
  ## -1 = unset for stability/style. Returns "" when valid.
  if speed < 0.7 or speed > 1.2:
    return "--speed must be between 0.7 and 1.2 for the elevenlabs backend"
  if stability != -1.0 and (stability < 0.0 or stability > 1.0):
    return "--stability must be between 0.0 and 1.0"
  if style != -1.0 and (style < 0.0 or style > 1.0):
    return "--style must be between 0.0 and 1.0"
  ""

const missingKeyMsg = "ElevenLabs requires ELEVENLABS_API_KEY env var or config.toml [elevenlabs] apiKey"

proc elevenlabsTts*(http: HttpClientLike; apiKey, voiceId, text, outRaw: string;
                    s: TtsSettings): tuple[ok: bool, err: string] =
  if apiKey == "": return (false, missingKeyMsg)
  if text.strip == "": return (false, "nothing to synthesize")
  try:
    let (code, body) = http.post(ttsUrl(voiceId), buildTtsBody(text, s),
                                 "application/json",
                                 [(key: "xi-api-key", val: apiKey)])
    if code notin 200 .. 299:
      return (false, &"ElevenLabs returned HTTP {code}")
    if body.len == 0:
      return (false, "ElevenLabs returned no audio")
    writeFile(outRaw & ".tmp", body)
    moveFile(outRaw & ".tmp", outRaw)
    return (true, "")
  except CatchableError as e:
    return (false, e.msg)

proc listElevenlabsVoices*(http: HttpClientLike; apiKey: string
                          ): tuple[ok: bool, voices: seq[ElevenVoice], err: string] =
  if apiKey == "": return (false, @[], missingKeyMsg)
  try:
    var token = ""
    for _ in 1 .. maxVoicePages:
      let (code, body) = http.get(voicesUrl(token),
                                  [(key: "xi-api-key", val: apiKey)])
      if code notin 200 .. 299:
        return (false, @[], &"ElevenLabs returned HTTP {code}")
      let j = parseJson(body)
      if j.hasKey("voices") and j["voices"].kind == JArray:
        for v in j["voices"]:
          result.voices.add ElevenVoice(id: v{"voice_id"}.getStr, name: v{"name"}.getStr)
      let more = j{"has_more"}.getBool(false)
      token = j{"next_page_token"}.getStr
      if not more or token == "": break
    result.ok = true
  except CatchableError as e:
    return (false, @[], e.msg)

proc resolveElevenlabsVoiceId*(http: HttpClientLike; apiKey, nameOrId: string
                              ): tuple[ok: bool, id: string, name: string, err: string] =
  let l = listElevenlabsVoices(http, apiKey)
  if l.ok:
    for v in l.voices:
      if v.id == nameOrId: return (true, v.id, v.name, "")
    let low = nameOrId.toLowerAscii
    for v in l.voices:
      if v.name.toLowerAscii == low: return (true, v.id, v.name, "")
    var names: seq[string]
    for v in l.voices:
      if names.len < 10: names.add v.name
    return (false, "", "", "ElevenLabs voice not found: " & nameOrId &
            ". Available: " & names.join(", "))
  if isElevenlabsVoiceId(nameOrId): return (true, nameOrId, nameOrId, "")
  (false, "", "", "could not list ElevenLabs voices (" & l.err & ") and '" &
   nameOrId & "' is not a voice ID")
