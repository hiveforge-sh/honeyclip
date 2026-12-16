#!/usr/bin/env bash
# Generates face test clips into gitignored build/test-media/. Run from repo root.
# Developer tool (not an automated test): only network use is the astronaut PNG when missing.
set -euo pipefail

FFMPEG="${FFMPEG:-ffmpeg}"
FFPROBE="${FFPROBE:-ffprobe}"
OUT=build/test-media
SRC=$OUT/src
PNG=$SRC/astronaut.png
PNG_URL=https://raw.githubusercontent.com/scikit-image/scikit-image/v0.22.0/skimage/data/astronaut.png
PNG_SHA=88431cd9653ccd539741b555fb0a46b61558b301d4110412b5bc28b5e3ea6cb5
# Second speaker (Phase 29, D-10): different real person, public domain.
#   Title:    "Neil Armstrong pose.jpg" - NASA official portrait of Neil A. Armstrong (Apollo 11)
#   NASA photo ID: S69-31741
#   Commons:  https://commons.wikimedia.org/wiki/File:Neil_Armstrong_pose.jpg
#   NASA src: https://www.nasa.gov/images/content/464436main_S69-31741_full.jpg
#   Licence:  public domain (US federal government work, NASA)
#   Size:     5406252 bytes, 3300x4125 JPEG
#   SHA-256:  2acf38e1ed3f9502daedb95cecdd4f69f1626f62241e4ce42a2ba3979b93dee0
PNG_B=$SRC/armstrong.jpg
PNG_B_URL=https://upload.wikimedia.org/wikipedia/commons/0/0d/Neil_Armstrong_pose.jpg
PNG_B_SHA=2acf38e1ed3f9502daedb95cecdd4f69f1626f62241e4ce42a2ba3979b93dee0
FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

mkdir -p "$SRC"
[ -f "$PNG" ] || curl -L --fail -s -o "$PNG" "$PNG_URL"
if [ "$(sha "$PNG")" != "$PNG_SHA" ]; then
  echo "astronaut.png SHA-256 mismatch; deleting" >&2
  rm -f "$PNG"
  exit 1
fi

[ -f "$PNG_B" ] || curl -L --fail -s -A "honeyclip-test-media/1.0" -o "$PNG_B" "$PNG_B_URL"
if [ "$(sha "$PNG_B")" != "$PNG_B_SHA" ]; then
  echo "armstrong.jpg SHA-256 mismatch; deleting" >&2
  rm -f "$PNG_B"
  exit 1
fi

# gen <name> <seconds> <video filter>
gen() {
  local f="$OUT/$1"
  if [ -f "$f" ] && [ "$FORCE" -eq 0 ]; then echo "skip (exists): $f"; return; fi
  "$FFMPEG" -v error -y -loop 1 -framerate 30 -i "$PNG" \
    -f lavfi -i anullsrc=r=48000:cl=stereo -t "$2" -vf "$3" \
    -c:v libx264 -preset veryfast -crf 24 -c:a aac -shortest "$f"
}

VF720="scale=720:720:flags=lanczos,pad=1280:720:(ow-iw)/2:0,noise=alls=8:allf=t,format=yuv420p"
VF4K="scale=2160:2160:flags=lanczos,pad=3840:2160:(ow-iw)/2:0,noise=alls=8:allf=t,format=yuv420p"
gen face720_10s.mp4 10 "$VF720"
gen face4k_20s.mp4 20 "$VF4K"
gen face4k_60s.mp4 60 "$VF4K"
# Astronaut at the RIGHT edge so a centre-biased crop cannot pass (Phase 29, TRACK-05)
VF1080R="scale=1080:1080:flags=lanczos,pad=1920:1080:ow-iw:0,noise=alls=8:allf=t,format=yuv420p"
VF4KR="scale=2160:2160:flags=lanczos,pad=3840:2160:ow-iw:0,noise=alls=8:allf=t,format=yuv420p"
gen face1080r_10s.mp4 10 "$VF1080R"
gen face4kr_10s.mp4 10 "$VF4KR"

