#!/usr/bin/env bash
# CLI smoke checks for the --gpu option on the built binary (GPU-03, D-04).
# Run from the repo root: bash tests/ml/cli_gpu_smoke.sh
# EXPECT_CUDA=1 turns the "reframe --gpu cuda" case into a success check.
set -uo pipefail

BIN="${HONEYCLIP:-./honeyclip.exe}"
CLIP="build/test-media/face720_10s.mp4"
export HONEYCLIP_FACE_MODEL="${HONEYCLIP_FACE_MODEL:-$PWD/tests/fixtures/yunet/face_detection_yunet_2026may.onnx}"

[ -x "$BIN" ] || { echo "FAIL: binary $BIN not found"; exit 1; }
[ -f "$CLIP" ] || { echo "FAIL: clip $CLIP not found"; exit 1; }

SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
fails=0
OUT=""
RC=0

# run with the case dir as the input location: $1 = subcommand, rest = options
cmd() {
  local sub=$1; shift
  local d
  d=$(mktemp -d -p "$SCRATCH")
  cp "$CLIP" "$d/in.mp4"
  CASE_DIR="$d"
  OUT=$("$BIN" "$sub" "$d/in.mp4" "$@" 2>&1 | tr -d '\r')
  RC=${PIPESTATUS[0]}
}
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; echo "$OUT" | tail -5 | cut -c1-200; fails=$((fails + 1)); }
has() { printf '%s' "$OUT" | grep -aqF -- "$1"; }

# 1. unknown value
cmd engage --no-transcript --gpu bogus -o "$SCRATCH/x.json"
if [ "$RC" -ne 0 ] && has "Use auto, cuda, coreml or cpu"; then pass "engage --gpu bogus rejected"; else fail "engage --gpu bogus rejected"; fi

# 2. coreml off macOS
cmd engage --no-transcript --gpu coreml -o "$SCRATCH/x.json"
if [ "$RC" -ne 0 ] && has "macOS"; then pass "engage --gpu coreml exits non-zero"; else fail "engage --gpu coreml exits non-zero"; fi

# 3. explicit cpu
cmd engage --no-transcript --gpu cpu -o "$SCRATCH/cpu.json"
if [ "$RC" -eq 0 ] && has "[gpu] backend: cpu (requested)"; then pass "engage --gpu cpu"; else fail "engage --gpu cpu"; fi

# 4. default (auto)
cmd engage --no-transcript -o "$SCRATCH/auto.json"
if [ "$RC" -eq 0 ] && has "[gpu] backend:"; then pass "engage default logs backend"; else fail "engage default logs backend"; fi

# 5. reframe cpu
cmd reframe --gpu cpu --strategy largest-face -o "$SCRATCH/reframed.mp4"
if [ "$RC" -eq 0 ] && [ -s "$SCRATCH/reframed.mp4" ] && has "[gpu] backend: cpu"; then pass "reframe --gpu cpu"; else fail "reframe --gpu cpu"; fi

# 6. reframe cuda
cmd reframe --gpu cuda --strategy largest-face -o "$SCRATCH/reframed_cuda.mp4"
if [ "${EXPECT_CUDA:-0}" = "1" ]; then
  if [ "$RC" -eq 0 ] && has "[gpu] backend: cuda"; then pass "reframe --gpu cuda (CUDA expected)"; else fail "reframe --gpu cuda (CUDA expected)"; fi
else
  if [ "$RC" -ne 0 ] && has "--gpu cuda requested but CUDA is unavailable"; then pass "reframe --gpu cuda unavailable exits non-zero"; else fail "reframe --gpu cuda unavailable exits non-zero"; fi
fi

# 7. help text
for c in engage reframe analyze chapters clips broll; do
  OUT=$("$BIN" "$c" --help 2>&1 | tr -d '\r')
  if has "--gpu"; then pass "$c --help lists --gpu"; else fail "$c --help lists --gpu"; fi
done

echo "failures: $fails"
[ "$fails" -eq 0 ]
