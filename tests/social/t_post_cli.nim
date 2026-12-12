import std/[unittest, strutils, os, times]
import cmds/post
import social/[types, tokens, auth]
import http_client

suite "post parseArgs":
  test "upload":
    let (c, code) = parseArgs(@["clip.mp4", "--to", "youtube,tiktok"])
    check code == 0
    check c.verb == pvPost
    check c.clip == "clip.mp4"
    check c.platforms == @[pYoutube, pTiktok]

  test "usage errors exit 2":
    check parseArgs(@["clip.mp4"]).code == 2
    check parseArgs(@["clip.mp4", "--to", "myspace"]).code == 2
    check parseArgs(@["clip.mp4", "--to", "youtube", "--privacy", "friends"]).code == 2
    check parseArgs(@["clip.mp4", "--to", "youtube", "--clip-index", "0"]).code == 2
    check parseArgs(@["clip.mp4", "--to", "youtube", "--clip-index", "nan"]).code == 2
    check parseArgs(@["clip.mp4", "--to", "youtube", "--account", "../x"]).code == 2
    check parseArgs(@["clip.mp4", "--to", "youtube", "--title"]).code == 2
    check parseArgs(@["clip.mp4", "--to", "youtube", "--bogus"]).code == 2
    check parseArgs(@[]).code == 2

  test "metadata flags":
    let (c, code) = parseArgs(@["c.mp4", "--to", "youtube", "--tags", "a, b,,c",
      "--title", "X", "--description", "D", "--at", "2026-12-25 18:30",
      "--privacy", "Public", "--clip-index", "3", "--dry-run", "--yes", "--force"])
    check code == 0
    check c.cli.tags == @["a", "b", "c"]
    check c.cli.tagsSet and c.cli.titleSet and c.cli.descriptionSet
    check c.cli.title == "X"
    check c.at == "2026-12-25 18:30"
    check c.cli.privacy == "public"
    check c.clipIndex == 3
    check c.dryRun and c.yes and c.force

  test "login / logout":
    var (c, code) = parseArgs(@["login", "tiktok", "--account", "brand", "--no-browser"])
    check code == 0
    check c.verb == pvLogin and c.platform == pTiktok
    check c.account == "brand" and c.noBrowser
    check parseArgs(@["login"]).code == 2
    (c, code) = parseArgs(@["login", "--paste", "youtube"])
    check code == 0 and c.paste and c.platform == pYoutube
    (c, code) = parseArgs(@["logout", "instagram"])
    check code == 0 and c.verb == pvLogout

  test "accounts, list, queue":
    check parseArgs(@["accounts"]).cmd.verb == pvAccounts
    check parseArgs(@["list"]).cmd.verb == pvList
    check parseArgs(@["queue", "run"]).cmd.verb == pvQueueRun
    let (c, code) = parseArgs(@["queue", "cancel", "ab12cd34"])
    check code == 0 and c.verb == pvQueueCancel and c.queueId == "ab12cd34"
    check parseArgs(@["queue"]).code == 2
    check parseArgs(@["queue", "nope"]).code == 2
    check parseArgs(@["queue", "cancel"]).code == 2

  test "help":
    let (c, code) = parseArgs(@["clip.mp4", "--help"])
    check code == 0 and c.helpShown

  test "help text mentions every flag and verb":
    for w in ["--to", "--account", "--template", "--title", "--description",
              "--tags", "--privacy", "--at", "--dry-run", "--yes", "--force",
              "--clips-json", "--clip-index", "--chapters-json",
              "--video-title", "--no-browser", "--paste", "login", "logout",
              "accounts", "list", "queue run", "queue cancel"]:
      check w in helpText
  test "help text uses the real placeholder syntax (WR-08)":
    for w in ["${HOOK}", "${TRANSCRIPT}", "${CHAPTER}", "${VIDEO_TITLE}"]:
      check w in helpText
    for bad in ["{hook}", "{transcript}", "{chapter}", "{video_title}"]:
      check ("(for " & bad) notin helpText and ("the " & bad) notin helpText

