## honeyclip post subcommand
##
## Upload clips to YouTube, TikTok and Instagram, with scheduling, an offline
## queue, and per-platform account management. Secrets are never accepted as
## flags; credentials come from the environment or the config file.

import std/[parseopt, strutils, os, times, dynlib]
import ../batch/templates
import ../config
import ../http_client
import ../log
import ../social/[types, metadata, tokens, auth, oauth, runner, queuerun,
                  probe, transfer, schedule]

const helpText* = """usage: honeyclip post CLIP --to PLATFORMS [options]
       honeyclip post login PLATFORM [--account NAME] [--no-browser] [--paste]
       honeyclip post logout PLATFORM [--account NAME]
       honeyclip post accounts
       honeyclip post list
       honeyclip post queue run
       honeyclip post queue cancel ID

Upload a finished clip to YouTube, TikTok and/or Instagram.

Upload options:
  --to LIST               Platforms, comma separated: youtube,tiktok,instagram
  --account NAME          Account to post as (default: the platform default)
  --template FILE         Batch template whose [post] section supplies metadata
  --title TEXT            Title (YouTube) / first line of the caption
  --description TEXT      Description / caption body
  --tags LIST             Comma separated tags or hashtags
  --privacy LEVEL         private | unlisted | public (default: private)
  --at WHEN               Publish later, e.g. "2026-12-25 18:30" or RFC 3339
  --dry-run               Show the plan only; nothing is uploaded
  --yes                   Skip the confirmation prompt
  --force                 Post even if the same clip was already posted
  --clips-json FILE       honeyclip clips output (for {hook} / {transcript})
  --clip-index N          Which clip of --clips-json this file is (1-based)
  --chapters-json FILE    honeyclip chapters output (for {chapter})
  --video-title TEXT      Source video title for the {video_title} placeholder

Account commands:
  login PLATFORM          Sign in (opens a browser; --no-browser prints the URL,
                            --paste lets you paste the redirect URL back)
  logout PLATFORM         Forget an account and revoke its token
  accounts                List signed-in accounts and token expiry (no tokens)

Queue commands:
  list                    Show queued and recent posts
  queue run               Publish every queued post that is due (for Task
                            Scheduler / cron)
  queue cancel ID         Cancel a queued post

  -q, --quiet             Suppress progress output
  --debug                 Show debug information
  --help                  Show this help

Examples:
  honeyclip post login youtube
  honeyclip post clip1.mp4 --to youtube --title "My clip" --dry-run
  honeyclip post clip1.mp4 --to youtube,tiktok --at "2026-12-25 18:30"
"""

type
  PostVerb* = enum
    pvPost, pvLogin, pvLogout, pvAccounts, pvList, pvQueueRun, pvQueueCancel

  PostCommand* = object
    verb*: PostVerb
    clip*, account*, templatePath*, at*, clipsJson*, chaptersJson*,
      videoTitle*, queueId*: string
    platforms*: seq[Platform]
    platform*: Platform
    cli*: CliMeta
    clipIndex*: int
    dryRun*, yes*, force*, noBrowser*, paste*, quiet*, debug*,
      helpShown*: bool

proc friendlyError*(msg: string): string =
  ## Map SSL runtime problems to one actionable line. Never suggests turning
  ## certificate verification off.
  let low = msg.toLowerAscii()
  var s = msg
  if "could not load" in low and ("libssl" in low or "libcrypto" in low):
    when defined(windows):
      s = "OpenSSL runtime not found: keep libssl-3-x64.dll and " &
          "libcrypto-3-x64.dll beside honeyclip.exe; see README \"Social posting > Requirements\""
    else:
      s = "OpenSSL runtime not found: install OpenSSL 3 (libssl and libcrypto); " &
          "see README \"Social posting > Requirements\""
  elif "no ssl/tls ca certificates found" in low:
    when defined(windows):
      s = "CA certificate bundle not found: put cacert.pem beside honeyclip.exe " &
          "(nimble make copies one); see README \"Social posting > Requirements\""
    else:
      s = "CA certificate bundle not found: install your system's CA certificates " &
          "package; see README \"Social posting > Requirements\""
  elif "ssl support is not available" in low:
    s = "this honeyclip build has no SSL support (built without -d:ssl); rebuild with nimble make"
  s.replace("\r\n", " ").replace('\n', ' ').replace('\r', ' ')

proc splitTags(s: string): seq[string] =
  for t in s.split(','):
    let x = t.strip()
    if x != "": result.add x

