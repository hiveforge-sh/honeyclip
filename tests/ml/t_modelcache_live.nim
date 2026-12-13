## Opt-in live smoke test: only runs with HONEYCLIP_TEST_NETWORK=1.
## Never fetches ArcFace.
import std/[unittest, os, random]
import ml/modelcache

if getEnv("HONEYCLIP_TEST_NETWORK") != "1":
  echo "SKIP: live model download (set HONEYCLIP_TEST_NETWORK=1)"
else:
  suite "modelcache live":
    test "YuNet downloads and verifies":
      randomize()
      let tmp = getTempDir() / ("hc-models-live-" & $rand(1_000_000_000))
      createDir(tmp)
      putEnv("HONEYCLIP_MODELS_DIR", tmp)
      defer:
        delEnv("HONEYCLIP_MODELS_DIR")
        removeDir(tmp)
      let r = ensureModel(YuNetSpec, true, realModelDownload)
      check r.ok
      check r.downloaded
