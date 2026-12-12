## FFmpeg concat demuxer file list generation for intro/outro
##
## This module provides concat list building and validation for adding
## intro/outro clips to processed videos.

import std/[strformat, strutils, os, tempfiles]

type
  ClipProps* = object
    width*, height*: int
    fps*: string          ## rational, e.g. "25/1" or "30000/1001"
    hasAudio*: bool
    sampleRate*, channels*: int
    duration*: float

proc buildJoinGraph*(clips: seq[ClipProps], mainIndex: int): tuple[graph: string, hasAudio: bool] =
  ## filter_complex joining clips (inputs 0..N-1, in order) after normalising
  ## each to the main clip's size, fps, pixel format, sample rate and layout.
  ## Inputs without audio get synthesised silence when any input has audio.
  let m = clips[mainIndex]
  var anyAudio = false
  for c in clips:
    if c.hasAudio: anyAudio = true
  let sr = if m.hasAudio and m.sampleRate > 0: m.sampleRate else: 48000
  let layout = if m.hasAudio and m.channels == 1: "mono" else: "stereo"
  var parts: seq[string] = @[]
  var joined = ""
  for k, c in clips:
    parts.add &"[{k}:v:0]scale={m.width}:{m.height}:force_original_aspect_ratio=decrease," &
      &"pad={m.width}:{m.height}:(ow-iw)/2:(oh-ih)/2,setsar=1,fps={m.fps},format=yuv420p[v{k}]"
    joined.add &"[v{k}]"
    if anyAudio:
      if c.hasAudio:
        parts.add &"[{k}:a:0]aresample={sr},aformat=sample_fmts=fltp:channel_layouts={layout}[a{k}]"
      else:
        parts.add &"anullsrc=r={sr}:cl={layout}:d={formatFloat(c.duration, ffDecimal, 3)}[a{k}]"
      joined.add &"[a{k}]"
  if anyAudio:
    parts.add joined & &"concat=n={clips.len}:v=1:a=1[v][a]"
  else:
    parts.add joined & &"concat=n={clips.len}:v=1:a=0[v]"
  result = (parts.join(";"), anyAudio)

proc validateConcatFiles*(files: seq[string]): seq[string] =
  ## Validate concat file list
  ## Returns list of error messages (empty = valid)
  result = @[]

  for file in files:
    if file != "" and not fileExists(file):
      result.add(&"File not found: {file}")

proc buildConcatList*(introPath, videoPath, outroPath: string, tempDir: string = ""): string =
  ## Build FFmpeg concat demuxer file list
  ## Returns path to temporary concat list file
  ##
  ## File format: each line is "file 'path'" with escaped single quotes
  ## Order: intro (if exists), video (always), outro (if exists)
  let dir = if tempDir.len > 0: tempDir else: getTempDir()
  let tempFile = genTempPath("honeyclip_concat_", ".txt", dir)

  var content = ""

  # Helper to escape single quotes in paths
  proc escapePath(path: string): string =
    result = path.replace("'", "'\\''")

  # Add intro if specified and exists
  if introPath != "" and fileExists(introPath):
    content.add(&"file '{escapePath(introPath)}'\n")

  # Always add video
  content.add(&"file '{escapePath(videoPath)}'\n")

  # Add outro if specified and exists
  if outroPath != "" and fileExists(outroPath):
    content.add(&"file '{escapePath(outroPath)}'\n")

  writeFile(tempFile, content)
  result = tempFile

proc cleanupConcatList*(path: string) =
  ## Remove temporary concat list file
  ## Ignores errors if file doesn't exist
  try:
    if fileExists(path):
      removeFile(path)
  except:
    discard
