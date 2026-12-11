import std/[unittest, os, osproc, strutils]
import ../../src/voice/piper

suite "piper command":
  test "pinned default command":
    let o = PiperOpts(lengthScale: -1, noiseScale: -1, noiseW: -1, sentenceSilence: 0.2)
    check buildPiperCmd("\"C:\\p\\piper.exe\"", "C:\\v\\en_US-lessac-medium.onnx", "C:\\t\\u1.wav", o) ==
      "\"C:\\p\\piper.exe\"" & " -m " & quoteShell("C:\\v\\en_US-lessac-medium.onnx") &
      " -f " & quoteShell("C:\\t\\u1.wav") & " --sentence_silence 0.200"
  test "knobs in order before silence":
    let o = PiperOpts(lengthScale: 0.8, noiseScale: 0.667, noiseW: 0.8, sentenceSilence: 0.2)
    let c = buildPiperCmd("piper", "m.onnx", "o.wav", o)
    check " --length_scale 0.800 --noise_scale 0.667 --noise_w 0.800 --sentence_silence 0.200" in c
  test "no forbidden flags":
    let c = buildPiperCmd("piper", "m.onnx", "o.wav", defaultPiperOpts())
    for bad in ["--input-file", "--output-dir", "--json-input", "--volume"]:
      check bad notin c
  test "install hint":
    check "pip install piper-tts" in piperInstallHint
    check "rhasspy/piper/releases/tag/2023.11.14-2" in piperInstallHint
    check "HONEYCLIP_PIPER" in piperInstallHint

suite "piper options":
  test "speed mapping":
    check speedToLengthScale(1.25) == 0.8
    check speedToLengthScale(0.5) == 2.0
  test "validation":
    check validatePiperOpts(1.0, -1, -1, -1) == ""
    let s = validatePiperOpts(3.0, -1, -1, -1)
    check "--speed" in s and "0.5" in s and "2.0" in s
    check "--length-scale" in validatePiperOpts(1.0, 5.0, -1, -1)
    check "--noise-scale" in validatePiperOpts(1.0, -1, 2.5, -1)
    check "--noise-w" in validatePiperOpts(1.0, -1, -1, -0.5)
    check "use one" in validatePiperOpts(1.2, 0.8, -1, -1)

suite "piper detection":
  setup: delEnv("HONEYCLIP_PIPER")
  teardown: delEnv("HONEYCLIP_PIPER")
  test "override existing file":
    let d = getTempDir() / "honeyclip_t_piper_det"
    createDir(d)
    let f = d / "fakepiper.exe"
    writeFile(f, "x")
    putEnv("HONEYCLIP_PIPER", f)
    check whichPiper() == quoteShell(f)
    removeDir(d)
  test "override missing file":
    putEnv("HONEYCLIP_PIPER", getTempDir() / "no_such_piper_xyz")
    check whichPiper() == ""
    check not isPiperAvailable()
