## Batch posting (D-13): map batch outputs to per-clip PostOptions and post
## them with a single confirmation. Runs on the main thread only, after the
## batch workers have finished.

import std/[os, strutils, times]
import ../batch/templates
import ./[types, metadata, runner, store]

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
  # Show every clip's full plan (title, caption, tags, privacy, skips) and
  # which posts will be public BEFORE the single consent (WR-09, D-15).
  var summary = "About to post " & $opts.len & " clip(s) to: " &
    labels.join(", ") & "\n"
  var publicOnes: seq[string]
  var anyActive = false
  for o in opts:
    summary.add "\n" & o.clip & "\n"
    try:
      let facts = d.facts(o.clip)
      let pl = planPosts(o, d, facts, sha256File(o.clip))
      if pl.err != "":
        summary.add "  Error: " & pl.err & "\n"
        continue
      let lines = formatPlan(pl.plans, dryRun = false).splitLines()
      for line in lines[1 .. ^1]:          # drop the "Post plan:" header
        if line != "": summary.add "  " & line & "\n"
      for pp in pl.plans:
        if pp.mode != "skip": anyActive = true
        if becomesPublic(pp):
          publicOnes.add extractFilename(o.clip) & " -> " & platformLabel(pp.platform)
    except CatchableError as e:
      summary.add "  cannot read clip: " & e.msg & "\n"
      anyActive = true
  summary.add "\n" & (if publicOnes.len > 0: "Public: " & publicOnes.join(", ")
                       else: "Nothing will be public.")
  if anyActive and
     not confirmPost(summary, d.isTty, autoYes, d.readLineFn, d.echoFn):
    let msg = "Aborted; nothing was posted."
    if d.echoFn != nil: d.echoFn(msg) else: echo msg
    return 1
  for o in opts:
    var x = o
    x.yes = true
    x.dryRun = false
    if runPost(x, d) != 0: result = 1
