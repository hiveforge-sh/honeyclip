import std/[unittest, os, osproc, streams, strutils]
import ../../src/social/types
import ../../src/social/tokens

let tdir = getTempDir() / "hc_tokens_test"

suite "secret file":
  setup:
    removeDir(tdir)
    createDir(tdir)
  teardown:
    removeDir(tdir)

  test "atomic write keeps no backup of old secrets (WR-06)":
    let p = tdir / "s.json"
    writeSecretFileAtomic(p, "one")
    check readFile(p) == "one"
    writeSecretFileAtomic(p, "two")
    check readFile(p) == "two"
    check not fileExists(p & ".bak")
    for k, f in walkDir(tdir):
      check not f.endsWith(".tmp")

  test "a .bak left by an older version is removed":
    let p = tdir / "s.json"
    writeFile(p & ".bak", "OLD-REFRESH-TOKEN")
    writeSecretFileAtomic(p, "new")
    check not fileExists(p & ".bak")

  test "stale tmp replaced":
    let p = tdir / "s.json"
    writeFile(p & ".tmp", "stale-garbage-long-content")
    writeSecretFileAtomic(p, "x")
    check readFile(p) == "x"
    check not fileExists(p & ".tmp")

  when not defined(windows):
    test "posix mode 0600":
      let p = tdir / "s.json"
      writeSecretFileAtomic(p, "x")
      check getFilePermissions(p) == {fpUserRead, fpUserWrite}
  else:
    test "windows icacls owner only":
      if findExe("icacls").len == 0:
        skip()
      else:
        let p = tdir / "s.json"
        writeFile(p, "x")
        check hardenOwnerOnly(p)
        let pr = startProcess("icacls", args = [p], options = {poUsePath, poStdErrToStdOut})
        let outp = pr.outputStream.readAll()
        discard pr.waitForExit()
        pr.close()
        check getEnv("USERNAME").toLowerAscii() in outp.toLowerAscii()
        check "Everyone" notin outp
        check "BUILTIN\\Users" notin outp

proc rec(a, r: string, exp: int64 = 100): TokenRecord =
  TokenRecord(accessToken: a, refreshToken: r, expiresAt: exp, refreshExpiresAt: 200,
              obtainedAt: 50, scope: "sc", openId: "oid", igUserId: "ig")

suite "token store":
  setup:
    removeDir(tdir)
    createDir(tdir)
  teardown:
    removeDir(tdir)

  test "missing file empty, round trip":
    let p = tdir / "social-tokens.json"
    var s = loadTokenStore(p)
    check listAccounts(s).len == 0
    putAccount(s, pYoutube, "main", rec("ACC1", "REF1"))
    saveTokenStore(s)
    let s2 = loadTokenStore(p)
    let g = getAccount(s2, pYoutube)
    check g.found and g.name == "main"
    check g.rec == rec("ACC1", "REF1")

  test "defaults, replace, get":
    var s = loadTokenStore(tdir / "t.json")
    putAccount(s, pYoutube, "main", rec("a", "b"))
    putAccount(s, pYoutube, "second", rec("c", "d"))
    check getAccount(s, pYoutube).name == "main"
    check getAccount(s, pYoutube, "second").rec.accessToken == "c"
    check not getAccount(s, pYoutube, "nope").found
    putAccount(s, pYoutube, "main", rec("new", "b"))
    check getAccount(s, pYoutube).rec.accessToken == "new"
    check not getAccount(s, pTiktok).found

  test "remove promotes":
    var s = loadTokenStore(tdir / "t.json")
    putAccount(s, pYoutube, "main", rec("a", "b"))
    putAccount(s, pYoutube, "zed", rec("c", "d"))
    putAccount(s, pYoutube, "alpha", rec("e", "f"))
    check removeAccount(s, pYoutube, "main")
    check getAccount(s, pYoutube).name == "alpha"
    check removeAccount(s, pYoutube)
    check getAccount(s, pYoutube).name == "zed"
    check removeAccount(s, pYoutube)
    check not getAccount(s, pYoutube).found
    check not removeAccount(s, pYoutube)

  test "listAccounts hides tokens":
    var s = loadTokenStore(tdir / "t.json")
    putAccount(s, pTiktok, "main", rec("SECRETACCESS", "SECRETREFRESH", 999))
    let l = listAccounts(s)
    check l.len == 1 and l[0].isDefault and l[0].expiresAt == 999
    check "SECRETACCESS" notin $l and "SECRETREFRESH" notin $l

  test "validAccountName":
    check validAccountName("main") and validAccountName("brand_2") and validAccountName("a.b-c")
    check not validAccountName("") and not validAccountName("../x")
    check not validAccountName("a b") and not validAccountName("a".repeat(65))
    var s = loadTokenStore(tdir / "t.json")
    expect ValueError: putAccount(s, pYoutube, "../x", rec("a", "b"))

  test "corrupt file":
    let p = tdir / "t.json"
    writeFile(p, "{not json SECRETBODY")
    try:
      discard loadTokenStore(p)
      check false
    except ValueError as e:
      check e.msg == "token file is corrupt; run honeyclip post login again"
