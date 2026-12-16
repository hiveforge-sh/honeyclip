## Encoder choice for the ffmpeg brand passes (captions, watermark,
## intro/outro) by output container, so a pass never falls back to a
## container default such as mpeg4 at ~200 kb/s for .avi or mpeg2video for
## .ts, and never puts H.264/AAC into WebM (WR-13).

import std/[os, strutils]

const BrandContainers* = [".mp4", ".mov", ".m4v", ".mkv", ".ts", ".avi", ".webm"]
  ## Output extensions the brand passes can write. Anything else (e.g. .wmv)
  ## is refused by batch validation before any file is processed. .flv is not
  ## supported (D-06): the bundled FFmpeg build has no flv muxer. .flv stays a
  ## valid *input*; set outputFormat to one of these containers to brand it.

proc containerExt(path: string): string = splitFile(path).ext.toLowerAscii()

proc brandContainerOk*(path: string): bool =
  containerExt(path) in BrandContainers

proc brandContainerList*(): string =
  ## The supported containers for messages, built from BrandContainers so the
  ## text cannot drift: "mp4, mov, m4v, mkv, ts, avi or webm".
  var names: seq[string]
  for c in BrandContainers:
    names.add c[1 .. ^1]
  if names.len == 1:
    return names[0]
  names[0 ..< names.high].join(", ") & " or " & names[^1]

proc videoEncodeArgs*(path: string): seq[string] =
  ## VP9 for WebM; H.264 for every other supported container. Explicit
  ## quality (CRF) and 4:2:0 so the result plays everywhere.
  case containerExt(path)
  of ".webm":
    @["-c:v", "libvpx-vp9", "-crf", "30", "-b:v", "0", "-row-mt", "1",
      "-pix_fmt", "yuv420p"]
  else:
    @["-c:v", "libx264", "-crf", "18", "-preset", "medium", "-pix_fmt", "yuv420p"]

proc audioEncodeArgs*(path: string): seq[string] =
  ## Opus for WebM; AAC for every other supported container.
  case containerExt(path)
  of ".webm": @["-c:a", "libopus", "-b:a", "128k"]
  else: @["-c:a", "aac", "-b:a", "192k"]