# --- Two-speaker clip (Phase 29, TRACK-01): swap at a cut, occlusion, reappearance, close-up ---
# CROP_B: head-and-shoulders square of the 3300x4125 portrait. Derived by running YuNet
# (faces_harness --gpu cpu) on the portrait scaled to 720 high: face centre at (706,194) in the
# 1280x720 frame with the 576-wide portrait offset by 352 -> (354,194) -> x5.729 -> (2028,1111) in
# source pixels, face height 127*5.729 = 728 px. S=2300 puts the face at about 32% of the tile;
# X=2028-S/2, Y=0 (the face is too near the top for a centred square).
CROP_B="crop=2300:2300:878:0"
TS=360; TY=180; S1=80; S2=460; S3=840   # tile size, tile y, slot x positions
CU_X=280; CU_S=720                       # close-up of B
# t0 t1 for the six segments; cuts sit 0.4 s off integer seconds on purpose
T1=6.4; T2=12; T3=16; T4=20.4; T5=24.4; TEND=28
en() { echo "enable='gte(t,$1)*lt(t,$2)'"; }
CLIP2=$OUT/face2speakers_28s.mp4
if [ -f "$CLIP2" ] && [ "$FORCE" -eq 0 ]; then echo "skip (exists): $CLIP2"; else
  "$FFMPEG" -v error -y \
    -f lavfi -i "color=c=0x404040:s=1280x720:r=30:d=$TEND" \
    -loop 1 -framerate 30 -i "$PNG" \
    -loop 1 -framerate 30 -i "$PNG_B" \
    -f lavfi -i anullsrc=r=48000:cl=stereo -t "$TEND" \
    -filter_complex "
      [1:v]scale=$TS:$TS:flags=lanczos,split=4[a1][a2][a3][a4];
      [2:v]$CROP_B,split[b0][bq];
      [b0]scale=$TS:$TS:flags=lanczos,split=3[b1t][b2t][b3t];
      [bq]scale=$CU_S:$CU_S:flags=lanczos[bb];
      [0:v]drawbox=x=0:y=0:w=iw:h=ih:color=0x203050:t=fill:$(en $T1 $T4),
           drawbox=x=0:y=0:w=iw:h=ih:color=0x305020:t=fill:$(en $T4 $T5)[bg];
      [bg][a1]overlay=x=$S1:y=$TY:$(en 0 $T1)[v1];
      [v1][a2]overlay=x=$S3:y=$TY:$(en $T1 $T2)[v2];
      [v2][a3]overlay=x=$S2:y=$TY:$(en $T3 $T4)[v3];
      [v3][a4]overlay=x=$S1:y=$TY:$(en $T5 $TEND)[v4];
      [v4][b1t]overlay=x=$S3:y=$TY:$(en 0 $T1)[v5];
      [v5][b2t]overlay=x=$S1:y=$TY:$(en $T1 $T4)[v6];
      [v6][bb]overlay=x=$CU_X:y=0:$(en $T4 $T5)[v7];
      [v7][b3t]overlay=x=$S3:y=$TY:$(en $T5 $TEND)[v8];
      [v8]drawbox=x=$S3:y=$TY:w=$TS:h=$TS:color=black:t=fill:$(en $T2 $T3),noise=alls=8:allf=t,format=yuv420p[vout]" \
    -map "[vout]" -map 3:a -c:v libx264 -preset veryfast -crf 24 -c:a aac -shortest "$CLIP2" || { rm -f "$CLIP2"; exit 1; }
fi
# Ground truth from the same variables. Rects are SOURCE pixels covering whole tiles.
r() { printf '{"id":"%s","x":%d,"y":%d,"w":%d,"h":%d}' "$1" "$2" "$3" "$4" "$5"; }
{
  printf '{"width":1280,"height":720,"detectHeight":480,"guard":0.6,"cuts":[%s,%s,%s],"segments":[' "$T1" "$T4" "$T5"
  printf '{"t0":0,"t1":%s,"rects":[%s,%s]},' "$T1" "$(r A $S1 $TY $TS $TS)" "$(r B $S3 $TY $TS $TS)"
  printf '{"t0":%s,"t1":%s,"rects":[%s,%s]},' "$T1" "$T2" "$(r A $S3 $TY $TS $TS)" "$(r B $S1 $TY $TS $TS)"
  printf '{"t0":%s,"t1":%s,"rects":[%s]},' "$T2" "$T3" "$(r B $S1 $TY $TS $TS)"
  printf '{"t0":%s,"t1":%s,"rects":[%s,%s]},' "$T3" "$T4" "$(r A $S2 $TY $TS $TS)" "$(r B $S1 $TY $TS $TS)"
  printf '{"t0":%s,"t1":%s,"rects":[%s]},' "$T4" "$T5" "$(r B $CU_X 0 $CU_S $CU_S)"
  printf '{"t0":%s,"t1":%s,"rects":[%s,%s]}' "$T5" "$TEND" "$(r A $S1 $TY $TS $TS)" "$(r B $S3 $TY $TS $TS)"
  printf ']}\n'
} > "$OUT/face2speakers_28s.json"

for f in face720_10s.mp4 face4k_20s.mp4 face4k_60s.mp4 face1080r_10s.mp4 face4kr_10s.mp4 face2speakers_28s.mp4; do
  echo "$OUT/$f $(wc -c < "$OUT/$f") bytes $("$FFPROBE" -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$OUT/$f")"
done