suite "friendlyError":
  test "openssl dll":
    for m in ["could not load: (libssl-3-x64|libssl-1_1-x64).dll",
              "could not load: libcrypto-3-x64.dll"]:
      let r = friendlyError(m)
      check r.startsWith("OpenSSL runtime not found")
      check "libssl-3-x64.dll" in r
      check "Social posting > Requirements" in r
      check '\n' notin r
  test "openssl message names only the OpenSSL 3 pair":
    let r = friendlyError("could not load: libssl-3-x64.dll")
    check "1_1" notin r
    when defined(windows):
      check "libcrypto-3-x64.dll" in r
  test "missing CA bundle maps to cacert.pem hint":
    let r = friendlyError("No SSL/TLS CA certificates found.")
    check r.startsWith("CA certificate bundle not found")
    check "Social posting > Requirements" in r
    when defined(windows):
      check "cacert.pem" in r
  test "no ssl":
    let r = friendlyError("SSL support is not available. Cannot connect over SSL. Compile with -d:ssl to enable.")
    check "no SSL support" in r
  test "passthrough":
    check friendlyError("boom") == "boom"
    check '\n' notin friendlyError("a\nb")

suite "runLogout (WR-04)":
  proc storeWithAccount(name: string): string =
    result = getTempDir() / ("honeyclip_t_logout_" & name) / "social-tokens.json"
    removeDir(parentDir(result))
    createDir(parentDir(result))
    var s = loadTokenStore(result)
    putAccount(s, pYoutube, "main", TokenRecord(accessToken: "AT-LOGOUT",
                                                refreshToken: "RT-LOGOUT"))
    saveTokenStore(s)

  test "removes the account under the token lock":
    let path = storeWithAccount("ok")
    let m = newMockHttpClient()
    m.register("POST", "revoke", 200, "")
    let (c, _) = parseArgs(@["logout", "youtube"])
    check runLogout(m, c, path) == 0
    check not getAccount(loadTokenStore(path), pYoutube).found
    check not dirExists(tokenLockPath(path))

  test "refuses to write while another process holds the token lock":
    let path = storeWithAccount("busy")
    let m = newMockHttpClient()
    m.register("POST", "revoke", 200, "")
    createDir(tokenLockPath(path))
    writeFile(tokenLockPath(path) / "owner",
              $(getTime().toUnix) & " " & $getCurrentProcessId() & " other")
    putEnv("HONEYCLIP_RETRY_SCALE", "0")
    let (c, _) = parseArgs(@["logout", "youtube"])
    expect IOError:
      discard runLogout(m, c, path)
    delEnv("HONEYCLIP_RETRY_SCALE")
    removeDir(tokenLockPath(path))
    check getAccount(loadTokenStore(path), pYoutube).found

suite "logout leaves no secrets behind (WR-06)":
  test "no file in the config folder still holds the removed tokens":
    let path = getTempDir() / "honeyclip_t_logout_bak" / "social-tokens.json"
    removeDir(parentDir(path))
    createDir(parentDir(path))
    var s = loadTokenStore(path)
    putAccount(s, pTiktok, "main", TokenRecord(accessToken: "AT-GONE-1",
                                               refreshToken: "RT-GONE-1"))
    saveTokenStore(s)
    putAccount(s, pYoutube, "keep", TokenRecord(accessToken: "AT-KEEP"))
    saveTokenStore(s)                          # a second save used to leave a .bak
    let m = newMockHttpClient()
    m.register("POST", "revoke", 500, "")      # revoke fails: token still valid
    let (c, _) = parseArgs(@["logout", "tiktok"])
    check runLogout(m, c, path) == 0
    for k, f in walkDir(parentDir(path)):
      if fileExists(f):
        let body = readFile(f)
        check "RT-GONE-1" notin body
        check "AT-GONE-1" notin body
    check getAccount(loadTokenStore(path), pYoutube, "keep").found
