#!/usr/bin/env bash
# ArcFace re-ID face-stage budget (D-05, TRACK-04).
#   [GPUS="cpu cuda"] [RUNS=3] [HARNESS=build/faces_harness.exe] reid_budget.sh [clip ...]
# Per clip x gpu x mode: one discarded warm-up, RUNS timed runs, median
# face_stage_ms (model open/hash and embedder warm-up are model_open_ms and
# reported apart). Overhead = (arcface - iou) / iou. The bar is hard-coded.
# Run from the repo root with the GPU/model env exported (see 29-VALIDATION.md).
set -uo pipefail

readonly BUDGET_PCT=30
GPUS="${GPUS:-cpu cuda}"
RUNS="${RUNS:-3}"
[ "$RUNS" -ge 3 ] 2>/dev/null || RUNS=3
HARNESS="${HARNESS:-build/faces_harness.exe}"
MODEL="${HONEYCLIP_ARCFACE_MODEL:-$LOCALAPPDATA/honeyclip/models/arcfaceresnet100-8.onnx}"
if [ "$#" -gt 0 ]; then CLIPS=("$@"); else
  CLIPS=(build/test-media/face720_10s.mp4 build/test-media/face2speakers_28s.mp4)
fi
[ -f "$MODEL" ] || { echo "REID_BUDGET: FAIL (bar ${BUDGET_PCT}%) model missing: $MODEL"; exit 1; }
[ -x "$HARNESS" ] || { echo "REID_BUDGET: FAIL (bar ${BUDGET_PCT}%) harness missing: $HARNESS"; exit 1; }
REPORT="build/test-media/reid_budget_report.md"
mkdir -p "$(dirname "$REPORT")"
{
  echo
  echo "## reid_budget $(date '+%F %T') bar=${BUDGET_PCT}% runs=$RUNS"
  echo
  echo "| clip | gpu | iou ms | arcface ms | overhead % | model_open ms (iou/arc) | embedCalls | samples | cutSamples | capSkipped | skippedSmall | backend | verdict |"
  echo "|---|---|---|---|---|---|---|---|---|---|---|---|---|"
} >> "$REPORT"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# field <json> <path>: prints the value of face_stage_ms / model_open_ms / tracking.<k>
field() { python -I -c "
import json,sys
d=json.load(open(sys.argv[1])); k=sys.argv[2]
v=d['tracking'][k[9:]] if k.startswith('tracking.') else d[k]
print(v)" "$1" "$2"; }
median() { sort -n | awk '{a[NR]=$1} END{ if(NR%2) print a[(NR+1)/2]; else print (a[NR/2]+a[NR/2+1])/2 }'; }

fails=()
for clip in "${CLIPS[@]}"; do
  [ -f "$clip" ] || { echo "missing clip $clip"; fails+=("$clip:missing"); continue; }
  for gpu in $GPUS; do
    for mode in iou arcface; do
      if [ "$mode" = iou ]; then margs=(--track iou); else margs=(--arcface "$MODEL"); fi
      "$HARNESS" "$clip" --gpu "$gpu" "${margs[@]}" --out "$TMP/warm.json" >/dev/null 2>&1
      : > "$TMP/$mode.stage"; : > "$TMP/$mode.open"
      for i in $(seq 1 "$RUNS"); do
        "$HARNESS" "$clip" --gpu "$gpu" "${margs[@]}" --out "$TMP/$mode.$i.json" >/dev/null 2>&1 \
          || echo "  harness rc!=0 ($clip $gpu $mode run $i)"
        field "$TMP/$mode.$i.json" face_stage_ms >> "$TMP/$mode.stage"
        field "$TMP/$mode.$i.json" model_open_ms >> "$TMP/$mode.open"
      done
    done
    iou=$(median < "$TMP/iou.stage"); arc=$(median < "$TMP/arcface.stage")
    oi=$(median < "$TMP/iou.open"); oa=$(median < "$TMP/arcface.open")
    J="$TMP/arcface.$RUNS.json"
    ec=$(field "$J" tracking.embedCalls); sm=$(field "$J" tracking.samples)
    cs=$(field "$J" tracking.cutSamples); cap=$(field "$J" tracking.capSkipped)
    ss=$(field "$J" tracking.skippedSmall); be=$(field "$J" tracking.backend)
    ov=$(python -I -c "import sys; i,a=float(sys.argv[1]),float(sys.argv[2]); print('%.1f'%((a-i)/i*100.0))" "$iou" "$arc")
    verdict=PASS
    # a silent CPU fallback in a cuda row invalidates it (T-29-23)
    if [ "$be" != "$gpu" ]; then verdict=INVALID; fails+=("$(basename "$clip")/$gpu:INVALID(backend=$be)")
    elif python -I -c "import sys; sys.exit(0 if float(sys.argv[1])<=float(sys.argv[2]) else 1)" "$ov" "$BUDGET_PCT"; then :
    else verdict=FAIL; fails+=("$(basename "$clip")/$gpu:${ov}%"); fi
    row="| $(basename "$clip") | $gpu | $iou | $arc | $ov | $oi / $oa | $ec | $sm | $cs | $cap | $ss | $be | $verdict |"
    echo "$row" | tee -a "$REPORT"
  done
done
if [ "${#fails[@]}" -eq 0 ]; then echo "REID_BUDGET: PASS (bar ${BUDGET_PCT}%)"; exit 0; fi
echo "REID_BUDGET: FAIL (bar ${BUDGET_PCT}%) ${fails[*]}"; exit 1
