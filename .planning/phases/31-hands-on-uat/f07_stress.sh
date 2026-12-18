#!/usr/bin/env bash
# F-07 reframe stress driver (31-13, reused by 31-15).
# Run from the honeyclip checkout root (Linux), e.g. /home/uat/honeyclip.
#
#   f07_stress.sh run <cuda|cpu> <runs> <outdir> [--wrap]
#       Fresh copy of build/test-media/face4k_20s.mp4 per run, then
#       ./honeyclip reframe in.mp4 --strategy largest-face --gpu <backend>.
#       --wrap points HONEYCLIP_FFMPEG at <outdir>/ffwrap.sh, which saves the
#       run's crop.cmd and ffmpeg arguments and then execs the real ffmpeg.
#       Without --wrap the product path is untouched.
#       Prints STRESS <backend>: <runs> runs, <failed> failed / FAILED: ...
#   f07_stress.sh replay <rundir> <runs> [extra ffmpeg args...]
#       Replays <rundir>/crop.cmd + ffargs.txt with ffmpeg alone (F07_FFMPEG,
#       default /usr/bin/ffmpeg). Extra args go before -i (e.g.
#       -filter_threads 1, -threads 1).
#       Prints REPLAY <rundir>: <runs> runs, <failed> failed
#   f07_stress.sh check <rundir>...
#       Validates every crop.cmd line against the strict sendcmd grammar and
#       the crop geometry from ffargs.txt.
set -u

MEDIA=${F07_MEDIA:-build/test-media/face4k_20s.mp4}
REAL_FF=${F07_FFMPEG:-/usr/bin/ffmpeg}
SRC_W=${F07_SRC_W:-3840}
SRC_H=${F07_SRC_H:-2160}

die() { echo "f07_stress: $*" >&2; exit 2; }

write_wrapper() {
  local w=$1
  cat > "$w" <<'WRAP'
#!/usr/bin/env bash
# Saves crop.cmd and the argument list of the reframe ffmpeg call, then runs
# the real ffmpeg with identical arguments and returns its exit code.
if [ -f crop.cmd ] && [ -n "${F07_RUN:-}" ]; then
  cp crop.cmd "$F07_RUN/crop.cmd"
  printf '%q ' "$@" > "$F07_RUN/ffargs.txt"
  printf '\n' >> "$F07_RUN/ffargs.txt"
  pwd > "$F07_RUN/ffcwd.txt"
fi
/usr/bin/ffmpeg "$@"
rc=$?
[ -n "${F07_RUN:-}" ] && echo "$rc" > "$F07_RUN/ffrc.txt"
exit $rc
WRAP
  chmod 755 "$w"
}

