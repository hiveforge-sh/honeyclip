import std/[unittest, os, strutils]
import ../../src/config

let tmp = getTempDir() / "honeyclip_t_config_social"
const envs = ["HONEYCLIP_YOUTUBE_CLIENT_ID", "HONEYCLIP_YOUTUBE_CLIENT_SECRET",
  "HONEYCLIP_TIKTOK_CLIENT_KEY", "HONEYCLIP_TIKTOK_CLIENT_SECRET",
  "HONEYCLIP_INSTAGRAM_APP_ID", "HONEYCLIP_INSTAGRAM_APP_SECRET",
  "HONEYCLIP_INSTAGRAM_TOKEN", "HONEYCLIP_POST_DIR", "ELEVENLABS_API_KEY"]

proc writeCfg(name, content: string): string =
  createDir(tmp)
  result = tmp / name
  writeFile(result, content)

proc clearEnv() =
  for e in envs: delEnv(e)

suite "social config":
  setup: clearEnv()
  teardown:
    clearEnv()
    removeDir(tmp)
  test "env beats toml, toml fallback":
    let p = writeCfg("a.toml", "[youtube]\nclientId = \"toml-id\"\nclientSecret = \"toml-sec\"\n")
    putEnv("HONEYCLIP_YOUTUBE_CLIENT_ID", "env-id")
    check resolveSocialClient("youtube", p) == (id: "env-id", secret: "toml-sec")
    delEnv("HONEYCLIP_YOUTUBE_CLIENT_ID")
    check resolveSocialClient("youtube", p) == (id: "toml-id", secret: "toml-sec")
  test "tiktok and instagram keys":
    let p = writeCfg("b.toml", "[tiktok]\nclientKey = \"tk\"\nclientSecret = \"ts\"\n[instagram]\nappId = \"ia\"\nappSecret = \"is\"\n")
    check resolveSocialClient("tiktok", p) == (id: "tk", secret: "ts")
    check resolveSocialClient("instagram", p) == (id: "ia", secret: "is")
    putEnv("HONEYCLIP_TIKTOK_CLIENT_KEY", "envk")
    putEnv("HONEYCLIP_INSTAGRAM_APP_ID", "envi")
    check resolveSocialClient("tiktok", p).id == "envk"
    check resolveSocialClient("instagram", p).id == "envi"
    delEnv("HONEYCLIP_TIKTOK_CLIENT_KEY")
    delEnv("HONEYCLIP_INSTAGRAM_APP_ID")
  test "unknown platform raises":
    expect ValueError: discard resolveSocialClient("myspace")
  test "redirect defaults and overrides":
    let none = writeCfg("c.toml", "")
    check resolveRedirect("youtube", none) == (port: 0, uri: "")
    check resolveRedirect("tiktok", none) == (port: 8976, uri: "")
    let p = writeCfg("d.toml", "[tiktok]\nredirectPort = 9100\nredirectUri = \"http://127.0.0.1:9100/callback/\"\n")
    check resolveRedirect("tiktok", p) == (port: 9100, uri: "http://127.0.0.1:9100/callback/")
  test "token override":
    check resolveTokenOverride("instagram") == ""
    putEnv("HONEYCLIP_INSTAGRAM_TOKEN", "tok")
    check resolveTokenOverride("instagram") == "tok"
    delEnv("HONEYCLIP_INSTAGRAM_TOKEN")
  test "api version and category":
    let none = writeCfg("e.toml", "")
    check resolveInstagramApiVersion(none) == "v23.0"
    check resolveYoutubeCategory(none) == "22"
    let p = writeCfg("f.toml", "[instagram]\napiVersion = \"v25.0\"\n[youtube]\ncategoryId = \"10\"\n")
    check resolveInstagramApiVersion(p) == "v25.0"
    check resolveYoutubeCategory(p) == "10"
  test "tokens path beside config":
    check socialTokensPath() == parentDir(configPath()) / "social-tokens.json"
  test "post dir precedence":
    let p = writeCfg("g.toml", "[post]\ndataDir = \"/from/toml\"\n")
    check resolvePostDataDir(p) == "/from/toml"
    putEnv("HONEYCLIP_POST_DIR", "/from/env")
    check resolvePostDataDir(p) == "/from/env"
    delEnv("HONEYCLIP_POST_DIR")
    let none = writeCfg("h.toml", "")
    check resolvePostDataDir(none).endsWith("honeyclip" / "post")
  test "old config still loads":
    let p = writeCfg("i.toml", "[elevenlabs]\napiKey = \"k\"\n")
    check resolveElevenlabsKey(p) == "k"
    check resolveSocialClient("youtube", p) == (id: "", secret: "")

suite "broken config.toml is an error, not a silent fallback (WR-07)":
  setup: clearEnv()
  teardown:
    clearEnv()
    removeDir(tmp)
  test "post data dir":
    let p = writeCfg("bad1.toml", "[post]\ndataDir = \"C:/mine\"\n[post\n")
    var msg = ""
    try:
      discard resolvePostDataDir(p)
      check false
    except ConfigError as e:
      msg = e.msg
    check msg.startsWith("cannot read config.toml: ")
    check tmp notin msg
    check '\n' notin msg
  test "env HONEYCLIP_POST_DIR still wins without reading the file":
    let p = writeCfg("bad2.toml", "this is = = not toml")
    putEnv("HONEYCLIP_POST_DIR", "/from/env")
    check resolvePostDataDir(p) == "/from/env"
  test "client credentials":
    let p = writeCfg("bad3.toml", "[tiktok\nclientKey = \"x\"\n")
    expect ConfigError:
      discard resolveSocialClient("tiktok", p)
    putEnv("HONEYCLIP_TIKTOK_CLIENT_KEY", "k")
    putEnv("HONEYCLIP_TIKTOK_CLIENT_SECRET", "s")
    check resolveSocialClient("tiktok", p) == (id: "k", secret: "s")
  test "other social settings":
    let p = writeCfg("bad4.toml", "[instagram]\napiVersion = \n")
    expect ConfigError: discard resolveInstagramApiVersion(p)
    expect ConfigError: discard resolveRedirect("tiktok", p)
