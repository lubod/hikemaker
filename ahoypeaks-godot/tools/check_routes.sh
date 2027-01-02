#!/usr/bin/env bash
# Walks every trail of the real maps in several runs at once, but only as many as the memory allows.
#
# Usage: tools/check_routes.sh [--jobs N] [--reserve GB] [--out DIR] [MAP ...]
#   MAP            tatry | nizke_tatry | slovensky_raj | velicka | teryho (default: all of them)
#   --jobs N       at most N runs at once (default: half of the processor threads)
#   --reserve GB   memory that stays free for other programs (default: a quarter of the RAM)
#   --real-pace    walk as fast as people do and not with the quick pace; takes several times longer
#   --out DIR      logs and reports (default: a new directory in /tmp)
#
# A run starts only when its memory is free above the reserve, and it is ended when it takes more than JOB_MAX_MB.
# Should the memory of the computer run out anyway, the kernel ends these runs before other programs.
set -u
PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GODOT="${GODOT:-godot}"
JOB_MB=1800      # what one run takes on the largest map, with some room
JOB_MAX_MB=3000
declare -A PARTS=([tatry]=16 [nizke_tatry]=16 [slovensky_raj]=12 [velicka]=4 [teryho]=4)

total_mb() { awk '/^MemTotal/{print int($2 / 1024)}' /proc/meminfo; }
free_mb() { awk '/^MemAvailable/{print int($2 / 1024)}' /proc/meminfo; }

jobs_max=$(($(nproc) / 2)); reserve=$(($(total_mb) / 4)); out=""; maps=(); pace=()
while [ $# -gt 0 ]; do
  case "$1" in
    --jobs) jobs_max="$2"; shift 2 ;;
    --reserve) reserve=$(($2 * 1024)); shift 2 ;;
    --real-pace) pace=(--real-pace); shift ;;
    --out) out="$2"; shift 2 ;;
    -h|--help) sed -n '2,13s/^# \{0,1\}//p' "$0"; exit 0 ;;
    *) [ -n "${PARTS[$1]:-}" ] || { echo "ERROR: unknown map or option '$1'" >&2; exit 2; }; maps+=("$1"); shift ;;
  esac
done
[ ${#maps[@]} -gt 0 ] || maps=(tatry nizke_tatry slovensky_raj velicka teryho)
[ "$jobs_max" -ge 1 ] || jobs_max=1
[ -n "$out" ] || out="$(mktemp -d /tmp/ahoypeaks_routes.XXXXXX)"
mkdir -p "$out"

limit=()
if systemd-run --user --scope -q true 2>/dev/null; then
  limit=(systemd-run --user --scope -q -p MemoryMax=${JOB_MAX_MB}M -p MemorySwapMax=0)
fi
command -v choom >/dev/null && limit=(choom -n 1000 -- "${limit[@]}")

run_part() { # map part parts
  "${limit[@]}" "$GODOT" --headless --path "$PROJECT" --audio-driver Dummy -- --map "$1" \
    --verify-routes "$out/$1_$2.json" --verify-part "$2/$3" "${pace[@]}" > "$out/$1_$2.log" 2>&1
  local code=$?
  grep -q "ROUTE_VERIFIER DONE.*overall_ok=true" "$out/$1_$2.log" && [ $code -eq 0 ] && return 0
  echo "FAILED $1 part $2/$3 (exit $code), see $out/$1_$2.log"
  grep -hE "ok=false|PROBLEM|SCRIPT ERROR|Parse Error" "$out/$1_$2.log" | head -5 | cut -c1-200
  touch "$out/failed"
}

trap 'kill $(jobs -p) 2>/dev/null' INT TERM
rm -f "$out/failed"
echo "Up to $jobs_max runs at once, $((reserve / 1024)) GB stay free, now free: $(($(free_mb) / 1024)) GB, logs: $out"
most=0
for map in "${maps[@]}"; do
  for ((k = 0; k < PARTS[$map]; k++)); do
    waited=0
    while true; do
      running=$(jobs -rp | wc -l)
      if [ "$running" -lt "$jobs_max" ] && [ "$(free_mb)" -gt $((reserve + JOB_MB)) ]; then break; fi
      if [ "$running" -eq 0 ]; then
        [ $waited -ge 300 ] && { echo "ERROR: less than $(((reserve + JOB_MB) / 1024)) GB free for 5 minutes, giving up" >&2; exit 3; }
        waited=$((waited + 2))
      fi
      sleep 2
    done
    run_part "$map" "$k" "${PARTS[$map]}" &
    [ $((running + 1)) -gt $most ] && most=$((running + 1))
    sleep 2.5 # the new run has to take its memory before the next look at what is free
  done
done
wait
for map in "${maps[@]}"; do
  grep -hoE "km=[0-9.]+" "$out/$map"_*.log | awk -F= -v m="$map" '{s += $2; n++} END {printf "%-12s %d parts, %.1f km walked\n", m, n, s}'
done
echo "Most runs at once: $most"
[ ! -e "$out/failed" ] && echo "All trails are fine." || exit 1
