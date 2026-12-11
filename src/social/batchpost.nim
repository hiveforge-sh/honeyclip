## Batch posting (D-13): map batch outputs to per-clip PostOptions and post
## them with a single confirmation. Runs on the main thread only, after the
## batch workers have finished.

import std/[os, strutils, times]
import ../batch/templates
import ./[types, metadata, runner]

type
  BatchOutput* = tuple[input, output: string]

proc planBatchPosts*(outputs: seq[BatchOutput], sec: PostSection,
                     cliPlatforms: seq[Platform], now: DateTime):
    tuple[opts: seq[PostOptions], warnings: seq[string], err: string] =
  var plats = cliPlatforms
  if plats.len == 0:
    for t in sec.to:
      try:
        for p in parsePlatformList(t):
          if p notin plats: plats.add p
      except ValueError as e:
        result.err = e.msg
        return
  if plats.len == 0:
    result.err = "no platforms: set [post] to = [...] or pass --post-to"
    return
  for i, o in outputs:
    let stem = splitFile(o.input).name
    let pd = loadPlaceholderData(o.output, videoTitle = stem,
                                 clipIndex = i + 1, now = now)
    for w in pd.warnings:
      result.warnings.add extractFilename(o.output) & ": " & w
    result.opts.add PostOptions(clip: o.output, platforms: plats,
      section: sec, data: pd.data, yes: true)

proc runBatchPosts*(opts: seq[PostOptions], d: RunnerDeps,
                    dryRun, autoYes: bool): int =
  if opts.len == 0: return 0
  if dryRun:
    for o in opts:
      var x = o
      x.dryRun = true
      let rc = runPost(x, d)
      if rc != 0: result = 1
    return
  var labels: seq[string]
  for p in opts[0].platforms: labels.add platformLabel(p)
  var summary = "About to post " & $opts.len & " clip(s) to: " &
    labels.join(", ") & "\n"
  for o in opts: summary.add "  " & o.clip & "\n"
  if not confirmPost(summary, d.isTty, autoYes, d.readLineFn, d.echoFn):
    let msg = "Aborted; nothing was posted."
    if d.echoFn != nil: d.echoFn(msg) else: echo msg
    return 1
  for o in opts:
    var x = o
    x.yes = true
    x.dryRun = false
    if runPost(x, d) != 0: result = 1