proc parseArgs*(args: seq[string]): tuple[cmd: PostCommand, code: int] =
  ## Pure argument parsing: code 0 to continue (or after --help), 2 on usage
  ## errors.
  const valueFlags = ["--to", "--account", "--template", "--title",
                      "--description", "--tags", "--privacy", "--at",
                      "--clips-json", "--clip-index", "--chapters-json",
                      "--video-title"]
  var joined: seq[string]
  var i = 0
  while i < args.len:
    if args[i] in valueFlags:
      if i + 1 >= args.len:
        stderr.writeLine "missing value for " & args[i]
        return (result.cmd, 2)
      joined.add args[i] & "=" & args[i + 1]
      i += 2
    else:
      joined.add args[i]
      i += 1
  var positionals: seq[string]
  var toGiven = false
  var p = initOptParser(joined)
  try:
    while true:
      p.next()
      case p.kind
      of cmdEnd: break
      of cmdShortOption, cmdLongOption:
        case p.key.toLowerAscii
        of "to":
          result.cmd.platforms = parsePlatformList(p.val)
          toGiven = true
        of "account":
          if not validAccountName(p.val):
            raise newException(ValueError, "invalid account name: " & p.val)
          result.cmd.account = p.val
        of "template": result.cmd.templatePath = p.val
        of "title":
          result.cmd.cli.title = p.val
          result.cmd.cli.titleSet = true
        of "description":
          result.cmd.cli.description = p.val
          result.cmd.cli.descriptionSet = true
        of "tags":
          result.cmd.cli.tags = splitTags(p.val)
          result.cmd.cli.tagsSet = true
        of "privacy": result.cmd.cli.privacy = $parsePrivacy(p.val)
        of "at": result.cmd.at = p.val
        of "dry-run": result.cmd.dryRun = true
        of "yes": result.cmd.yes = true
        of "force": result.cmd.force = true
        of "clips-json": result.cmd.clipsJson = p.val
        of "clip-index":
          let n = try: parseInt(p.val)
                  except ValueError:
                    raise newException(ValueError, "invalid value for --clip-index: " & p.val)
          if n < 1:
            raise newException(ValueError, "--clip-index must be 1 or greater")
          result.cmd.clipIndex = n
        of "chapters-json": result.cmd.chaptersJson = p.val
        of "video-title": result.cmd.videoTitle = p.val
        of "no-browser": result.cmd.noBrowser = true
        of "paste": result.cmd.paste = true
        of "q", "quiet": result.cmd.quiet = true
        of "debug": result.cmd.debug = true
        of "help":
          echo helpText
          result.cmd.helpShown = true
          return (result.cmd, 0)
        else:
          stderr.writeLine "unknown flag: " & p.key
          stderr.writeLine helpText
          return (result.cmd, 2)
      of cmdArgument:
        positionals.add p.key
  except ValueError as e:
    stderr.writeLine e.msg
    return (result.cmd, 2)

  template usage(msg: string): untyped =
    stderr.writeLine msg
    return (result.cmd, 2)

  if positionals.len == 0:
    usage("post needs a clip file or a command (login, logout, accounts, list, queue)")
  case positionals[0]
  of "login", "logout":
    result.cmd.verb = if positionals[0] == "login": pvLogin else: pvLogout
    if positionals.len != 2:
      usage(positionals[0] & " needs a platform: youtube, tiktok or instagram")
    try:
      result.cmd.platform = parsePlatform(positionals[1])
    except ValueError as e:
      usage(e.msg)
  of "accounts", "list":
    result.cmd.verb = if positionals[0] == "accounts": pvAccounts else: pvList
    if positionals.len != 1:
      usage("unexpected arg: " & positionals[1])
  of "queue":
    if positionals.len < 2:
      usage("queue needs a command: run or cancel ID")
    case positionals[1]
    of "run":
      result.cmd.verb = pvQueueRun
      if positionals.len != 2:
        usage("unexpected arg: " & positionals[2])
    of "cancel":
      result.cmd.verb = pvQueueCancel
      if positionals.len != 3:
        usage("queue cancel needs a post id")
      result.cmd.queueId = positionals[2]
    else:
      usage("unknown queue command: " & positionals[1])
  else:
    result.cmd.verb = pvPost
    if positionals.len != 1:
      usage("unexpected arg: " & positionals[1])
    result.cmd.clip = positionals[0]
    if not toGiven:
      usage("--to is required (youtube, tiktok, instagram)")
  result.code = 0

