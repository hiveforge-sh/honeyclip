#!/usr/bin/env bash
# Forced ArcFace fallback runs on the real GPU (D-03, TRACK-03).
# Run from the repo root with the GPU/model env exported (see 29-VALIDATION.md).
# Builds build/faces_harness_fault.exe (-d:embedFaultInject) if missing and
# deletes it on exit. Prints one line per case, then REID_FAULT: PASS|FAIL.
set -uo pipefail

CLIP="${CLIP:-build/test-media/face2speakers_28s.mp4}"
GT="${GT:-build/test-media/face2speakers_28s.json}"
MODEL="${HONEYCLIP_ARCFACE_MODEL:-$LOCALAPPDATA/honeyclip/models/arcfaceresnet100-8.onnx}"
NORMAL=build/faces_harness.exe
FAULT=build/faces_harness_fault.exe
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"; rm -f "$FAULT"' EXIT

[ -x "$NORMAL" ] || { echo "REID_FAULT: FAIL missing $NORMAL"; exit 1; }
if [ ! -x "$FAULT" ]; then
  GCC="$HOME/.choosenim/toolchains/mingw64/bin/gcc.exe"
  nim c -d:ssl -d:sslVersion=3-x64 --gcc.exe:"$GCC" --gcc.linkerexe:"$GCC" --path:src \
    -d:enable_vpx -d:enable_svtav1 -d:enable_hevc -d:enable_whisper -d:enable_ml -d:enable_ort \
    -d:embedFaultInject --hints:off -o:"$FAULT" tests/ml/faces_harness.nim > "$TMP/build.log" 2>&1
  while tasklist //FI "IMAGENAME eq nim.exe" 2>/dev/null | grep -q nim.exe; do sleep 3; done
  [ -x "$FAULT" ] || { echo "REID_FAULT: FAIL fault harness build failed"; tail -5 "$TMP/build.log"; exit 1; }
fi

# check <json> <stderr-file> <expectations-json>: prints "ok ..." or "bad: ..." (exit 1).
CHECK='
import json,sys
gt=json.load(open(sys.argv[1])); d=json.load(open(sys.argv[2])); err=open(sys.argv[3],errors="replace").read()
exp=json.loads(sys.argv[4]); t=d["tracking"]
f=gt["height"]/gt["detectHeight"]
def ident(tm,cx,cy):
    for s in gt["segments"]:
        if s["t0"]<=tm<s["t1"]:
            if tm<s["t0"]+gt["guard"]: return ""
            for r in s["rects"]:
                if r["x"]<=cx<r["x"]+r["w"] and r["y"]<=cy<r["y"]+r["h"]: return r["id"]
            return ""
    return ""
obs={}
for fr in d["frames"]:
    for fc in fr["faces"]:
        i=ident(fr["timestamp"],(fc["x"]+fc["width"]/2)*f,(fc["y"]+fc["height"]/2)*f)
        if i and fc.get("trackId",-1)>=0: obs.setdefault(i,[]).append((fr["timestamp"],fc["trackId"]))
sw=0
for i,l in obs.items():
    l.sort(); p=None
    for _,tr in l:
        if p is not None and tr!=p: sw+=1
        p=tr
bad=[]
def need(c,m):
    if not c: bad.append(m)
for k in ("recovered","disabled"):
    if k in exp: need(t[k]==exp[k], "%s=%s want %s"%(k,t[k],exp[k]))
if "backend" in exp: need(t["backend"]==exp["backend"], "backend=%s want %s"%(t["backend"],exp["backend"]))
if "reids_min" in exp: need(t["reids"]>=exp["reids_min"], "reids=%s"%t["reids"])
if "switches" in exp: need(sw==exp["switches"], "switches=%d want %d"%(sw,exp["switches"]))
txt=" | ".join(t["notices"])+" | "+err
for n in exp.get("notices",[]): need(n in txt, "notice missing: "+n)
print(("bad: "+"; ".join(bad)) if bad else "ok", "switches=%d reids=%s backend=%s recovered=%s disabled=%s"%(sw,t["reids"],t["backend"],t["recovered"],t["disabled"]))
print("SW=%d"%sw, file=sys.stderr)
sys.exit(1 if bad else 0)
'
check() { python -I -c "$CHECK" "$GT" "$1" "$2" "$3"; }
switches() { check "$1" "$2" '{}' 2>&1 >/dev/null | sed -n 's/^SW=//p'; }

# references
"$NORMAL" "$CLIP" --gpu cpu --track iou --out "$TMP/ref_iou.json" >/dev/null 2>"$TMP/ref_iou.err"
"$NORMAL" "$CLIP" --gpu cpu --arcface "$MODEL" --out "$TMP/ref_cpu.json" >/dev/null 2>"$TMP/ref_cpu.err"
SW_IOU=$(switches "$TMP/ref_iou.json" "$TMP/ref_iou.err")
SW_CPU=$(switches "$TMP/ref_cpu.json" "$TMP/ref_cpu.err")
echo "reference: IoU-only switches=$SW_IOU, CPU ArcFace switches=$SW_CPU"
fails=()

run_case() { # name exe fault expectations
  local name="$1" exe="$2" fault="$3" exp="$4" rc out
  HONEYCLIP_EMBED_FAULT="$fault" "$exe" "$CLIP" --gpu cuda --arcface "$MODEL" \
    --out "$TMP/$name.json" >/dev/null 2>"$TMP/$name.err"
  rc=$?
  if [ "$rc" -ne 0 ]; then echo "case $name: rc=$rc FAIL"; fails+=("$name:rc=$rc"); return; fi
  out=$(check "$TMP/$name.json" "$TMP/$name.err" "$exp" 2>/dev/null); local c=$?
  echo "case $name: rc=0 $out"
  python -I -c "import json,sys; t=json.load(open(sys.argv[1]))['tracking']; print('  tracking:',json.dumps({k:t[k] for k in ('mode','backend','recovered','disabled','reason','notices','found','reids','embedCalls')}))" "$TMP/$name.json"
  [ "$c" -eq 0 ] || fails+=("$name")
}

run_case unforced "$NORMAL" "" "{\"backend\":\"cuda\",\"recovered\":false,\"disabled\":false,\"reids_min\":1,\"switches\":$SW_CPU}"
run_case open   "$FAULT" open   "{\"backend\":\"cpu\",\"recovered\":true,\"disabled\":false,\"reids_min\":1,\"switches\":$SW_CPU,\"notices\":[\"embedding on CPU\"]}"
run_case warmup "$FAULT" warmup "{\"backend\":\"cpu\",\"recovered\":true,\"disabled\":false,\"reids_min\":1,\"switches\":$SW_CPU,\"notices\":[\"warm-up:\",\"embedding on CPU\"]}"
run_case run    "$FAULT" run    "{\"backend\":\"cpu\",\"recovered\":true,\"disabled\":false,\"reids_min\":1,\"switches\":$SW_CPU,\"notices\":[\"retrying on CPU\"]}"
run_case cpu    "$FAULT" cpu    "{\"disabled\":true,\"switches\":$SW_IOU,\"notices\":[\"continuing with IoU-only tracking\"]}"
# the cpu notice must also be on stderr
grep -q "continuing with IoU-only tracking" "$TMP/cpu.err" || { echo "case cpu: notice not on stderr FAIL"; fails+=("cpu:stderr"); }

if [ "${#fails[@]}" -eq 0 ]; then echo "REID_FAULT: PASS"; exit 0; fi
echo "REID_FAULT: FAIL ${fails[*]}"; exit 1
