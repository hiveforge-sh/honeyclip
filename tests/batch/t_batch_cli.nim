import std/[unittest, strutils]
import ../../src/cmds/batch
import ../../src/batch/templates

suite "batch args":
  test "full parse":
    let (a, c, _) = parseBatchArgs(@["in", "-t", "t.toml", "-j", "2", "--check"])
    check c == 0 and a.inputPath == "in" and a.templatePath == "t.toml"
    check a.jobs == 2 and a.check
  test "missing values":
    let t = parseBatchArgs(@["in", "-t"])
    check t.code == 2 and "--template requires a file" in t.msg
    check parseBatchArgs(@["in", "-o"]).code == 2
    check parseBatchArgs(@["in", "-j"]).code == 2
  test "bad jobs and extra positional":
    let j = parseBatchArgs(@["in", "-t", "t", "-j", "x"])
    check j.code == 2 and "--jobs" in j.msg
    check parseBatchArgs(@["in", "-t", "t", "-j", "-3"]).code == 2
    check parseBatchArgs(@["in", "other"]).code == 2

suite "batch gpu args":
  test "gpu flags":
    let (a, c, _) = parseBatchArgs(@["in", "-t", "t.toml", "--gpu", "cuda", "--gpu-workers", "2"])
    check c == 0 and a.gpu == "cuda" and a.gpuWorkers == 2
    let d = parseBatchArgs(@["in", "-t", "t.toml"])
    check d.args.gpu == "" and d.args.gpuWorkers == -1
    let b = parseBatchArgs(@["in", "--gpu", "bogus"])
    check b.code == 2 and "Use auto, cuda, coreml or cpu" in b.msg
    check parseBatchArgs(@["in", "--gpu"]).code == 2
    check parseBatchArgs(@["in", "--gpu-workers", "-1"]).code == 2
    check parseBatchArgs(@["in", "--gpu-workers", "x"]).code == 2
    let z = parseBatchArgs(@["in", "--gpu-workers", "0"])
    check z.code == 0 and z.args.gpuWorkers == 0

suite "planSteps":
  test "plain edit":
    check planSteps(BatchTemplate(edit: "audio")) == @["edit"]
  test "full brand":
    var t = BatchTemplate(edit: "audio", engage: "50", noFaces: true, noTranscript: true)
    t.brand.captionStyle.enabled = true
    t.brand.captionStyle.preset = "tiktok"
    t.brand.watermark.enabled = true
    t.brand.watermark.position = "bottom-right"
    t.brand.introOutro.introPath = "i.mp4"
    check planSteps(t) == @["engage pre-step (no faces, no transcript)", "edit",
      "captions (tiktok)", "watermark (bottom-right)", "intro/outro join"]
  test "nle":
    var t = BatchTemplate(edit: "audio", outputFormat: "premiere")
    t.brand.watermark.enabled = true
    check planSteps(t) == @["edit (export premiere)"]

suite "formatPlan":
  test "contents":
    let t = BatchTemplate(edit: "audio", outputSuffix: "_e")
    let s = formatPlan(@["in/a.mp4"], t, "in", "out", @["youtube"])
    check "in/a.mp4" in s and "_e" in s and "Steps:" in s and "Post: youtube" in s
    check "Post:" notin formatPlan(@["in/a.mp4"], t, "in", "out", @[])
