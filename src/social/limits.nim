## D-17 pre-upload limit checks. Pure functions over ClipFacts; no FFmpeg.
## honeyclip never re-encodes, trims or reframes: problems only carry hints.

import std/[strutils, os]
import ./types

type
  LimitSeverity* = enum
    lsSkip, lsWarn

  LimitProblem* = object
    severity*: LimitSeverity
    reason*, hint*: string

const
  ReencodeHint = "re-export as H.264/AAC MP4 with your editor"
  MB = 1024'i64 * 1024
  GB = 1000'i64 * 1000 * 1000
  GiB = 1024'i64 * 1024 * 1024

proc containerFromPath*(path: string): string =
  let ext = splitFile(path).ext.toLowerAscii().strip(chars = {'.'})
  case ext
  of "m4v": "mp4"
  else: ext

proc normalizeCodec*(name: string): string =
  let n = name.strip().toLowerAscii()
  case n
  of "h264", "avc", "avc1", "x264", "libx264": "h264"
  of "h265", "hevc", "hvc1", "hev1", "x265", "libx265": "hevc"
  of "libvpx-vp9", "vp9": "vp9"
  of "libvpx", "vp8": "vp8"
  of "libaom-av1", "libsvtav1", "av01", "av1": "av1"
  of "mp4a", "aac", "libfdk_aac": "aac"
  else: n

proc shortsEligible*(w, h: int, durationSec: float): bool =
  w > 0 and h > 0 and h >= w and durationSec <= 180.0

proc add(r: var seq[LimitProblem], sev: LimitSeverity, reason, hint: string) =
  r.add LimitProblem(severity: sev, reason: reason, hint: hint)

proc checkLimits*(f: ClipFacts, p: Platform,
                  tiktokMaxDurationSec = 600): seq[LimitProblem] =
  var r: seq[LimitProblem]
  let container =
    if f.container.len > 0: normalizeCodec(f.container).replace("m4v", "mp4")
    else: containerFromPath(f.path)
  let vcodec = normalizeCodec(f.videoCodec)
  let acodec = normalizeCodec(f.audioCodec)
  let sizeMb = f.sizeBytes div MB

  proc unverified(r: var seq[LimitProblem], what: string) =
    r.add(lsWarn, "could not verify " & what, "")

  case p
  of pYoutube:
    if f.sizeBytes > 256 * GiB:
      r.add(lsSkip, "file is larger than 256 GiB (YouTube limit)",
            "split with `honeyclip clips`")
    if f.width > 0 and f.height > 0 and f.durationSec > 0:
      if not shortsEligible(f.width, f.height, f.durationSec):
        r.add(lsWarn, "not a Short (needs square/vertical and 3 min or less)",
              "use `honeyclip reframe` for vertical video or `honeyclip clips` for shorter clips")
    else:
      r.unverified("Shorts eligibility")
  of pTiktok:
    if container.len == 0: r.unverified("container")
    elif container notin ["mp4", "mov", "webm"]:
      r.add(lsSkip, "container '" & container & "' is not supported by TikTok",
            "MP4, MOV or WebM; " & ReencodeHint)
    if vcodec.len == 0: r.unverified("video codec")
    elif vcodec notin ["h264", "hevc", "vp8", "vp9"]:
      r.add(lsSkip, "video codec '" & vcodec & "' is not supported by TikTok",
            "H.264, H.265, VP8 or VP9; " & ReencodeHint)
    if f.fps <= 0: r.unverified("frame rate")
    elif f.fps < 23 or f.fps > 60:
      r.add(lsSkip, "frame rate " & formatFloat(f.fps, ffDecimal, 1) &
            " fps is outside 23-60 (TikTok)", ReencodeHint)
    if f.width > 0 and f.height > 0:
      if min(f.width, f.height) < 360 or max(f.width, f.height) > 4096:
        r.add(lsSkip, "resolution " & $f.width & "x" & $f.height &
              " is outside 360-4096 px per side (TikTok)",
              "use `honeyclip reframe` or re-export at a supported size")
    else: r.unverified("resolution")
    if f.sizeBytes > 4 * GB:
      r.add(lsSkip, "file is larger than 4 GB (TikTok limit)",
            "split with `honeyclip clips`")
    if f.durationSec > float(tiktokMaxDurationSec):
      r.add(lsSkip, "duration " & $int(f.durationSec) & " s exceeds the " &
            $tiktokMaxDurationSec & " s TikTok limit",
            "make shorter clips with `honeyclip clips`")
  of pInstagram:
    if container.len == 0: r.unverified("container")
    elif container notin ["mp4", "mov"]:
      r.add(lsSkip, "container '" & container & "' is not supported by Instagram Reels",
            "MP4 or MOV; " & ReencodeHint)
    if vcodec.len == 0: r.unverified("video codec")
    elif vcodec notin ["h264", "hevc"]:
      r.add(lsSkip, "video codec '" & vcodec & "' is not supported by Instagram Reels",
            "H.264 or HEVC; " & ReencodeHint)
    if acodec.len > 0 and acodec != "aac":
      r.add(lsSkip, "audio codec '" & acodec & "' is not AAC (Instagram Reels)",
            ReencodeHint)
    if f.audioSampleRate > 48000:
      r.add(lsSkip, "audio sample rate " & $f.audioSampleRate &
            " Hz exceeds 48 kHz (Instagram Reels)", ReencodeHint)
    if f.fps <= 0: r.unverified("frame rate")
    elif f.fps < 23 or f.fps > 60:
      r.add(lsSkip, "frame rate " & formatFloat(f.fps, ffDecimal, 1) &
            " fps is outside 23-60 (Instagram Reels)", ReencodeHint)
    if f.width > 1920:
      r.add(lsSkip, "width " & $f.width & " exceeds 1920 px (Instagram Reels)",
            "use `honeyclip reframe` or re-export at 1080x1920")
    if f.width > 0 and f.height > 0:
      let ar = f.width / f.height
      if ar > 10.0 or ar < 0.01:
        r.add(lsSkip, "aspect ratio " & formatFloat(ar, ffDecimal, 2) &
              ":1 is outside 0.01-10 (Instagram Reels)",
              "use `honeyclip reframe` for vertical video")
    else: r.unverified("aspect ratio")
    if f.durationSec > 0 and (f.durationSec < 3 or f.durationSec > 900):
      r.add(lsSkip, "duration " & $int(f.durationSec) &
            " s is outside 3-900 s (Instagram Reels)",
            "make shorter clips with `honeyclip clips`")
    if sizeMb > 300 or (sizeMb == 300 and f.sizeBytes > 300 * MB):
      r.add(lsSkip, "file is larger than 300 MB (Instagram Reels)",
            "make shorter clips with `honeyclip clips`")
    if f.bitrate > 25_000_000:
      r.add(lsWarn, "video bitrate over 25 Mbps may be rejected (approximate check)",
            ReencodeHint)
  r

proc hasBlocking*(ps: seq[LimitProblem]): bool =
  for x in ps:
    if x.severity == lsSkip: return true

proc formatProblems*(ps: seq[LimitProblem]): seq[string] =
  for x in ps:
    result.add if x.hint.len > 0: x.reason & " (" & x.hint & ")" else: x.reason
