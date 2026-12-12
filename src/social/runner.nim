## Posting orchestrator (SOCIAL-01..05): plan -> show -> confirm -> execute.
## All side effects sit behind RunnerDeps so the pipeline is unit-testable
## without network or FFmpeg. Imports no FFmpeg bindings.

import std/[os, strutils, times, terminal]
import ../http_client
import ../config
import ../batch/templates
import ../audio/elevenlabs
import ./[types, metadata, limits, schedule, store, tokens, auth, transfer,
          youtube, tiktok, instagram]

type
  PostOptions* = object
    clip*: string
    platforms*: seq[Platform]
    account*: string
    section*: PostSection
    cli*: CliMeta
    data*: PlaceholderData
    at*: string
    dryRun*, yes*, force*: bool

  Publisher* = proc(p: Platform, tok: TokenResult, path: string,
                    payload: PostPayload, facts: ClipFacts,
                    onPostId: OnPostId): UploadOutcome {.closure.}

  RunnerDeps* = object
    facts*: proc(path: string): ClipFacts
    token*: proc(p: Platform, account: string): TokenResult
    accountName*: proc(p: Platform, account: string):
      tuple[name: string, loggedIn: bool]
    publish*: Publisher
    dataDir*: string
    now*: proc(): Time
    isTty*: bool
    readLineFn*: proc(): string
    echoFn*: proc(s: string)

  PlannedPost* = object
    platform*: Platform
    account*: string
    loggedIn*: bool
    mode*: string          ## "upload" | "queue" | "skip"
    payload*: PostPayload
    dueAt*: string
    reason*: string
    warnings*: seq[string]

proc say(d: RunnerDeps, s: string) =
  if d.echoFn != nil: d.echoFn(s) else: echo s

# ---------------------------------------------------------------- planning

proc planPosts*(o: PostOptions, d: RunnerDeps, facts: ClipFacts,
                fileHash: string): tuple[plans: seq[PlannedPost], err: string] =
  var publishAt = ""
  if o.at.strip() != "":
    try:
      let t = parseAt(o.at)
      let bad = validateFuture(t, d.now())
      if bad != "": return (@[], bad)
      publishAt = toRfc3339Utc(t)
    except ValueError as e:
      return (@[], e.msg)
  let log = loadPostLog(d.dataDir)
  for p in o.platforms:
    var pp = PlannedPost(platform: p, mode: "upload")
    let acct = d.accountName(p, o.account)
    pp.account = acct.name
    pp.loggedIn = acct.loggedIn
    try:
      let built = buildPayload(o.section, p, o.cli, o.data, publishAt)
      pp.payload = built.payload
      pp.warnings = built.warnings
    except ValueError as e:
      return (@[], e.msg)
    let probs = checkLimits(facts, p)
    var skipReasons: seq[string]
    for x in probs:
      if x.severity == lsWarn:
        pp.warnings.add if x.hint.len > 0: x.reason & " (" & x.hint & ")" else: x.reason
    if hasBlocking(probs):
      for x in probs:
        if x.severity == lsSkip:
          skipReasons.add if x.hint.len > 0: x.reason & " (" & x.hint & ")" else: x.reason
    if skipReasons.len > 0:
      pp.mode = "skip"
      pp.reason = skipReasons.join("; ")
    elif pp.payload.skipReason != "":
      pp.mode = "skip"
      pp.reason = pp.payload.skipReason
    else:
      let dup = findPosted(log, fileHash, p, pp.account)
      if dup.found and not o.force:
        pp.mode = "skip"
        pp.reason = "already posted (" &
          (if dup.entry.link != "": dup.entry.link else: dup.entry.postId) &
          "); use --force to post again"
      elif publishAt != "" and p != pYoutube:
        let queued = if o.force: (found: false, entry: QueueEntry())
                     else: findQueued(loadQueue(d.dataDir), fileHash, p, pp.account)
        if queued.found:
          pp.mode = "skip"
          pp.reason = "already queued (id " & queued.entry.id &
            "); use --force to queue it again"
        else:
          pp.mode = "queue"
          pp.dueAt = publishAt
    result.plans.add pp