cmd_run() {
  local backend=$1 runs=$2 outdir=$3 wrap=${4:-}
  case $backend in cuda|cpu) ;; *) die "backend must be cuda or cpu";; esac
  [ -f "$MEDIA" ] || die "missing $MEDIA"
  [ -x ./honeyclip ] || die "run from the honeyclip checkout (no ./honeyclip)"
  mkdir -p "$outdir"
  outdir=$(cd "$outdir" && pwd)
  local hc=$PWD/honeyclip
  if [ "$wrap" = "--wrap" ]; then
    write_wrapper "$outdir/ffwrap.sh"
  fi
  local failed=0 ids=() i rd rc
  for ((i = 1; i <= runs; i++)); do
    rd=$outdir/$backend-$i
    rm -rf "$rd"; mkdir -p "$rd"
    cp "$MEDIA" "$rd/in.mp4"
    if [ "$wrap" = "--wrap" ]; then
      (cd "$rd" && HONEYCLIP_FFMPEG="$outdir/ffwrap.sh" F07_RUN="$rd" \
        "$hc" reframe in.mp4 --strategy largest-face --gpu "$backend" \
        -o out.mp4 > log.txt 2>&1 < /dev/null)
    else
      (cd "$rd" && "$hc" reframe in.mp4 --strategy largest-face \
        --gpu "$backend" -o out.mp4 > log.txt 2>&1 < /dev/null)
    fi
    rc=$?
    echo "$rc" > "$rd/rc.txt"
    if [ "$rc" -ne 0 ]; then
      failed=$((failed + 1)); ids+=("$backend-$i")
      echo "[$backend run $i] rc=$rc"
      grep -E 'Parsed_crop|exit code|Eval' "$rd/log.txt"
    else
      rm -f "$rd/in.mp4" "$rd/out.mp4"
    fi
  done
  echo "STRESS $backend: $runs runs, $failed failed"
  if [ ${#ids[@]} -eq 0 ]; then echo "FAILED: none"; else echo "FAILED: ${ids[*]}"; fi
}

cmd_replay() {
  local rd=$1 runs=$2; shift 2
  local extra=("$@")
  [ -s "$rd/crop.cmd" ] || die "no crop.cmd in $rd"
  [ -s "$rd/ffargs.txt" ] || die "no ffargs.txt in $rd"
  local media; media=$(cd "$(dirname "$MEDIA")" && pwd)/$(basename "$MEDIA")
  local tmp; tmp=$(mktemp -d /tmp/f07_replay.XXXXXX)
  cp "$rd/crop.cmd" "$tmp/crop.cmd"
  # Rebuild the argument list: -i <media>, last arg -> temp output.
  local -a saved
  eval "saved=( $(cat "$rd/ffargs.txt") )"
  local -a args=() n=${#saved[@]} k
  for ((k = 0; k < n; k++)); do
    if [ "${saved[k]}" = "-i" ]; then
      args+=("${extra[@]}" -i "$media"); k=$((k + 1))
    elif [ "$k" -eq $((n - 1)) ]; then
      args+=("$tmp/out.mp4")
    else
      args+=("${saved[k]}")
    fi
  done
  echo "replay args: $(printf '%q ' "${args[@]}")"
  echo "replay ffmpeg: $REAL_FF ($("$REAL_FF" -version < /dev/null 2>/dev/null | head -1))"
  local failed=0 codes=() i rc
  for ((i = 1; i <= runs; i++)); do
    (cd "$tmp" && "$REAL_FF" -hide_banner -loglevel error "${args[@]}" \
      > "$tmp/err.txt" 2>&1 < /dev/null)
    rc=$?
    codes+=("$rc")
    if [ "$rc" -ne 0 ]; then
      failed=$((failed + 1))
      echo "[replay run $i] rc=$rc: $(tr '\n' ' ' < "$tmp/err.txt" | cut -c1-300)"
    fi
    rm -f "$tmp/out.mp4"
  done
  rm -rf "$tmp"
  echo "REPLAY $rd: $runs runs, $failed failed (exit codes: $(printf '%s\n' "${codes[@]}" | sort | uniq -c | awk '{printf "%sx%s ", $2, $1}'))"
}

cmd_check() {
  local rd
  for rd in "$@"; do
    local f=$rd/crop.cmd
    if [ ! -s "$f" ]; then echo "CHECK $rd: no crop.cmd"; continue; fi
    local W H
    W=$(grep -oE 'crop=w=[0-9]+' "$rd/ffargs.txt" | head -1 | cut -d= -f3)
    H=$(grep -oE ':h=[0-9]+' "$rd/ffargs.txt" | head -1 | cut -d= -f2)
    awk -v W="${W:-0}" -v H="${H:-0}" -v SW="$SRC_W" -v SH="$SRC_H" -v rd="$rd" '
      BEGIN { bad = 0; n = 0; dup = 0; oor = 0; minx = 1e9; maxx = -1e9; miny = 1e9; maxy = -1e9 }
      /^$/ { next }
      {
        n++
        if ($0 !~ /^[0-9]+\.[0-9][0-9][0-9] crop x -?[0-9]+, crop y -?[0-9]+;$/) {
          bad++; if (bad <= 5) printf "  malformed line %d: [%s]\n", NR, $0; next
        }
        t = $1; sub(/,/, "", $4); x = $4 + 0; y = $7; sub(/;/, "", y); y = y + 0
        if (t in seen) dup++
        seen[t] = 1
        if (x < minx) minx = x; if (x > maxx) maxx = x
        if (y < miny) miny = y; if (y > maxy) maxy = y
        if (x < 0 || x > SW - W || y < 0 || y > SH - H) {
          oor++; if (oor <= 5) printf "  out of range line %d: %s\n", NR, $0
        }
      }
      END {
        printf "CHECK %s: lines=%d malformed=%d dup_ts=%d out_of_range=%d x=%d..%d y=%d..%d crop=%sx%s bytes=", rd, n, bad, dup, oor, minx, maxx, miny, maxy, W, H
      }' "$f"
    wc -c < "$f"
  done
}

case ${1:-} in
  run) shift; [ $# -ge 3 ] || die "usage: run <cuda|cpu> <runs> <outdir> [--wrap]"; cmd_run "$@" ;;
  replay) shift; [ $# -ge 2 ] || die "usage: replay <rundir> <runs> [extra args]"; cmd_replay "$@" ;;
  check) shift; [ $# -ge 1 ] || die "usage: check <rundir>..."; cmd_check "$@" ;;
  *) die "usage: run|replay|check (see header)" ;;
esac
