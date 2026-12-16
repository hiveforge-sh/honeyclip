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

for f in face720_10s.mp4 face4k_20s.mp4 face4k_60s.mp4 face1080r_10s.mp4 face4kr_10s.mp4; do
  echo "$OUT/$f $(wc -c < "$OUT/$f") bytes $("$FFPROBE" -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0 "$OUT/$f")"
done
