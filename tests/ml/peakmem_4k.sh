#!/usr/bin/env bash
# 4K peak-memory measurement for engage and reframe (D-18, success criterion 4).
# Run from the repo root: bash tests/ml/peakmem_4k.sh
# Env: HONEYCLIP (binary), GPU (auto|cuda|coreml|cpu), HONEYCLIP_FACE_MODEL.
# Writes build/test-media/peakmem_report.md and prints PEAKMEM: PASS / FAIL.
set -uo pipefail

BIN="${HONEYCLIP:-./honeyclip.exe}"
GPU="${GPU:-auto}"
MEDIA="build/test-media"
REPORT="$MEDIA/peakmem_report.md"
export HONEYCLIP_FACE_MODEL="${HONEYCLIP_FACE_MODEL:-$PWD/tests/fixtures/yunet/face_detection_yunet_2026may.onnx}"

[ -x "$BIN" ] || { echo "PEAKMEM: FAIL binary $BIN not found"; exit 1; }
for c in face4k_20s face4k_60s; do
  [ -f "$MEDIA/$c.mp4" ] || { echo "PEAKMEM: FAIL missing $MEDIA/$c.mp4 (run tests/ml/make_test_media.sh)"; exit 1; }
done

ROOT=$(mktemp -d)
trap 'rm -rf "$ROOT"' EXIT

declare -A PEAK BOUND POOL INFL SECS
ROWS=""
fail=""

run_one() { # $1 label, $2 clip
  local label=$1 clip=$2 d start end log
  d=$(mktemp -d -p "$ROOT")
  cp "$MEDIA/$clip.mp4" "$d/in.mp4"
  start=$(date +%s)
  if [ "$label" = engage ]; then
    "$BIN" engage "$d/in.mp4" --no-transcript --gpu "$GPU" -o "$d/out.json" >"$d/log.txt" 2>&1
  else
    "$BIN" reframe "$d/in.mp4" --strategy largest-face --gpu "$GPU" -o "$d/out.mp4" >"$d/log.txt" 2>&1
  fi
  local rc=$?
  end=$(date +%s)
  log=$(tr -d '\r' < "$d/log.txt")
  local line
  line=$(printf '%s\n' "$log" | grep -a "Face detection: peak memory" | tail -1)
  if [ "$rc" -ne 0 ] || [ -z "$line" ]; then
    fail="$fail; $label $clip rc=$rc (no peak line?)"
    printf '%s\n' "$log" | tail -5
    return
  fi
  local k="$label/$clip"
  PEAK[$k]=$(printf '%s' "$line" | sed -E 's/.*peak memory ([0-9.]+) MiB.*/\1/')
  BOUND[$k]=$(printf '%s' "$line" | sed -E 's/.*queue bound ([0-9]+) frames.*/\1/')
  POOL[$k]=$(printf '%s' "$line" | sed -E 's/.*frames, ([0-9.]+) MiB pool.*/\1/')
  INFL[$k]=$(printf '%s' "$line" | sed -E 's/.*max ([0-9]+) in flight.*/\1/')
  SECS[$k]=$((end - start))
  ROWS="$ROWS| $label | $clip | ${PEAK[$k]} | ${BOUND[$k]} | ${POOL[$k]} | ${INFL[$k]} | ${SECS[$k]} |"$'\n'
  rm -rf "$d"
}

for label in engage reframe; do
  for clip in face4k_20s face4k_60s; do
    echo "running $label $clip ..." >&2
    run_one "$label" "$clip"
  done
done

TABLE="| command | clip | peak MiB | queue bound | pool MiB | max in flight | seconds |
|---|---|---|---|---|---|---|
$ROWS"
printf '%s' "$TABLE" | tee "$REPORT"

for label in engage reframe; do
  a=${PEAK[$label/face4k_20s]:-}; b=${PEAK[$label/face4k_60s]:-}
  if [ -z "$a" ] || [ -z "$b" ]; then continue; fi
  if ! awk -v a="$a" -v b="$b" 'BEGIN{exit !(b <= 1.15 * a)}'; then
    fail="$fail; $label growth: 60s $b MiB > 1.15 x 20s $a MiB"
  fi
  for clip in face4k_20s face4k_60s; do
    k="$label/$clip"
    [ -n "${INFL[$k]:-}" ] && [ "${INFL[$k]}" -gt "${BOUND[$k]}" ] && fail="$fail; $k in flight ${INFL[$k]} > bound ${BOUND[$k]}"
  done
done

if [ -z "$fail" ]; then echo "PEAKMEM: PASS"; exit 0; fi
echo "PEAKMEM: FAIL ${fail#; }"; exit 1
