## Owner-only token store with named accounts (D-03, D-04).
## Never logs or echoes token material.

import std/[os, osproc, streams, json, algorithm, sysrand, strutils]
import types
import ../config

var hardenWarned = false

proc warnHardenOnce() =
  if not hardenWarned:
    hardenWarned = true
    stderr.writeLine "warning: could not restrict permissions on the token file; " &
      "check that only your account can read it"

proc hardenOwnerOnly*(path: string): bool =
  ## Best effort owner-only permissions. Args array only, never a shell string.
  when defined(windows):
    try:
      let p = startProcess("icacls",
        args = [path, "/inheritance:r", "/grant:r", getEnv("USERNAME") & ":(R,W)"],
        options = {poUsePath, poStdErrToStdOut})
      discard p.outputStream.readAll()
      let code = p.waitForExit()
      p.close()
      result = code == 0
    except CatchableError:
      result = false
  else:
    try:
      setFilePermissions(path, {fpUserRead, fpUserWrite})
      result = true
    except CatchableError:
      result = false

proc writeSecretFileAtomic*(path, content: string) =
  ## tmp is created and hardened BEFORE content lands, then renamed over the
  ## file (the rename protects against torn writes). No backup copy is kept:
  ## a .bak would leave a logged-out account's or a rotated refresh token on
  ## disk (WR-06); a .bak left by older versions is removed.
  let dir = parentDir(path)
  if dir.len > 0: createDir(dir)
  var tag = ""
  for c in urandom(6): tag.add toHex(int(c), 2).toLowerAscii()
  let tmp = path & "." & tag & ".tmp"
  let bak = path & ".bak"
  writeFile(tmp, "")
  if not hardenOwnerOnly(tmp): warnHardenOnce()
  try:
    writeFile(tmp, content)
    moveFile(tmp, path)
  except CatchableError:
    try: removeFile(tmp) except CatchableError: discard
    raise
  if not hardenOwnerOnly(path): warnHardenOnce()
  for old in [bak, path & ".tmp"]:           # leftovers of older versions
    if fileExists(old):
      try: removeFile(old) except CatchableError: discard

# ---------------------------------------------------------------- store

type
  TokenStore* = object
    path*: string
    data: JsonNode

const corruptMsg = "token file is corrupt; run honeyclip post login again"

proc validAccountName*(name: string): bool =
  if name.len < 1 or name.len > 64 or name[0] == '.': return false
  for c in name:
    if c notin {'A'..'Z', 'a'..'z', '0'..'9', '_', '.', '-'}: return false
  true

proc emptyData(): JsonNode =
  %*{"version": 1, "platforms": {}}

proc recToJson(r: TokenRecord): JsonNode =
  %*{"accessToken": r.accessToken, "refreshToken": r.refreshToken,
     "expiresAt": r.expiresAt, "refreshExpiresAt": r.refreshExpiresAt,
     "obtainedAt": r.obtainedAt, "scope": r.scope, "openId": r.openId,
     "igUserId": r.igUserId}

proc strOf(n: JsonNode, k: string): string =
  if n.hasKey(k) and n[k].kind == JString: n[k].getStr() else: ""

proc intOf(n: JsonNode, k: string): int64 =
  if n.hasKey(k) and n[k].kind == JInt: n[k].getBiggestInt() else: 0

proc jsonToRec(n: JsonNode): TokenRecord =
  TokenRecord(accessToken: strOf(n, "accessToken"),
              refreshToken: strOf(n, "refreshToken"),
              expiresAt: intOf(n, "expiresAt"),
              refreshExpiresAt: intOf(n, "refreshExpiresAt"),
              obtainedAt: intOf(n, "obtainedAt"),
              scope: strOf(n, "scope"), openId: strOf(n, "openId"),
              igUserId: strOf(n, "igUserId"))

proc loadTokenStore*(path = ""): TokenStore =
  result.path = if path.len == 0: socialTokensPath() else: path
  if not fileExists(result.path):
    result.data = emptyData()
    return
  var raw: string
  try:
    raw = readFile(result.path)
  except CatchableError:
    raise newException(ValueError, corruptMsg)
  try:
    result.data = parseJson(raw)
  except CatchableError:
    raise newException(ValueError, corruptMsg)
  if result.data.kind != JObject or not result.data.hasKey("platforms") or
     result.data["platforms"].kind != JObject:
    raise newException(ValueError, corruptMsg)

proc saveTokenStore*(s: TokenStore) =
  writeSecretFileAtomic(s.path, pretty(s.data))

proc platNode(s: TokenStore, p: Platform): JsonNode =
  let pl = s.data["platforms"]
  if pl.hasKey($p) and pl[$p].kind == JObject: pl[$p] else: nil

proc putAccount*(s: var TokenStore, p: Platform, name: string, rec: TokenRecord) =
  if not validAccountName(name):
    raise newException(ValueError,
      "invalid account name (use 1-64 letters, digits, '_', '.', '-')")
  if s.data.isNil: s.data = emptyData()
  let pl = s.data["platforms"]
  if not pl.hasKey($p) or pl[$p].kind != JObject:
    pl[$p] = %*{"default": "", "accounts": {}}
  let node = pl[$p]
  if not node.hasKey("accounts") or node["accounts"].kind != JObject:
    node["accounts"] = newJObject()
  let wasEmpty = node["accounts"].len == 0
  node["accounts"][name] = recToJson(rec)
  if wasEmpty or strOf(node, "default").len == 0 or
     not node["accounts"].hasKey(strOf(node, "default")):
    node["default"] = %name

proc getAccount*(s: TokenStore, p: Platform, name = ""):
    tuple[found: bool, name: string, rec: TokenRecord] =
  let node = platNode(s, p)
  if node.isNil or not node.hasKey("accounts"): return
  let want = if name.len == 0: strOf(node, "default") else: name
  if want.len > 0 and node["accounts"].hasKey(want):
    return (true, want, jsonToRec(node["accounts"][want]))

proc removeAccount*(s: var TokenStore, p: Platform, name = ""): bool =
  let node = platNode(s, p)
  if node.isNil or not node.hasKey("accounts"): return false
  let want = if name.len == 0: strOf(node, "default") else: name
  if want.len == 0 or not node["accounts"].hasKey(want): return false
  node["accounts"].delete(want)
  if strOf(node, "default") == want or
     not node["accounts"].hasKey(strOf(node, "default")):
    var names: seq[string]
    for k, _ in node["accounts"]: names.add k
    names.sort()
    node["default"] = %(if names.len > 0: names[0] else: "")
  true

proc listAccounts*(s: TokenStore): seq[tuple[platform: Platform, name: string,
                                             isDefault: bool, expiresAt: int64]] =
  for p in [pYoutube, pTiktok, pInstagram]:
    let node = platNode(s, p)
    if node.isNil or not node.hasKey("accounts"): continue
    var names: seq[string]
    for k, _ in node["accounts"]: names.add k
    names.sort()
    let def = strOf(node, "default")
    for n in names:
      result.add (p, n, n == def, intOf(node["accounts"][n], "expiresAt"))
