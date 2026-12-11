import std/[unittest, strutils, os, times]
import batch/templates
import social/[types, metadata, runner, batchpost]

var publishCalls, readCalls: int
var echoed: seq[string]
var answer = "y"
var failPath = ""

proc tmpDir(name: string): string =
  result = getTempDir() / name
  removeDir(result)
  createDir(result)

proc mkDeps(dir: string, tty: bool): RunnerDeps =
  publishCalls = 0; readCalls = 0; echoed = @[]
  result.facts = proc(path: string): ClipFacts =
    ClipFacts(path: path, sizeBytes: 1024, durationSec: 30, fps: 30,
              width: 1080, height: 1920, videoCodec: "h264", audioCodec: "aac",
              container: "mp4", audioSampleRate: 44100, bitrate: 1_000_000)
  result.token = proc(p: Platform, account: string): TokenResult =
    (true, "tok", "main", TokenRecord(accessToken: "tok"), "")
  result.accountName = proc(p: Platform, account: string):
      tuple[name: string, loggedIn: bool] = ("main", true)
  result.publish = proc(p: Platform, tok: TokenResult, path: string,
      payload: PostPayload, facts: ClipFacts, onPostId: OnPostId): UploadOutcome =
    inc publishCalls
    if failPath != "" and path.endsWith(failPath):
      return UploadOutcome(ok: false, err: "boom")
    UploadOutcome(ok: true, postId: "id" & $publishCalls, link: "https://x/1")
  result.dataDir = dir
  result.now = proc(): Time = fromUnix(1_700_000_000)
  result.isTty = tty
  result.readLineFn = proc(): string =
    inc readCalls
    answer
  result.echoFn = proc(s: string) = echoed.add s

let now = fromUnix(1_700_000_000).utc

proc mkOutputs(dir: string): seq[BatchOutput] =
  for n in ["a", "b"]:
    let o = dir / (n & "_edited.mp4")
    writeFile(o, "data-" & n)
    result.add (input: "in" / (n & ".mp4"), output: o)

proc sec(): PostSection =
  PostSection(enabled: true, to: @["youtube"], title: "${VIDEO_TITLE} part ${CLIP_INDEX}")

suite "planBatchPosts":
  test "maps outputs to indexed options":
    let dir = tmpDir("bp1")
    let outs = mkOutputs(dir)
    let r = planBatchPosts(outs, sec(), @[], now)
    check r.err == ""
    check r.opts.len == 2
    check r.opts[0].data.clipIndex == "1"
    check r.opts[1].data.clipIndex == "2"
    check r.opts[0].data.videoTitle == "a"
    check r.opts[1].data.videoTitle == "b"
    check r.opts[0].platforms == @[pYoutube]
    check r.opts[0].clip == outs[0].output
    check r.opts[0].yes
  test "cli platforms override section":
    let r = planBatchPosts(mkOutputs(tmpDir("bp2")), sec(), @[pTiktok], now)
    check r.opts[0].platforms == @[pTiktok]
  test "no platforms is an error":
    var s = sec(); s.to = @[]
    let r = planBatchPosts(mkOutputs(tmpDir("bp3")), s, @[], now)
    check "no platforms: set [post] to" in r.err
  test "sidecar srt fills transcript":
    let dir = tmpDir("bp4")
    let outs = mkOutputs(dir)
    writeFile(dir / "a_edited.srt", "1\n00:00:00,000 --> 00:00:01,000\nhello world\n")
    let r = planBatchPosts(outs, sec(), @[], now)
    check "hello world" in r.opts[0].data.transcript
    check r.opts[1].data.transcript == ""

suite "runBatchPosts":
  test "dry run prints plans, publishes nothing, no confirmation":
    let dir = tmpDir("bp5")
    let d = mkDeps(dir, false)
    let r = planBatchPosts(mkOutputs(dir), sec(), @[], now)
    check runBatchPosts(r.opts, d, true, false) == 0
    check publishCalls == 0 and readCalls == 0
    check echoed.join("\n").contains("a part 1")
    check echoed.join("\n").contains("b part 2")
  test "non-tty without yes refuses":
    let dir = tmpDir("bp6")
    let d = mkDeps(dir, false)
    let r = planBatchPosts(mkOutputs(dir), sec(), @[], now)
    check runBatchPosts(r.opts, d, false, false) == 1
    check publishCalls == 0
    check echoed.join("\n").contains("--yes")
  test "tty confirms once for two outputs":
    let dir = tmpDir("bp7")
    let d = mkDeps(dir, true)
    answer = "y"
    let r = planBatchPosts(mkOutputs(dir), sec(), @[], now)
    check runBatchPosts(r.opts, d, false, false) == 0
    check readCalls == 1
    check publishCalls == 2
  test "tty decline posts nothing":
    let dir = tmpDir("bp8")
    let d = mkDeps(dir, true)
    answer = "n"
    let r = planBatchPosts(mkOutputs(dir), sec(), @[], now)
    check runBatchPosts(r.opts, d, false, false) == 1
    check publishCalls == 0
    answer = "y"
  test "one failure does not stop the next; exit 1":
    let dir = tmpDir("bp9")
    let d = mkDeps(dir, false)
    failPath = "a_edited.mp4"
    let r = planBatchPosts(mkOutputs(dir), sec(), @[], now)
    check runBatchPosts(r.opts, d, false, true) == 1
    failPath = ""
    check publishCalls == 2
  test "all succeed returns 0":
    let dir = tmpDir("bp10")
    let d = mkDeps(dir, false)
    let r = planBatchPosts(mkOutputs(dir), sec(), @[], now)
    check runBatchPosts(r.opts, d, false, true) == 0