proc expiryLine(expiresAt: int64, p: Platform, now: int64): string =
  if expiresAt <= 0: return ""
  let when0 = "  expires " & fromUnix(expiresAt).local.format("yyyy-MM-dd")
  if expiresAt <= now:
    return when0 & "  expired; run honeyclip post login " & $p
  let days = (expiresAt - now) div 86400
  if days < 7:
    return when0 & "  expires in " & $days & " days; run honeyclip post login " & $p
  when0

proc runAccounts(): int =
  let store = loadTokenStore(socialTokensPath())
  let accts = store.listAccounts()
  if accts.len == 0:
    echo "No accounts. Run honeyclip post login <platform>."
    return 0
  let now = getTime().toUnix()
  for a in accts:
    echo $a.platform & "  " & a.name &
         (if a.isDefault: "  (default)" else: "") &
         expiryLine(a.expiresAt, a.platform, now)
  0

proc runLogout*(http: HttpClientLike, c: PostCommand, storePath = ""): int =
  let path = if storePath.len > 0: storePath else: socialTokensPath()
  let store = loadTokenStore(path)
  let a = store.getAccount(c.platform, c.account)
  if not a.found:
    stderr.writeLine "Error! no " & platformLabel(c.platform) & " account '" &
      (if c.account != "": c.account else: "default") & "'"
    return 1
  let tok = if a.rec.refreshToken != "": a.rec.refreshToken else: a.rec.accessToken
  if not revokeToken(http, authFor(c.platform), tok):
    echo "Note: could not revoke the token with " & platformLabel(c.platform) &
         "; remove it in the platform's security settings if needed"
  # Re-read under the token lock so a concurrent refresh is not overwritten.
  withTokenLock(path, proc() =
    var s = loadTokenStore(path)
    if s.removeAccount(c.platform, a.name):
      s.saveTokenStore())
  echo "Logged out of " & platformLabel(c.platform) & " account '" & a.name & "'"
  0

proc runPostVerb(http: HttpClientLike, c: PostCommand): int =
  if not fileExists(c.clip):
    stderr.writeLine "Error! clip not found: " & c.clip
    return 1
  var section: PostSection
  if c.templatePath != "":
    try:
      let tmpl = loadTemplate(c.templatePath)
      for w in validateTemplate(tmpl): warning w
      section = tmpl.post
    except IOError as e:
      stderr.writeLine "Error! " & e.msg
      return 1
  let clipPath = absolutePath(c.clip)
  let pd = loadPlaceholderData(clipPath, c.clipsJson, c.clipIndex,
                               c.chaptersJson, c.videoTitle, now())
  for w in pd.warnings: warning w
  let o = PostOptions(clip: clipPath, platforms: c.platforms,
                      account: c.account, section: section, cli: c.cli,
                      data: pd.data, at: c.at, dryRun: c.dryRun, yes: c.yes,
                      force: c.force)
  runPost(o, defaultDeps(http, factsFromMedia))

proc run*(args: seq[string]): int =
  let (c, code) = parseArgs(args)
  if code != 0: return code
  if c.helpShown: return 0
  if c.quiet: quiet = true
  if c.debug: isDebug = true
  try:
    # Lazy: the TLS context is only built by the first real request, so
    # --dry-run, list, accounts and queue cancel never need OpenSSL/CA certs.
    let http = newLazyHttpClient(timeoutMs = 300_000)
    defer: http.close()
    case c.verb
    of pvPost: result = runPostVerb(http, c)
    of pvLogin:
      let r = runLogin(http, LoginOptions(platform: c.platform,
                                          account: c.account,
                                          noBrowser: c.noBrowser,
                                          paste: c.paste),
                       getTime().toUnix())
      if r.ok: result = 0
      else:
        stderr.writeLine "Error! " & friendlyError(redact(r.err, []))
        result = 1
    of pvLogout: result = runLogout(http, c)
    of pvAccounts: result = runAccounts()
    of pvList: result = listPosts(defaultDeps(http, factsFromMedia))
    of pvQueueRun: result = runQueue(defaultDeps(http, factsFromMedia))
    of pvQueueCancel:
      result = cancelQueue(defaultDeps(http, factsFromMedia), c.queueId)
  except LibraryError as e:
    stderr.writeLine "Error! post failed: " & friendlyError(redact(e.msg, []))
    result = 1
  except CatchableError as e:
    stderr.writeLine "Error! post failed: " & friendlyError(redact(e.msg, []))
    result = 1

proc main*(args: seq[string]) =
  let code = run(args)
  if code != 0: quit(code)