proc whenText(pp: PlannedPost): string =
  let iso = if pp.mode == "queue": pp.dueAt else: pp.payload.publishAt
  if iso == "": return "now"
  try:
    formatLocal(parseRfc3339(iso)) & " (" & iso & ")"
  except ValueError:
    iso

proc formatPlan*(plans: seq[PlannedPost], dryRun: bool): string =
  var lines: seq[string]
  lines.add if dryRun: "Dry run: nothing will be uploaded." else: "Post plan:"
  for pp in plans:
    let acct = pp.account & (if pp.loggedIn: "" else: " (not logged in)")
    lines.add ""
    lines.add platformLabel(pp.platform) & " [account: " & acct & "]"
    if pp.mode == "skip":
      lines.add "  SKIPPED: " & pp.reason
    else:
      let pl = pp.payload
      if pl.title != "": lines.add "  title:    " & pl.title
      if pl.platform == pYoutube:
        if pl.description != "": lines.add "  description: " & pl.description
      if pl.caption != "": lines.add "  caption:  " & pl.caption
      if pl.tags.len > 0: lines.add "  tags:     " & pl.tags.join(", ")
      lines.add "  privacy:  " & $pl.privacy
      lines.add "  when:     " & whenText(pp) &
        (if pp.mode == "queue": " (queued locally)" else: "")
      for n in pl.notes: lines.add "  note:     " & n
    for w in pp.warnings: lines.add "  warning:  " & w
  lines.join("\n")

proc becomesPublic*(pp: PlannedPost): bool =
  ## True when this planned post is (or, when scheduled, will become) public.
  pp.mode != "skip" and (pp.payload.privacy == prPublic or
    pp.payload.publishAt != "" or pp.platform == pInstagram)

proc confirmPost*(summary: string, isTty, autoYes: bool,
                  readLineFn: proc(): string = nil,
                  echoFn: proc(s: string) = nil): bool =
  proc emit(s: string) =
    if echoFn != nil: echoFn(s) else: echo s
  if autoYes: return true
  if not isTty:
    emit "Error! refusing to post without confirmation; pass --yes"
    return false
  emit summary
  emit "Post now? [y/N]"
  readAnswer(readLineFn).strip.toLowerAscii in ["y", "yes"]

# ---------------------------------------------------------------- execution

proc publishOne*(d: RunnerDeps, p: Platform, account, path, fileHash: string,
                 payload: PostPayload, facts: ClipFacts): PostResult =
  result = PostResult(platform: p, account: account)
  var secrets: seq[string]
  try:
    let tok = d.token(p, account)
    secrets = @[tok.token, tok.rec.refreshToken, tok.rec.accessToken]
    if not tok.ok:
      result.status = rsFailed
      result.message = friendlyError(redact(tok.err, secrets))
      return
    let acct = if account != "": account else: tok.account
    let onId: OnPostId = proc(postId: string) =
      recordPosted(d.dataDir, LogEntry(fileHash: fileHash, path: path,
        account: acct, postId: postId, state: "pending",
        postedAt: toRfc3339Utc(d.now()), platform: p))
    let o = d.publish(p, tok, path, payload, facts, onId)
    if o.ok:
      recordPosted(d.dataDir, LogEntry(fileHash: fileHash, path: path,
        account: acct, postId: o.postId, link: o.link, state: "posted",
        postedAt: toRfc3339Utc(d.now()), platform: p))
      result.status = rsPosted
      result.postId = o.postId
      result.link = o.link
      var msg = o.link
      if o.forcedPrivate:
        msg = (if msg != "": msg & " " else: "") &
          "(the platform made this post private; see the app's audit status)"
      for n in o.notes: msg = (if msg != "": msg & "; " else: "") & n
      result.message = redact(msg, secrets)
    else:
      result.status = rsFailed
      result.postId = o.postId
      result.message = friendlyError(redact(o.err, secrets))
  except CatchableError as e:
    result.status = rsFailed
    result.message = friendlyError(redact(e.msg, secrets))

