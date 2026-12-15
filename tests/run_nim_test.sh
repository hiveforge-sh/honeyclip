#!/usr/bin/env bash
# Compile one Nim test file with the nimble `test` task flags, wait until the
# compiler is really finished, then run it. Usage:
#   bash tests/run_nim_test.sh tests/ml/t_x.nim [extra nim flags...]
# Why: on this machine `nim c -r` can return while nim.exe keeps compiling, so
# we delete the exe first, compile without -r, wait for nim.exe to exit, run.
set -uo pipefail

FILE="${1:-}"
[ -n "$FILE" ] && [ -f "$FILE" ] || { echo "usage: run_nim_test.sh <file.nim> [nim flags]"; exit 2; }
shift

FLAGS=(-d:ssl)
WIN=0
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) WIN=1 ;; esac
[ "$WIN" = 1 ] && FLAGS+=(-d:sslVersion=3-x64)
[ -z "${DISABLE_VPX:-}" ] && FLAGS+=(-d:enable_vpx)
[ -z "${DISABLE_SVTAV1:-}" ] && FLAGS+=(-d:enable_svtav1)
[ -z "${DISABLE_HEVC:-}" ] && FLAGS+=(-d:enable_hevc)
[ -z "${DISABLE_WHISPER:-}" ] && FLAGS+=(-d:enable_whisper)
[ -f build/lib/libfacedetection.a ] && FLAGS+=(-d:enable_ml)
[ -f build/include/onnxruntime/onnxruntime_c_api.h ] && FLAGS+=(-d:enable_ort)
FLAGS+=(--path:src)
if [ "$WIN" = 1 ]; then
  GCC="$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe"
  FLAGS+=("--gcc.exe:$GCC" "--gcc.linkerexe:$GCC")
  EXE="${FILE%.nim}.exe"
else
  EXE="${FILE%.nim}"
fi

rm -f "$EXE"
nim c "${FLAGS[@]}" "$@" "$FILE" 2>&1 | tail -15

CAP="${RUN_NIM_TEST_WAIT_SECS:-1800}"
if [ "$WIN" = 1 ]; then
  waited=0
  while tasklist //FI "IMAGENAME eq nim.exe" 2>/dev/null | grep -qi "nim.exe"; do
    if [ "$waited" -ge "$CAP" ]; then
      echo "RUN_NIM_TEST: FAIL nim.exe still running after ${waited}s (hung compile?)" >&2
      echo "RUN_NIM_TEST: FAIL nim.exe still running after ${waited}s (hung compile?)"
      exit 1
    fi
    sleep 2; waited=$((waited + 2))
  done
fi
[ -f "$EXE" ] || { echo "RUN_NIM_TEST: FAIL no binary"; exit 1; }

OUT="$(mktemp)"
"./$EXE" > "$OUT" 2>&1
rc=$?
cat "$OUT"
okTok="[OK]"; failTok="[FAILED]"
ok=$(grep -a -c -F "$okTok" "$OUT")
failed=$(grep -a -c -F "$failTok" "$OUT")
rm -f "$OUT"
echo "RUN_NIM_TEST: rc=$rc ok=$ok failed=$failed"
exit $rc
