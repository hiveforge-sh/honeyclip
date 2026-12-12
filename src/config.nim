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

  YoutubeSection* = object
    clientId*, clientSecret*, categoryId*: string
    redirectPort*: int

  TiktokSection* = object
    clientKey*, clientSecret*, redirectUri*: string
    redirectPort*: int

  InstagramSection* = object
    appId*, appSecret*, redirectUri*, apiVersion*: string
    redirectPort*: int

  PostSettingsSection* = object
    dataDir*: string

  HoneyclipConfig* = object
    api*: ApiSection
    elevenlabs*: ElevenlabsSection
    voiceover*: VoiceoverSection
    youtube*: YoutubeSection
    tiktok*: TiktokSection
    instagram*: InstagramSection
    post*: PostSettingsSection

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

type ConfigError* = object of ValueError
  ## config.toml exists but cannot be parsed.

proc loadConfigStrict*(pathOverride: string = ""): HoneyclipConfig =
  ## Like loadConfig, but a config.toml that exists and cannot be parsed raises
  ## ConfigError ("cannot read config.toml: <reason>") instead of being
  ## silently replaced by defaults. Used by the social-posting settings, where
  ## a silent fallback would move the post log and queue and turn off dedupe.
  let path = if pathOverride != "": pathOverride else: configPath()
  if path == "" or not fileExists(path):
    return
  try:
    result = Toml.loadFile(path, HoneyclipConfig)
  except CatchableError as e:
    # Never include the full path (reveals home dir / username).
    var reason = e.msg.replace(path, "config.toml").replace("\r\n", " ").replace('\n', ' ')
    if reason.len > 300: reason = reason[0 ..< 300] & "..."
    raise newException(ConfigError, "cannot read config.toml: " & reason)

proc safeConfig(pathOverride: string): HoneyclipConfig =
  loadConfigStrict(pathOverride)

proc resolveSocialClient*(platform: string, pathOverride: string = ""): tuple[id, secret: string] =
  ## Client id/secret: env first (per field), then config.toml. Never logged.
  ## config.toml is only read when a field is missing from the environment;
  ## a broken config.toml then raises ConfigError.
  case platform.toLowerAscii()
  of "youtube":
    result.id = getEnv("HONEYCLIP_YOUTUBE_CLIENT_ID")
    result.secret = getEnv("HONEYCLIP_YOUTUBE_CLIENT_SECRET")
    if result.id == "" or result.secret == "":
      let cfg = safeConfig(pathOverride)
      if result.id == "": result.id = cfg.youtube.clientId
      if result.secret == "": result.secret = cfg.youtube.clientSecret
  of "tiktok":
    result.id = getEnv("HONEYCLIP_TIKTOK_CLIENT_KEY")
    result.secret = getEnv("HONEYCLIP_TIKTOK_CLIENT_SECRET")
    if result.id == "" or result.secret == "":
      let cfg = safeConfig(pathOverride)
      if result.id == "": result.id = cfg.tiktok.clientKey
      if result.secret == "": result.secret = cfg.tiktok.clientSecret
  of "instagram":
    result.id = getEnv("HONEYCLIP_INSTAGRAM_APP_ID")
    result.secret = getEnv("HONEYCLIP_INSTAGRAM_APP_SECRET")
    if result.id == "" or result.secret == "":
      let cfg = safeConfig(pathOverride)
      if result.id == "": result.id = cfg.instagram.appId
      if result.secret == "": result.secret = cfg.instagram.appSecret
  else:
    raise newException(ValueError, "unknown platform '" & platform &
      "' (expected: youtube, tiktok, instagram)")

proc resolveRedirect*(platform: string, pathOverride: string = ""): tuple[port: int, uri: string] =
  ## Loopback redirect settings. YouTube may use a random port (0); TikTok and
  ## Instagram redirect URIs must be pre-registered so default to 8976.
  let cfg = safeConfig(pathOverride)
  case platform.toLowerAscii()
  of "youtube":
    result = (cfg.youtube.redirectPort, "")
  of "tiktok":
    result = ((if cfg.tiktok.redirectPort != 0: cfg.tiktok.redirectPort else: 8976),
              cfg.tiktok.redirectUri)
  of "instagram":
    result = ((if cfg.instagram.redirectPort != 0: cfg.instagram.redirectPort else: 8976),
              cfg.instagram.redirectUri)
  else:
    raise newException(ValueError, "unknown platform '" & platform &
      "' (expected: youtube, tiktok, instagram)")

proc resolveTokenOverride*(platform: string): string =
  ## HONEYCLIP_<PLATFORM>_TOKEN access-token override, or "".
  case platform.toLowerAscii()
  of "youtube": getEnv("HONEYCLIP_YOUTUBE_TOKEN")
  of "tiktok": getEnv("HONEYCLIP_TIKTOK_TOKEN")
  of "instagram": getEnv("HONEYCLIP_INSTAGRAM_TOKEN")
  else: ""

proc resolveInstagramApiVersion*(pathOverride: string = ""): string =
  result = safeConfig(pathOverride).instagram.apiVersion
  if result == "": result = "v23.0"

proc resolveYoutubeCategory*(pathOverride: string = ""): string =
  result = safeConfig(pathOverride).youtube.categoryId
  if result == "": result = "22"

proc socialTokensPath*(): string =
  ## social-tokens.json beside config.toml; "" when the config path is unknown.
  let cp = configPath()
  if cp == "": return ""
  result = parentDir(cp) / "social-tokens.json"

proc resolvePostDataDir*(pathOverride: string = ""): string =
  ## HONEYCLIP_POST_DIR env, then [post] dataDir, then platform data folder + honeyclip/post.
  result = getEnv("HONEYCLIP_POST_DIR")
  if result != "": return
  result = safeConfig(pathOverride).post.dataDir
  if result != "": return
  when defined(windows):
    let base = getEnv("LOCALAPPDATA")
    result = (if base != "": base else: getHomeDir() / "AppData" / "Local") / "honeyclip" / "post"
  else:
    let xdg = getEnv("XDG_DATA_HOME")
    let base = if xdg != "": xdg else: getHomeDir() / ".local" / "share"
    result = base / "honeyclip" / "post"
