## faces_harness: run the real faces() pipeline on a clip with a chosen --gpu
## backend and dump per-frame faces + backend/detector/time/peak-memory as JSON.
## Developer tool (no t_ prefix, so `nimble test` does not run it).
##
##   faces_harness <clip> [--gpu auto|cuda|coreml|cpu] [--out <json>]
##                 [--max-queue N] [--keep-cache] [--frames-only]
##
## Unless --keep-cache, the clip is copied into a fresh per-process temp dir
## (so the .honeyclip face cache never lands beside the original) and the dir
## is removed at exit.

import std/[os, json, monotimes, times, strutils, parseopt]
import av, ffmpeg
import analyze/faces
import ml/backend
import ml/detector
import util/peakmem
import util/bar
import log

proc usage() =
  stderr.writeLine "usage: faces_harness <clip> [--gpu auto|cuda|coreml|cpu] " &
    "[--out <json>] [--max-queue N] [--keep-cache] [--frames-only]"

proc main(): int =
  var
    clip, outPath = ""
    gpuStr = "auto"
    maxQueue = 30
    keepCache = false
    framesOnly = false
  for kind, key, val in getopt(shortNoVal = {'h'}, longNoVal = @["keep-cache", "frames-only"]):
    case kind
    of cmdArgument:
      clip = key
    of cmdLongOption, cmdShortOption:
      case key
      of "gpu": gpuStr = val
      of "out": outPath = val
      of "max-queue":
        try: maxQueue = parseInt(val)
        except ValueError:
          stderr.writeLine "bad --max-queue: " & val
          return 2
      of "keep-cache": keepCache = true
      of "frames-only": framesOnly = true
      else:
        usage()
        return 2
    of cmdEnd: discard
  if clip.len == 0 or not fileExists(clip):
    usage()
    return 2

  var params = defaultFaceParams()
  try:
    params.gpu = parseGpuChoice(gpuStr)
  except ValueError as e:
    stderr.writeLine e.msg
    return 2
  params.maxQueueFrames = maxQueue

  var work = clip
  var tmpDir = ""
  if not keepCache:
    tmpDir = getTempDir() / ("hc-harness-" & $getCurrentProcessId())
    createDir(tmpDir)
    work = tmpDir / extractFilename(clip)
    copyFile(clip, work)
  defer:
    if tmpDir.len > 0:
      try: removeDir(tmpDir)
      except OSError: discard

  var container = av.open(work)
  defer: container.close()
  if container.video.len == 0:
    stderr.writeLine "no video stream in " & clip
    return 1
  let tb = container.analysisRate()

  var bar = initBar(BarType.none)
  let t0 = getMonoTime()
  let res = faces(bar, container, work, tb, params)  # exits non-zero on BackendUnavailable
  let elapsedMs = (getMonoTime() - t0).inMilliseconds

  var framesJson = newJArray()
  var faceCount = 0
  for f in res:
    var fa = newJArray()
    for d in f.faces:
      inc faceCount
      fa.add(%*{"x": d.x, "y": d.y, "width": d.width, "height": d.height,
                "confidence": d.confidence})
    framesJson.add(%*{"frameIndex": f.frameIndex, "timestamp": f.timestamp,
                      "faces": fa})

  let backendName = $lastBackendDecision().backend
  let detId = lastDetectorId()
  let peak = peakMemoryBytes()
  let text =
    if framesOnly: pretty(framesJson)
    else:
      pretty(%*{"clip": clip, "gpu": gpuStr, "backend": backendName,
                "detector": detId, "elapsed_ms": elapsedMs,
                "peak_bytes": peak, "queue_bound": clamp(maxQueue, 1, 256),
                "frames": framesJson})
  if outPath.len > 0: writeFile(outPath, text & "\n")
  else: echo text
  stderr.writeLine "harness: frames=" & $res.len & " faces=" & $faceCount &
    " backend=" & backendName & " detector=" & detId &
    " elapsed_ms=" & $elapsedMs & " peak=" & formatMiB(peak)
  0

quit main()
