## Where engagement data (`honeyclip engage` output) lives for an input.
##
## The file is written beside the input (D-22) and named after the FULL file
## name, so `talk.mp4` and `talk.mov` in one folder get `talk.mp4.engage.json`
## and `talk.mov.engage.json` and can never share or race on one file (CR-02).
##
## Older versions wrote `<stem>.engage.json`. Readers still accept that name,
## but only when no other video in the folder has the same stem, because then
## it cannot belong to a different file.

import std/[os, strutils]

const EngageSuffix* = ".engage.json"

const StemVideoExts = [".mp4", ".mov", ".avi", ".mkv", ".webm", ".flv", ".wmv",
                       ".m4v", ".ts"]

proc engageJsonPath*(input: string): string =
  ## Collision-free engagement JSON path beside the input: `<file name>.engage.json`.
  input & EngageSuffix

proc legacyEngageJsonPath*(input: string): string =
  ## The pre-CR-02 name, `<stem>.engage.json`.
  input.changeFileExt(EngageSuffix)

proc hasStemSibling*(input: string): bool =
  ## True when another video file in the same folder shares the input's stem.
  let (dir, name, ext) = splitFile(input)
  let own = ext.toLowerAscii()
  for e in StemVideoExts:
    if e == own: continue
    for variant in [e, e.toUpperAscii()]:
      let p = if dir.len == 0: name & variant else: dir / (name & variant)
      if fileExists(p): return true
  false

proc resolveEngageJson*(input: string): string =
  ## Path the editor should read. Prefers the collision-free name; falls back
  ## to the legacy stem name only when it cannot belong to another file.
  ## Returns the collision-free name when neither is usable (for messages).
  result = engageJsonPath(input)
  if fileExists(result): return
  let legacy = legacyEngageJsonPath(input)
  if fileExists(legacy) and not hasStemSibling(input):
    return legacy
