## Media probe adapter: FFmpeg facts about a clip for limit checks (D-17).

import std/os
import ../av
import ../ffmpeg
import ../media
import ./[types, limits]

proc factsFromMedia*(path: string): ClipFacts =
  var mi: MediaInfo
  try:
    mi = initMediaInfo(path)
  except CatchableError:
    raise newException(ValueError, "could not read video: " & extractFilename(path))
  result.path = path
  result.sizeBytes = getFileSize(path)
  result.durationSec = mi.duration
  result.bitrate = mi.bitrate
  result.container = containerFromPath(path)
  if mi.v.len > 0:
    let v = mi.v[0]
    result.width = int(v.width)
    result.height = int(v.height)
    if v.avg_rate.den != 0:
      result.fps = float(v.avg_rate.num) / float(v.avg_rate.den)
    result.videoCodec = normalizeCodec($avcodec_get_name(v.codecId))
  if mi.a.len > 0:
    let a = mi.a[0]
    result.audioCodec = normalizeCodec($avcodec_get_name(a.codecId))
    result.audioSampleRate = int(a.sampleRate)
