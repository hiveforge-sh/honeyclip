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

  test "atomic write keeps bak":
    let p = tdir / "s.json"
    writeSecretFileAtomic(p, "one")
    check readFile(p) == "one"
    writeSecretFileAtomic(p, "two")
    check readFile(p) == "two"
    check readFile(p & ".bak") == "one"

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
