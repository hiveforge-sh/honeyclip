## vram_probe: run the real faces() pipeline with --gpu cuda and a chosen CUDA
## memory option variant. Developer tool (no t_ prefix, nimble test skips it).
##
##   vram_probe <clip> --variant none|arena|workspace|both|both-limit|production
##              [--limit-mib N]

import std/[os, strutils]
import av, ffmpeg
import analyze/faces
import ml/backend
import ml/detector
import ml/onnx
import util/bar
import log

proc main(): int =
  var clip, variant = ""
  var limitMiB = 512
  var i = 1
  while i <= paramCount():
    let a = paramStr(i)
    if a == "--variant" and i < paramCount():
      variant = paramStr(i + 1); i += 2
    elif a == "--limit-mib" and i < paramCount():
      try: limitMiB = parseInt(paramStr(i + 1))
      except ValueError:
        stderr.writeLine "bad --limit-mib: " & paramStr(i + 1)
        return 2
      i += 2
    elif a.startsWith("--"):
      return 2
    else:
      clip = a; i += 1
  if clip.len == 0 or not fileExists(clip):
    stderr.writeLine "usage: vram_probe <clip> --variant <v> [--limit-mib N]"
    return 2
  let mem =
    case variant
    of "none": NoCudaMemOptions
    of "arena": CudaMemOptions(arenaSameAsRequested: true)
    of "workspace": CudaMemOptions(noMaxConvWorkspace: true)
    of "both": CudaMemOptions(arenaSameAsRequested: true, noMaxConvWorkspace: true)
    of "both-limit": CudaMemOptions(arenaSameAsRequested: true,
                                    noMaxConvWorkspace: true, gpuMemLimitMiB: limitMiB)
    of "production": ProductionCudaMem
    else:
      stderr.writeLine "unknown variant: " & variant
      return 2
  setCudaMemOptions(mem)

  var params = defaultFaceParams()
  params.gpu = gcCuda
  let tmpDir = getTempDir() / ("hc-vramprobe-" & $getCurrentProcessId())
  createDir(tmpDir)
  let work = tmpDir / extractFilename(clip)
  copyFile(clip, work)
  defer:
    try: removeDir(tmpDir)
    except OSError: discard

  var container = av.open(work)
  defer: container.close()
  if container.video.len == 0:
    stderr.writeLine "no video stream in " & clip
    return 1
  let tb = container.analysisRate()
  var bar = initBar(BarType.none)
  let res = faces(bar, container, work, tb, params)

  let d = lastBackendDecision()
  var kv: seq[string]
  for (k, v) in cudaMemKeyValues(mem): kv.add k & "=" & v
  echo "vram_probe variant=" & variant & " backend=" & $d.backend &
    " detector=" & lastDetectorId() & " frames=" & $res.len &
    " keys=" & kv.join(",")
  if d.backend != CUDA or d.fellBack:
    stderr.writeLine "vram_probe: CUDA not used: " & d.reason
    return 3
  0

quit main()
