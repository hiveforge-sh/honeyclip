## Configuration resolution for honeyclip
##
## Reads API keys and service URLs from environment variables first, then falls
## back to a TOML config file at the platform-appropriate path. Secrets are
## never passed through log calls (T-21-02 compliance).

import std/[os, strutils]
import toml_serialization
import log

type
  ApiSection* = object
    geminiKey*: string
    comfyuiUrl*: string

  ElevenlabsSection* = object
    apiKey*: string

  VoiceoverSection* = object
    voice*: string
    elevenlabsVoice*: string
    dataDir*: string
    piper*: string

  HoneyclipConfig* = object
    api*: ApiSection
    elevenlabs*: ElevenlabsSection
    voiceover*: VoiceoverSection

proc configPath*(): string =
  ## Return the platform-appropriate config file path.
  ## On Windows: %APPDATA%/honeyclip/config.toml
  ## On Linux/macOS: $XDG_CONFIG_HOME/honeyclip/config.toml (or ~/.config/honeyclip/config.toml)
  when defined(windows):
    let appData = getEnv("APPDATA")
    if appData == "": return ""
    return appData / "honeyclip" / "config.toml"
  else:
    let xdg = getEnv("XDG_CONFIG_HOME")
    let base = if xdg != "": xdg else: getHomeDir() / ".config"
    return base / "honeyclip" / "config.toml"

proc loadConfig*(pathOverride: string = ""): HoneyclipConfig =
  ## Load config from TOML file. Returns zero-valued config when file is
  ## missing or unparseable. Never logs parsed field values.
  let path = if pathOverride != "": pathOverride else: configPath()
  if path == "" or not fileExists(path):
    return
  try:
    result = Toml.loadFile(path, HoneyclipConfig)
  except CatchableError as e:
    # Never include the full path (reveals home dir / username) in the warning.
    warning "Failed to parse honeyclip config file (config.toml in user config dir): " & e.msg

proc resolveGeminiKey*(pathOverride: string = ""): string =
  ## Return GEMINI_API_KEY from env first, then TOML fallback.
  ## Returns "" when neither source provides a key.
  result = getEnv("GEMINI_API_KEY")
  if result == "":
    result = loadConfig(pathOverride).api.geminiKey

proc resolveComfyUrl*(pathOverride: string = ""): string =
  ## Return ComfyUI URL from HONEYCLIP_COMFYUI_URL env first, then TOML,
  ## defaulting to "http://127.0.0.1:8188" when neither source provides one.
  result = getEnv("HONEYCLIP_COMFYUI_URL")
  if result == "":
    let cfg = loadConfig(pathOverride).api.comfyuiUrl
    result = if cfg != "": cfg else: "http://127.0.0.1:8188"

proc resolveElevenlabsKey*(pathOverride: string = ""): string =
  ## Return ELEVENLABS_API_KEY from env first, then TOML [elevenlabs] apiKey.
  ## Returns "" when neither source provides a key. The value is never logged.
  result = getEnv("ELEVENLABS_API_KEY")
  if result == "":
    try:
      result = loadConfig(pathOverride).elevenlabs.apiKey
    except CatchableError:
      result = ""

proc resolveVoiceoverVoice*(pathOverride: string = ""): string =
  ## [voiceover] voice from config.toml, or "" when unset.
  try:
    result = loadConfig(pathOverride).voiceover.voice
  except CatchableError:
    result = ""

proc resolveElevenlabsVoice*(pathOverride: string = ""): string =
  ## [voiceover] elevenlabsVoice from config.toml, or "" when unset.
  try:
    result = loadConfig(pathOverride).voiceover.elevenlabsVoice
  except CatchableError:
    result = ""

proc resolvePiperOverride*(pathOverride: string = ""): string =
  ## HONEYCLIP_PIPER env first, then [voiceover] piper, else "".
  result = getEnv("HONEYCLIP_PIPER")
  if result == "":
    try:
      result = loadConfig(pathOverride).voiceover.piper
    except CatchableError:
      result = ""

proc resolveVoicesDir*(pathOverride: string = ""): string =
  ## HONEYCLIP_VOICES_DIR env, then [voiceover] dataDir, then the platform
  ## data folder (%LOCALAPPDATA%/honeyclip/voices or $XDG_DATA_HOME/honeyclip/voices).
  result = getEnv("HONEYCLIP_VOICES_DIR")
  if result != "": return
  try:
    result = loadConfig(pathOverride).voiceover.dataDir
  except CatchableError:
    result = ""
  if result != "": return
  when defined(windows):
    let base = getEnv("LOCALAPPDATA")
    result = (if base != "": base else: getHomeDir() / "AppData" / "Local") / "honeyclip" / "voices"
  else:
    let xdg = getEnv("XDG_DATA_HOME")
    let base = if xdg != "": xdg else: getHomeDir() / ".local" / "share"
    result = base / "honeyclip" / "voices"
