#!/usr/bin/env bash
# In-container Linux proof of the Phase 26 ML wiring (CPU only). Run by run-linux-ml.sh.
set -uo pipefail
cd /src
PASS=0; TOTAL=0
ok()   { PASS=$((PASS+1)); TOTAL=$((TOTAL+1)); echo "[PASS] $1"; }
bad()  { TOTAL=$((TOTAL+1)); echo "[FAIL] $1"; }
CLIP=/src/test-media/face720_10s.mp4
H=/src/build/faces_harness

# (a) tests/ml
for f in tests/ml/t_*.nim; do
  out=$(nim c -d:ssl -d:enable_ort --path:src -r "$f" 2>&1 | tail -15)
  echo "--- $f"; echo "$out" | tail -6
  case "$(basename "$f")" in
    t_libfd.nim|t_cuda_parity.nim|t_modelcache_live.nim)
      if echo "$out" | grep -q "SKIP" && ! echo "$out" | grep -q "FAILED\|Error:"; then ok "$f (SKIP expected)"; else bad "$f"; fi ;;
    *)
      if echo "$out" | grep -q "\[OK\]" && ! echo "$out" | grep -q "FAILED\|Error:\|\[FAIL"; then ok "$f"; else bad "$f"; fi ;;
  esac
done

echo "--- fps filter / libavfilter"
if command -v ffmpeg >/dev/null 2>&1; then
  echo "avfilter fps present: $(ffmpeg -hide_banner -filters 2>/dev/null | grep -c ' fps ')"
  ffmpeg -version | head -1
else
  echo "ffmpeg CLI absent; libavfilter: $(pkg-config --modversion libavfilter)"
fi

# (b)
echo "--- (b) harness --gpu auto"
B=$($H $CLIP --gpu auto 2>&1); RCB=$?; echo "$B" | tail -12
FR=$(echo "$B" | sed -n 's/.*harness: frames=\([0-9]*\).*/\1/p' | tail -1)
FC=$(echo "$B" | sed -n 's/.*harness: frames=[0-9]* faces=\([0-9]*\).*/\1/p' | tail -1)
if [ $RCB -eq 0 ] && echo "$B" | grep -q "\[gpu\] backend: cpu (CUDA unavailable:" \
   && echo "$B" | grep -q "detector=yunet-2026may-s0.6-n0.3" \
   && [ "${FR:-0}" -ge 8 ] && [ "${FR:-0}" -le 12 ] && [ "${FC:-0}" -gt 0 ]; then
  ok "(b) auto -> cpu fallback, frames=$FR faces=$FC"; else bad "(b) auto fallback frames=${FR:-?} faces=${FC:-?}"; fi

# (c)
echo "--- (c) --max-queue 2"
C=$($H $CLIP --gpu auto --max-queue 2 2>&1); RCC=$?; echo "$C" | tail -8
FR2=$(echo "$C" | sed -n 's/.*harness: frames=\([0-9]*\).*/\1/p' | tail -1)
MK=$(echo "$C" | sed -n 's/.*max \([0-9]*\) in flight.*/\1/p' | tail -1)
if [ $RCC -eq 0 ] && [ -n "$MK" ] && [ "$MK" -le 2 ] && [ "$FR2" = "$FR" ]; then ok "(c) max in flight=$MK frames=$FR2"; else bad "(c) max in flight=${MK:-?} frames=${FR2:-?}"; fi

# (d)
$H $CLIP --gpu cpu --frames-only > /tmp/d_cpu.txt 2>/dev/null
$H $CLIP --gpu auto --frames-only > /tmp/d_auto.txt 2>/dev/null
if [ -s /tmp/d_cpu.txt ] && cmp -s /tmp/d_cpu.txt /tmp/d_auto.txt; then ok "(d) frames-only cpu == auto"; else bad "(d) frames-only cpu == auto"; fi

# (e)
$H $CLIP --gpu cuda >/tmp/e.txt 2>&1; RCE=$?
tail -3 /tmp/e.txt
if [ $RCE -ne 0 ]; then ok "(e) --gpu cuda exits non-zero ($RCE)"; else bad "(e) --gpu cuda exits non-zero"; fi

# (f)
mkdir -p /tmp/r && cp $CLIP /tmp/r/face720_10s.mp4
F=$(./honeyclip reframe /tmp/r/face720_10s.mp4 --strategy largest-face --gpu auto -o /tmp/r/out.mp4 2>&1); RCF=$?
echo "$F" | tail -12
if [ $RCF -eq 0 ] && [ -s /tmp/r/out.mp4 ] && echo "$F" | grep -q "\[gpu\] backend:"; then ok "(f) reframe largest-face"; else bad "(f) reframe largest-face rc=$RCF"; fi

# (g)
G=$(HONEYCLIP_ORT_DIR=/nonexistent $H $CLIP --gpu auto 2>&1); RCG=$?
echo "$G" | tail -6
if [ $RCG -eq 0 ] && echo "$G" | grep -q "face detection is disabled"; then ok "(g) ORT missing -> disabled"; else bad "(g) ORT missing rc=$RCG"; fi

# (h) informational: engage on Linux
echo "--- (h) engage (informational)"
./honeyclip engage /tmp/r/face720_10s.mp4 2>&1 | tail -8; echo "engage rc=${PIPESTATUS[0]}"

echo "LINUX-ML: $PASS/$TOTAL checks passed"
[ "$PASS" -eq "$TOTAL" ]