proc runPost*(o: PostOptions, d: RunnerDeps): int =
  if not fileExists(o.clip):
    say d, "Error! clip not found: " & o.clip
    return 2
  var facts: ClipFacts
  var hash: string
  try:
    facts = d.facts(o.clip)
    hash = sha256File(o.clip)
  except CatchableError as e:
    say d, "Error! cannot read clip: " & e.msg
    return 2
  let planned = planPosts(o, d, facts, hash)
  if planned.err != "":
    say d, "Error! " & planned.err
    return 2
  let plans = planned.plans
  say d, formatPlan(plans, o.dryRun)
  if o.dryRun: return 0

  var active, publicOnes: seq[string]
  for pp in plans:
    if pp.mode == "skip": continue
    active.add platformLabel(pp.platform)
    if becomesPublic(pp):
      publicOnes.add platformLabel(pp.platform)
  if active.len > 0 and not o.yes:
    let summary = "About to post " & o.clip & " to: " & active.join(", ") &
      (if publicOnes.len > 0: "\nPublic: " & publicOnes.join(", ")
       else: "\nNothing will be public.")
    if not confirmPost(summary, d.isTty, o.yes, d.readLineFn, d.echoFn):
      say d, "Aborted; nothing was posted."
      return 1

  var results: seq[PostResult]
  let absPath = absolutePath(o.clip)
  for pp in plans:
    var r = PostResult(platform: pp.platform, account: pp.account)
    try:
      case pp.mode
      of "skip":
        r.status = rsSkipped
        r.message = pp.reason
      of "queue":
        let id = enqueuePost(d.dataDir, QueueEntry(path: absPath,
          fileHash: hash, account: pp.account, dueAt: pp.dueAt,
          state: "queued", platform: pp.platform, payload: pp.payload,
          force: o.force))
        r.status = rsQueued
        r.postId = id
        r.message = "queued for " & formatLocal(parseRfc3339(pp.dueAt)) &
          " (id " & id & ")"
      else:
        r = publishOne(d, pp.platform, pp.account, absPath, hash, pp.payload, facts)
    except CatchableError as e:
      r.status = rsFailed
      r.message = e.msg
    results.add r

  var failed = false
  var posted = 0
  say d, "\nSummary:"
  for r in results:
    if r.status == rsFailed: failed = true
    if r.status in {rsPosted, rsQueued}: inc posted
    say d, "  " & platformLabel(r.platform) & ": " & $r.status &
      (if r.message != "": " - " & r.message else: "")
  if posted == 0 and not failed:
    say d, "Nothing was posted."
  if failed: 1 else: 0

# ---------------------------------------------------------------- real wiring

proc realPublisher*(http: HttpClientLike): Publisher =
  result = proc(p: Platform, tok: TokenResult, path: string,
                payload: PostPayload, facts: ClipFacts,
                onPostId: OnPostId): UploadOutcome =
    case p
    of pYoutube:
      uploadYoutube(http, tok.token, path, payload,
                    categoryId = resolveYoutubeCategory(), onPostId = onPostId)
    of pTiktok:
      uploadTiktok(http, tok.token, path, payload, facts.durationSec,
                   onPostId = onPostId)
    of pInstagram:
      let ver = resolveInstagramApiVersion()
      var igId = tok.rec.igUserId
      if igId == "":
        let found = discoverIgUserId(http, tok.token, ver)
        if not found.ok:
          return UploadOutcome(ok: false, err: found.err)
        igId = found.igUserId
      uploadInstagram(http, tok.token, ver, igId, path, payload,
                      onPostId = onPostId)

proc defaultDeps*(http: HttpClientLike,
                  facts: proc(path: string): ClipFacts): RunnerDeps =
  result.facts = facts
  result.token = proc(p: Platform, account: string): TokenResult =
    ensureAccessToken(http, p, account, getTime().toUnix())
  result.accountName = proc(p: Platform, account: string):
      tuple[name: string, loggedIn: bool] =
    if resolveTokenOverride($p).len > 0: return ("env", true)
    try:
      let a = loadTokenStore(socialTokensPath()).getAccount(p, account)
      if a.found: return (a.name, true)
    except CatchableError:
      discard
    return ((if account != "": account else: "default"), false)
  result.publish = realPublisher(http)
  result.dataDir = resolvePostDataDir()
  result.now = proc(): Time = getTime()
  result.isTty = isatty(stdin) and isatty(stdout)
