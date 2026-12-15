#!/usr/bin/env bash
# Whole-GPU VRAM sampler. Per-process VRAM is [N/A] under WDDM, so this
# measures nvidia-smi memory.used on a quiet GPU; close GPU-heavy apps first.
#   vram_before_after.sh --idle <seconds> <label>
#   vram_before_after.sh <label> <runs> <command> [args...]
# Appends a row to build/test-media/vram_report.md.
set -uo pipefail

command -v nvidia-smi >/dev/null 2>&1 || { echo "VRAM: FAIL nvidia-smi not found"; exit 1; }
REPORT="build/test-media/vram_report.md"
mkdir -p "$(dirname "$REPORT")"
if [ ! -f "$REPORT" ]; then
  {
    echo "# VRAM report $(date +%F)"
    echo
    echo "| label | runs | min MiB | median MiB | max MiB | notes |"
    echo "|---|---|---|---|---|---|"
  } > "$REPORT"
fi

sample() {
  nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits -i 0 2>/dev/null \
    | head -n1 | tr -dc '0-9'
}

median() { sort -n | awk '{a[NR]=$1} END{ if(NR%2) print a[(NR+1)/2]; else print int((a[NR/2]+a[NR/2+1])/2) }'; }

if [ "${1:-}" = "--idle" ]; then
  secs="${2:?seconds}"; label="${3:?label}"
  end=$(( $(date +%s) + secs ))
  vals=()
  while [ "$(date +%s)" -lt "$end" ]; do
    v=$(sample); [ -n "$v" ] && vals+=("$v"); sleep 0.1
  done
  n=${#vals[@]}
  min=$(printf '%s\n' "${vals[@]}" | sort -n | head -1)
  max=$(printf '%s\n' "${vals[@]}" | sort -n | tail -1)
  band=$((max - min))
  echo "VRAM idle $label: samples=$n min=$min max=$max band=$band MiB"
  echo "| $label | idle ${secs}s | $min | - | $max | band=$band MiB, samples=$n |" >> "$REPORT"
  exit 0
fi

label="${1:?label}"; runs="${2:?runs}"; shift 2
[ "$#" -ge 1 ] || { echo "usage: $0 <label> <runs> <command> [args...]"; exit 2; }
TMP="$(mktemp -d)"
deltas=(); failures=0
for i in $(seq 1 "$runs"); do
  b=()
  for _ in 1 2 3 4 5; do b+=("$(sample)"); sleep 0.2; done
  base=$(printf '%s\n' "${b[@]}" | median)
  rm -f "$TMP/stop" "$TMP/samples"
  (
    while [ ! -f "$TMP/stop" ]; do sample >> "$TMP/samples"; echo >> "$TMP/samples"; sleep 0.1; done
  ) &
  spid=$!
  "$@" > "$TMP/run$i.out" 2> "$TMP/run$i.err"
  rc=$?
  touch "$TMP/stop"; wait "$spid" 2>/dev/null
  peak=$(grep -a -E '^[0-9]+$' "$TMP/samples" | sort -n | tail -1)
  peak=${peak:-$base}
  d=$((peak - base))
  [ "$rc" -ne 0 ] && { failures=$((failures + 1)); tail -3 "$TMP/run$i.err" | sed 's/^/  stderr: /'; }
  echo "VRAM $label run $i: base=$base peak=$peak delta=$d MiB rc=$rc"
  deltas+=("$d")
  sleep 3
done
min=$(printf '%s\n' "${deltas[@]}" | sort -n | head -1)
max=$(printf '%s\n' "${deltas[@]}" | sort -n | tail -1)
med=$(printf '%s\n' "${deltas[@]}" | median)
echo "VRAM $label: n=$runs min=$min median=$med max=$max MiB (rc failures: $failures)"
echo "| $label | $runs | $min | $med | $max | rc failures=$failures; deltas=${deltas[*]} |" >> "$REPORT"
rm -rf "$TMP"
[ "$failures" -eq 0 ]
