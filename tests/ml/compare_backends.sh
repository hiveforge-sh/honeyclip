#!/usr/bin/env bash
# Compare two face-detection backends frame by frame (D-15) and print timings.
# Run from the repo root: A=cpu B=cuda bash tests/ml/compare_backends.sh
# Self-test before CUDA exists: A=cpu B=cpu (must PASS).
set -uo pipefail

A="${A:-cpu}"
B="${B:-cuda}"
MEDIA="build/test-media"
OUT="$MEDIA/parity"
export HONEYCLIP_FACE_MODEL="${HONEYCLIP_FACE_MODEL:-$PWD/tests/fixtures/yunet/face_detection_yunet_2026may.onnx}"
export HONEYCLIP_ORT_DIR="${HONEYCLIP_ORT_DIR:-$PWD/build/lib/ort}"

GCC="$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe"
NIMFLAGS=(-d:ssl -d:sslVersion=3-x64 "--gcc.exe:$GCC" "--gcc.linkerexe:$GCC" --path:src)
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) EXE=.exe ;; *) EXE=""; NIMFLAGS=(-d:ssl --path:src) ;; esac
HARNESS="build/faces_harness$EXE"
COMPARE="build/compare_faces$EXE"

if [ ! -x "$HARNESS" ]; then
  nim c "${NIMFLAGS[@]}" -d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper \
    -d:enable_ml -d:enable_ort -o:"$HARNESS" tests/ml/faces_harness.nim 2>&1 | tail -3
fi
if [ ! -x "$COMPARE" ]; then
  nim c "${NIMFLAGS[@]}" -o:"$COMPARE" tests/ml/compare_faces.nim 2>&1 | tail -3
fi
[ -x "$HARNESS" ] && [ -x "$COMPARE" ] || { echo "BACKENDS: FAIL harness/compare tools not built"; exit 1; }

mkdir -p "$OUT"
fail=""
for clip in face720_10s face4k_20s; do
  src="$MEDIA/$clip.mp4"
  [ -f "$src" ] || { fail="$fail; missing $src"; continue; }
  ok=1
  for side in A B; do
    be="${!side}"
    # the harness copies the clip into a fresh temp dir itself (no cache reuse)
    if ! "$HARNESS" "$src" --gpu "$be" --out "$OUT/$clip.$side.$be.json" 2>"$OUT/$clip.$side.$be.err"; then
      echo "--- $clip --gpu $be failed:"; tr -d '\r' < "$OUT/$clip.$side.$be.err" | tail -5
      fail="$fail; $clip backend '$be' failed: $(tr -d '\r' < "$OUT/$clip.$side.$be.err" | grep -a '[^[:space:]]' | tail -1 | sed -E 's/^ +//' | cut -c1-160)"
      ok=0
    fi
  done
  [ "$ok" = 1 ] || continue
  echo "== $clip: $A vs $B"
  if ! "$COMPARE" "$OUT/$clip.A.$A.json" "$OUT/$clip.B.$B.json"; then
    fail="$fail; $clip mismatches"
  fi
done

if [ -z "$fail" ]; then echo "BACKENDS: PASS"; exit 0; fi
echo "BACKENDS: FAIL ${fail#; }"; exit 1
