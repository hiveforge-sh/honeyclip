import std/[unittest, strutils]
import ../../src/social/types
import ../../src/social/limits

proc good(): ClipFacts =
  ClipFacts(path: "a.mp4", sizeBytes: 20 * 1024 * 1024, durationSec: 45, fps: 30,
            width: 1080, height: 1920, videoCodec: "h264", audioCodec: "aac",
            container: "mp4", audioSampleRate: 44100, bitrate: 8_000_000)

proc skips(f: ClipFacts, p: Platform): bool = hasBlocking(checkLimits(f, p))

suite "limits":
  test "good clip passes":
    for p in [pYoutube, pTiktok, pInstagram]:
      check checkLimits(good(), p).len == 0
  test "youtube warns only":
    var f = good(); f.width = 1920; f.height = 1080
    let r = checkLimits(f, pYoutube)
    check r.len == 1 and r[0].severity == lsWarn and "honeyclip reframe" in r[0].hint
    f = good(); f.durationSec = 200
    check not skips(f, pYoutube) and checkLimits(f, pYoutube).len == 1
  test "tiktok":
    var f = good(); f.fps = 20; check skips(f, pTiktok)
    f = good(); f.width = 300; check skips(f, pTiktok)
    f = good(); f.container = "mkv"
    check skips(f, pTiktok) and "MP4, MOV or WebM" in checkLimits(f, pTiktok)[0].hint
    f = good(); f.videoCodec = "av1"; check skips(f, pTiktok)
    f = good(); f.durationSec = 700
    check skips(f, pTiktok) and "honeyclip clips" in checkLimits(f, pTiktok)[0].hint
    check not hasBlocking(checkLimits(f, pTiktok, 800))
    f = good(); f.sizeBytes = 5'i64 * 1000 * 1000 * 1000; check skips(f, pTiktok)
  test "instagram":
    var f = good(); f.durationSec = 2; check skips(f, pInstagram)
    f = good(); f.durationSec = 901; check skips(f, pInstagram)
    f = good(); f.sizeBytes = 301'i64 * 1024 * 1024; check skips(f, pInstagram)
    f = good(); f.width = 2160; check skips(f, pInstagram)
    f = good(); f.audioCodec = "mp3"; check skips(f, pInstagram)
    f = good(); f.audioSampleRate = 96000; check skips(f, pInstagram)
    f = good(); f.width = 1100; f.height = 100; check skips(f, pInstagram)
    f = good(); f.bitrate = 30_000_000
    check not skips(f, pInstagram) and checkLimits(f, pInstagram).len == 1
  test "unknown facts warn":
    var f = good(); f.fps = 0; f.videoCodec = ""
    let r = checkLimits(f, pTiktok)
    check not hasBlocking(r) and r.len == 2
    check formatProblems(r)[0].startsWith("could not verify")
  test "formatProblems":
    var f = good(); f.fps = 20
    check "(" in formatProblems(checkLimits(f, pTiktok))[0]
  test "helpers":
    check containerFromPath("a/B.MP4") == "mp4"
    check containerFromPath("x.m4v") == "mp4"
    check containerFromPath("x.mov") == "mov"
    check containerFromPath("x.webm") == "webm"
    check containerFromPath("x.mkv") == "mkv"
    check normalizeCodec("H264") == "h264"
    check normalizeCodec("avc1") == "h264"
    check normalizeCodec("h265") == "hevc"
    check normalizeCodec("hvc1") == "hevc"
    check normalizeCodec("libvpx-vp9") == "vp9"
    check normalizeCodec("Foo") == "foo"
    check shortsEligible(1080, 1920, 60)
    check shortsEligible(1080, 1080, 180)
    check not shortsEligible(1920, 1080, 30)
    check not shortsEligible(1080, 1920, 181)
