## Owner-only token store with named accounts (D-03, D-04).
## Never logs or echoes token material.

import std/[os, osproc, streams, json, strutils, algorithm]
import types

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
  ## tmp is created and hardened BEFORE content lands; previous file kept as .bak.
  let dir = parentDir(path)
  if dir.len > 0: createDir(dir)
  let tmp = path & ".tmp"
  let bak = path & ".bak"
  if fileExists(tmp): removeFile(tmp)
  writeFile(tmp, "")
  if not hardenOwnerOnly(tmp): warnHardenOnce()
  writeFile(tmp, content)
  if fileExists(path):
    copyFile(path, bak)
    if not hardenOwnerOnly(bak): warnHardenOnce()
  moveFile(tmp, path)
  if not hardenOwnerOnly(path): warnHardenOnce()
