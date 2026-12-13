import std/[unittest, os, strutils, random]
import ml/modelcache

const fixture = "tests/fixtures/yunet/face_detection_yunet_2026may.onnx"

var tmp: string

proc testSpec(): ModelSpec =
  ModelSpec(name: YuNetSpec.name, url: "https://example.invalid/m.onnx",
            sha256: YuNetSpec.sha256, size: YuNetSpec.size,
            envOverride: "HONEYCLIP_FACE_MODEL")

proc goodDownload(url, dest: string): bool =
  copyFile(fixture, dest)
  true

proc forbiddenDownload(url, dest: string): bool =
  checkpoint "download must not be called"
  fail()
  false

proc badBytesDownload(url, dest: string): bool =
  writeFile(dest, "not a model")
  true

proc failingDownload(url, dest: string): bool =
  lastModelDownloadError = "timeout"
  false

suite "modelcache":
  setup:
    randomize()
    tmp = getTempDir() / ("hc-models-" & $rand(1_000_000_000))
    createDir(tmp)
    putEnv("HONEYCLIP_MODELS_DIR", tmp)
    delEnv("HONEYCLIP_MODELS_URL")
    delEnv("HONEYCLIP_FACE_MODEL")
  teardown:
    delEnv("HONEYCLIP_MODELS_DIR")
    delEnv("HONEYCLIP_MODELS_URL")
    delEnv("HONEYCLIP_FACE_MODEL")
    removeDir(tmp)

  test "modelsDir honours HONEYCLIP_MODELS_DIR":
    check modelsDir() == tmp

  test "modelsDir default ends with honeyclip/models":
    delEnv("HONEYCLIP_MODELS_DIR")
    let d = modelsDir().replace('\\', '/')
    check d.endsWith("honeyclip/models")

  test "modelUrl default and override":
    check modelUrl(testSpec()) == "https://example.invalid/m.onnx"
    putEnv("HONEYCLIP_MODELS_URL", "http://127.0.0.1:9/m/")
    check modelUrl(testSpec()) == "http://127.0.0.1:9/m/" & YuNetSpec.name

  test "modelUrl rejects lookalike and non-http schemes":
    putEnv("HONEYCLIP_MODELS_URL", "http://localhost.evil.com")
    expect ValueError: discard modelUrl(testSpec())
    putEnv("HONEYCLIP_MODELS_URL", "ftp://x")
    expect ValueError: discard modelUrl(testSpec())

  test "pins are well formed and fixture matches":
    check sha256File(fixture) == YuNetSpec.sha256
    for s in [YuNetSpec.sha256, ArcFaceSpec.sha256]:
      check s.len == 64
      for c in s: check c in {'0'..'9', 'a'..'f'}

  test "download then cache hit without network":
    let r = ensureModel(testSpec(), true, goodDownload)
    check r.ok
    check r.downloaded
    check fileExists(tmp / YuNetSpec.name)
    check not fileExists(tmp / YuNetSpec.name & ".part")
    let r2 = ensureModel(testSpec(), true, forbiddenDownload)
    check r2.ok
    check not r2.downloaded

  test "wrong bytes -> checksum mismatch, nothing left":
    let r = ensureModel(testSpec(), true, badBytesDownload)
    check not r.ok
    check "checksum mismatch" in r.err
    check not fileExists(tmp / YuNetSpec.name)
    check not fileExists(tmp / YuNetSpec.name & ".part")

  test "download failure reports reason":
    let r = ensureModel(testSpec(), true, failingDownload)
    check not r.ok
    check "download failed" in r.err
    check "timeout" in r.err
    check not fileExists(tmp / YuNetSpec.name & ".part")

  test "corrupt cached file is replaced":
    writeFile(tmp / YuNetSpec.name, "corrupt")
    let r = ensureModel(testSpec(), true, goodDownload)
    check r.ok
    check r.downloaded
    check sha256File(tmp / YuNetSpec.name) == YuNetSpec.sha256

  test "allowDownload=false with empty cache":
    let r = ensureModel(testSpec(), false, forbiddenDownload)
    check not r.ok
    check "not in the model cache" in r.err

  test "env override: existing file skips download":
    putEnv("HONEYCLIP_FACE_MODEL", fixture)
    let r = ensureModel(testSpec(), true, forbiddenDownload)
    check r.ok
    check not r.downloaded
    check r.path == absolutePath(fixture)

  test "env override: missing file errors":
    putEnv("HONEYCLIP_FACE_MODEL", tmp / "nope.onnx")
    let r = ensureModel(testSpec(), true, forbiddenDownload)
    check not r.ok
    check "HONEYCLIP_FACE_MODEL" in r.err
