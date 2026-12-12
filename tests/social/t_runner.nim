import std/[unittest, strutils, os, times]
import batch/templates
import social/[types, metadata, store, runner]

const secret = "SECRET-T"

var tokenCalls, publishCalls: int
var echoed: seq[string]

proc tmpDir(name: string): string =
  result = getTempDir() / name
  removeDir(result)
  createDir(result)

proc goodFacts(): ClipFacts =
  ClipFacts(path: "a.mp4", sizeBytes: 20 * 1024 * 1024, durationSec: 45, fps: 30,
            width: 1080, height: 1920, videoCodec: "h264", audioCodec: "aac",
            container: "mp4", audioSampleRate: 44100, bitrate: 8_000_000)

proc mkDeps(dir: string, pub: Publisher = nil, facts = goodFacts()): RunnerDeps =
  tokenCalls = 0; publishCalls = 0; echoed = @[]
  let f = facts
  result.facts = proc(path: string): ClipFacts = f
  result.token = proc(p: Platform, account: string): TokenResult =
    inc tokenCalls
    if p == pTiktok and account == "badtok":
      return (false, "", account, TokenRecord(), "login expired; run honeyclip login tiktok")
    return (true, secret, "main", TokenRecord(accessToken: secret), "")
  result.accountName = proc(p: Platform, account: string): tuple[name: string, loggedIn: bool] =
    if p == pInstagram:
      return ((if account != "": account else: "default"), false)
    return ((if account != "": account else: "main"), true)
  if pub != nil:
    result.publish = pub
  else:
    result.publish = proc(p: Platform, tok: TokenResult, path: string,
        payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
      inc publishCalls
      UploadOutcome(ok: true, postId: "id-" & $p, link: "https://x/" & $p)
  result.dataDir = dir
  result.now = proc(): Time = fromUnix(1_700_000_000)
  result.isTty = false
  result.echoFn = proc(s: string) = echoed.add s

proc opts(clip: string, plats: seq[Platform]): PostOptions =
  PostOptions(clip: clip, platforms: plats,
              data: PlaceholderData(videoTitle: "Talk", filename: "Talk.mp4"),
              cli: CliMeta(title: "Hello", titleSet: true, tags: @["a", "b"], tagsSet: true))

proc find(r: seq[PlannedPost], p: Platform): PlannedPost =
  for x in r:
    if x.platform == p: return x

const all3 = @[pYoutube, pTiktok, pInstagram]

suite "planPosts":
  test "default private: instagram skipped (D-18)":
    let d = mkDeps(tmpDir("rn1"))
    let r = planPosts(opts("a.mp4", all3), d, goodFacts(), "h1")
    check r.err == ""
    check r.plans.find(pYoutube).mode == "upload"
    check r.plans.find(pTiktok).mode == "upload"
    check r.plans.find(pInstagram).mode == "skip"
    check "public" in r.plans.find(pInstagram).reason
    check tokenCalls == 0 and publishCalls == 0
  test "landscape: youtube warns not a Short, instagram public allowed":
    var f = goodFacts(); f.width = 1920; f.height = 1080
    var o = opts("a.mp4", all3); o.cli.privacy = "public"
    let r = planPosts(o, mkDeps(tmpDir("rn2")), f, "h1")
    let y = r.plans.find(pYoutube)
    check y.mode == "upload"
    check y.warnings.len >= 1
    check r.plans.find(pInstagram).mode == "upload"
    check r.plans.find(pTiktok).mode == "upload"
  test "20 fps skips tiktok and instagram, youtube stays":
    var f = goodFacts(); f.fps = 20
    var o = opts("a.mp4", all3); o.cli.privacy = "public"
    let r = planPosts(o, mkDeps(tmpDir("rn3")), f, "h1")
    check r.plans.find(pYoutube).mode == "upload"
    check r.plans.find(pTiktok).mode == "skip"
    check r.plans.find(pInstagram).mode == "skip"
    check r.plans.find(pTiktok).reason.len > 0
  test "--at with explicit public":
    var o = opts("a.mp4", all3); o.cli.privacy = "public"; o.at = "2099-01-01 10:00"
    let r = planPosts(o, mkDeps(tmpDir("rn4")), goodFacts(), "h1")
    check r.err == ""
    let y = r.plans.find(pYoutube)
    check y.mode == "upload" and y.payload.privacy == prPrivate and y.payload.publishAt != ""
    for p in [pTiktok, pInstagram]:
      check r.plans.find(p).mode == "queue"
      check r.plans.find(p).dueAt != ""
  test "--at in the past is an error":
    var o = opts("a.mp4", all3); o.at = "2001-01-01 10:00"
    let r = planPosts(o, mkDeps(tmpDir("rn5")), goodFacts(), "h1")
    check "in the past" in r.err
  test "--at with default private (D-19)":
    var o = opts("a.mp4", all3); o.at = "2099-01-01 10:00"
    let d = mkDeps(tmpDir("rn6"))
    let r = planPosts(o, d, goodFacts(), "h1")
    let y = r.plans.find(pYoutube)
    check y.mode == "skip" and "--privacy public" in y.reason
    check y.payload.publishAt == ""
    check r.plans.find(pTiktok).mode == "queue"
    check r.plans.find(pTiktok).payload.privacy == prPrivate
    check r.plans.find(pInstagram).mode == "skip"
    check "--privacy public" in formatPlan(r.plans, true)
  test "--at with template public counts as explicit":
    var o = opts("a.mp4", @[pYoutube]); o.at = "2099-01-01 10:00"
    o.section.youtube.privacy = "public"
    let r = planPosts(o, mkDeps(tmpDir("rn7")), goodFacts(), "h1")
    check r.plans[0].mode == "upload" and r.plans[0].payload.publishAt != ""
  test "dedupe unless force":
    let dir = tmpDir("rn8")
    recordPosted(dir, LogEntry(fileHash: "h1", account: "main", postId: "v9",
      link: "https://y/v9", state: "posted", platform: pYoutube))
    var o = opts("a.mp4", @[pYoutube])
    let d = mkDeps(dir)
    let r = planPosts(o, d, goodFacts(), "h1")
    check r.plans[0].mode == "skip" and "already posted" in r.plans[0].reason
    check "https://y/v9" in r.plans[0].reason
    o.force = true
    check planPosts(o, d, goodFacts(), "h1").plans[0].mode == "upload"
  test "formatPlan shows details, never a token, no network":
    var o = opts("a.mp4", all3); o.cli.privacy = "public"
    let d = mkDeps(tmpDir("rn9"))
    let r = planPosts(o, d, goodFacts(), "h1")
    let s = formatPlan(r.plans, true)
    check "YouTube" in s and "TikTok" in s and "Hello" in s
    check "(not logged in)" in s
    check "now" in s and "public" in s
    check secret notin s
    check tokenCalls == 0 and publishCalls == 0

suite "confirmPost":
  test "non-tty without yes refuses":
    var lines: seq[string]
    check not confirmPost("s", false, false, nil, proc(s: string) = lines.add s)
    check lines.len == 1 and "--yes" in lines[0]
  test "autoYes":
    check confirmPost("s", false, true)
  test "tty answers":
    let q = proc(s: string) = discard
    check confirmPost("s", true, false, proc(): string = "y", q)
    check not confirmPost("s", true, false, proc(): string = "", q)
    check not confirmPost("s", true, false,
      proc(): string = raise newException(EOFError, "eof"), q)

suite "runPost":
  setup:
    let clipDir = tmpDir("rnclip")
    let clip = clipDir / "a.mp4"
    writeFile(clip, "fake video bytes")

  test "dry run: no network, no files":
    let dir = tmpDir("rn10")
    var o = opts(clip, all3); o.dryRun = true
    check runPost(o, mkDeps(dir)) == 0
    check tokenCalls == 0 and publishCalls == 0
    check not fileExists(dir / "post-log.json")
    check not fileExists(dir / "post-queue.json")
  test "non-tty without --yes refuses":
    let dir = tmpDir("rn11")
    check runPost(opts(clip, @[pYoutube]), mkDeps(dir)) == 1
    check publishCalls == 0
    check "Error! refusing to post without confirmation; pass --yes" in echoed.join("\n")
  test "isolation: one platform raising does not stop the other":
    let dir = tmpDir("rn12")
    let pub: Publisher = proc(p: Platform, tok: TokenResult, path: string,
        payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
      if p == pTiktok: raise newException(ValueError, "boom " & secret)
      UploadOutcome(ok: true, postId: "v1", link: "https://y/v1")
    var o = opts(clip, @[pYoutube, pTiktok]); o.yes = true
    check runPost(o, mkDeps(dir, pub)) == 1
    let s = echoed.join("\n")
    check "https://y/v1" in s and "failed" in s
    check secret notin s
    let log = loadPostLog(dir)
    check log.len == 1 and log[0].state == "posted" and log[0].link == "https://y/v1"
  test "post id logged as pending before the upload finishes":
    let dir = tmpDir("rn13")
    var sawPending = false
    let pub: Publisher = proc(p: Platform, tok: TokenResult, path: string,
        payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
      onPostId("v1")
      let l = loadPostLog(dir)
      sawPending = l.len == 1 and l[0].state == "pending" and l[0].postId == "v1"
      UploadOutcome(ok: true, postId: "v1", link: "https://y/v1")
    var o = opts(clip, @[pYoutube]); o.yes = true
    check runPost(o, mkDeps(dir, pub)) == 0
    check sawPending
    check loadPostLog(dir)[0].state == "posted"
  test "token failure isolates":
    let dir = tmpDir("rn14")
    var o = opts(clip, @[pTiktok, pYoutube]); o.yes = true; o.account = "badtok"
    check runPost(o, mkDeps(dir)) == 1
    check "honeyclip login tiktok" in echoed.join("\n")
    check publishCalls == 1
  test "queue entries written, no token or publish":
    let dir = tmpDir("rn15")
    var o = opts(clip, @[pTiktok]); o.yes = true; o.at = "2099-01-01 10:00"
    check runPost(o, mkDeps(dir)) == 0
    check tokenCalls == 0 and publishCalls == 0
    let q = loadQueue(dir)
    check q.len == 1 and q[0].state == "queued" and isAbsolute(q[0].path)
    check q[0].fileHash.len == 64 and q[0].dueAt != "" and q[0].payload.privacy == prPrivate
    check "queued" in echoed.join("\n")
  test "forced private notice":
    let dir = tmpDir("rn16")
    let pub: Publisher = proc(p: Platform, tok: TokenResult, path: string,
        payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
      UploadOutcome(ok: true, postId: "t1", link: "", forcedPrivate: true)
    var o = opts(clip, @[pTiktok]); o.yes = true
    check runPost(o, mkDeps(dir, pub)) == 0
    check "private" in echoed.join("\n")
  test "all skipped returns 0":
    let dir = tmpDir("rn17")
    var o = opts(clip, @[pInstagram]); o.yes = true
    check runPost(o, mkDeps(dir)) == 0
    check "Nothing was posted" in echoed.join("\n")
    check publishCalls == 0
  test "--at default private: youtube skipped, tiktok queued private":
    let dir = tmpDir("rn18")
    var o = opts(clip, @[pYoutube, pTiktok]); o.yes = true; o.at = "2099-01-01 10:00"
    check runPost(o, mkDeps(dir)) == 0
    check tokenCalls == 0 and publishCalls == 0
    let q = loadQueue(dir)
    check q.len == 1 and q[0].platform == pTiktok and q[0].payload.privacy == prPrivate
    check "skipped" in echoed.join("\n")
  test "missing clip":
    check runPost(opts(clipDir / "nope.mp4", @[pYoutube]), mkDeps(tmpDir("rn19"))) == 2

suite "publishOne TLS errors (CR-01)":
  test "missing CA bundle becomes a cacert.pem hint in the result":
    let dir = tmpDir("rn_tls")
    let pub: Publisher = proc(p: Platform, tok: TokenResult, path: string,
        payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
      raise newException(IOError, "No SSL/TLS CA certificates found.")
    let d = mkDeps(dir, pub)
    let r = publishOne(d, pTiktok, "main", dir / "a.mp4", "h", PostPayload(platform: pTiktok), goodFacts())
    check r.status == rsFailed
    check r.message.startsWith("CA certificate bundle not found")

suite "queued duplicates and --force (WR-01, WR-02)":
  setup:
    let clipDir = tmpDir("rnclipq")
    let clip = clipDir / "a.mp4"
    writeFile(clip, "fake video bytes")

  test "a second --at for the same clip is skipped as already queued":
    let dir = tmpDir("rnq1")
    var o = opts(clip, @[pTiktok]); o.yes = true; o.at = "2099-01-01 10:00"
    check runPost(o, mkDeps(dir)) == 0
    check runPost(o, mkDeps(dir)) == 0
    check loadQueue(dir).len == 1
    check "already queued" in echoed.join("\n")
  test "--force queues again and the entry carries force":
    let dir = tmpDir("rnq2")
    var o = opts(clip, @[pTiktok]); o.yes = true; o.at = "2099-01-01 10:00"
    check runPost(o, mkDeps(dir)) == 0
    o.force = true
    check runPost(o, mkDeps(dir)) == 0
    let q = loadQueue(dir)
    check q.len == 2
    check not q[0].force and q[1].force
