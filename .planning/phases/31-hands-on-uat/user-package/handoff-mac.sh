#!/usr/bin/env bash
# Phase 31 hand-off: Mac checks 26-1 (CoreML, Apple Silicon, includes the Mac part of 20-4)
# and 26-2 (Intel Mac notice). Claude never runs this file.
#
# Usage, from a repo checkout on the Mac:
#   bash .planning/phases/31-hands-on-uat/user-package/handoff-mac.sh 26-1 [clip.mp4]
#   bash .planning/phases/31-hands-on-uat/user-package/handoff-mac.sh 26-2 [clip.mp4]
# clip.mp4 is a clip with a visible face (default: $HOME/honeyclip-uat31-clip.mp4).
# Run 26-1 only on Apple Silicon and 26-2 only on an Intel Mac.
# Nothing here needs a key or posts anywhere. Work happens in a throwaway dir that is removed at the end.
set -u
ITEM="${1:-}"
CLIP="${2:-$HOME/honeyclip-uat31-clip.mp4}"
cd "$(dirname "$0")/../../../.." || exit 1
WORK="$(mktemp -d "${TMPDIR:-/tmp}/honeyclip-uat31.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

need_clip() { [ -f "$CLIP" ] || { echo "STOP: clip not found ($CLIP). Pass a clip with a visible face as the 2nd argument."; exit 1; }; }

case "$ITEM" in
26-1)
  [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || { echo "STOP: 26-1 needs an Apple Silicon Mac."; exit 1; }
  need_clip
  echo "== 26-1 step 1: build. Expect: no 'no official build' message; honeyclip builds."
  nimble fetchort && nimble makeml && nimble make || echo "RESULT step 1: FAIL"
  echo "== 26-1 step 2: reframe on a fresh copy. Expect: '[gpu] backend: coreml (Apple Neural Engine/GPU)', exit 0, 9:16 output following the face."
  cp "$CLIP" "$WORK/a.mp4"
  ./honeyclip reframe "$WORK/a.mp4" --gpu coreml --strategy largest-face -o "$WORK/coreml.mp4"; echo "exit: $?"
  echo "== 26-1 step 3: same on another copy with --gpu cpu, then compare. Expect: BACKENDS: PASS"
  cp "$CLIP" "$WORK/b.mp4"
  ./honeyclip reframe "$WORK/b.mp4" --gpu cpu --strategy largest-face -o "$WORK/cpu.mp4"; echo "exit: $?"
  A=cpu B=coreml bash tests/ml/compare_backends.sh
  echo "== 26-1 step 4: timings. Expect: CoreML not slower than CPU (if slower, record it: dynamic-shape model may fall back to CPU inside CoreML, acceptable but write it down)."
  echo "   Read the timing lines printed by compare_backends.sh above."
  echo "== 26-1 step 5: --gpu auto. Expect: '[gpu] backend: coreml (...)'"
  cp "$CLIP" "$WORK/c.mp4"
  ./honeyclip reframe "$WORK/c.mp4" --gpu auto --strategy largest-face -o "$WORK/auto.mp4" 2>&1 | grep -i "\[gpu\]"
  echo "== 20-4 Mac part: preview proxy encoder. Expect: encoder tag mentions h264_videotoolbox (the Windows run used libx264)."
  cp "$CLIP" "$WORK/p.mp4"
  ./honeyclip preview "$WORK/p.mp4" 2>&1 | grep -i "\[gpu\]"
  PROXY="$(ls -t "$WORK"/*proxy* 2>/dev/null | head -1)"
  [ -z "$PROXY" ] && PROXY="$(find "$WORK" "$(dirname "$CLIP")" -name '*proxy*' -newer "$WORK/p.mp4" 2>/dev/null | head -1)"
  if [ -n "$PROXY" ]; then
    ffprobe -v error -select_streams v:0 -show_entries stream=codec_name:stream_tags=encoder -of default=nw=1 "$PROXY"
    strings "$PROXY" | grep -i -E "videotoolbox|libx264" | head -3
    echo "Expect 'codec_name=h264' and an encoder tag or SEI string containing h264_videotoolbox. (If no proxy file was found, the proxy path is printed by preview; run ffprobe/strings on it yourself.)"
  else
    echo "No proxy file found automatically; run: ffprobe -v error -show_entries stream_tags=encoder <proxy file>"
  fi
  echo "== Cleanup: the temp dir $WORK is removed on exit. Record each step as pass/fail in 31-UAT.md Section 4, 26-1."
  ;;
26-2)
  [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = x86_64 ] || { echo "STOP: 26-2 needs an Intel Mac."; exit 1; }
  need_clip
  echo "== 26-2 step 1: nimble fetchort. Expect: prints 'ONNX Runtime has no official build for this platform (Intel macOS or non-x86_64 Linux); honeyclip will use the libfacedetection CPU fallback' and does not fail."
  nimble fetchort; echo "exit: $?"
  echo "== 26-2 step 2: build and run. Expect: '[gpu] backend: none (ONNX Runtime unavailable: ...)', notice 'ONNX face detector unavailable (...); using libfacedetection (CPU)', command finishes, faces found."
  nimble makeml && nimble make
  cp "$CLIP" "$WORK/a.mp4"
  ./honeyclip reframe "$WORK/a.mp4" --strategy largest-face -o "$WORK/out.mp4"; echo "exit: $?"
  echo "== 26-2 step 3: Expect non-zero exit with '--gpu coreml requested but CoreML is unavailable: CoreML is only available on macOS (Apple Silicon)'"
  cp "$CLIP" "$WORK/b.mp4"
  ./honeyclip reframe "$WORK/b.mp4" --gpu coreml -o "$WORK/out2.mp4"; echo "exit: $? (must be non-zero)"
  echo "== Cleanup: the temp dir $WORK is removed on exit. Record each step in 31-UAT.md Section 4, 26-2."
  ;;
*)
  echo "Usage: handoff-mac.sh 26-1|26-2 [clip.mp4]"
  exit 2
  ;;
esac
