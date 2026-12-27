#!/bin/bash
# Memory and startup benchmark for ZeroBrowser (local pages only, no network).
#
#   scripts/bench.sh [runs] [tab counts...]      default: 3 runs of 1 and 5 tabs
#
# For each run it launches `ZeroBrowser --bench N`, waits for the `bench:` line,
# then sums the physical footprint of the app plus every WebKit helper process
# (WebContent, Networking, GPU) that appeared after launch. Close Safari and
# other WebKit apps first or their helpers may be counted.
# Prints one line per run and the median per tab count, in MB.
set -euo pipefail
cd "$(dirname "$0")/.."
BIN=.build/debug/ZeroBrowser
RUNS="${1:-3}"; shift || true
COUNTS=("${@:-1 5}"); COUNTS=(${COUNTS[@]})
TMP="$(mktemp -d)"; trap 'pkill -f "$BIN --bench" 2>/dev/null || true; rm -rf "$TMP"' EXIT

webkit_pids() { pgrep -f 'com.apple.WebKit\.' | sort -n || true; }

median() { sort -n | awk '{a[NR]=$1} END {print (NR%2) ? a[(NR+1)/2] : (a[NR/2]+a[NR/2+1])/2}'; }

for n in "${COUNTS[@]}"; do
  : > "$TMP/mem-$n"; : > "$TMP/start-$n"; : > "$TMP/load-$n"
  for r in $(seq 1 "$RUNS"); do
    pkill -f "$BIN --bench" 2>/dev/null || true; sleep 1
    webkit_pids > "$TMP/before"
    "$BIN" --bench "$n" > "$TMP/out" 2>&1 &
    app=$!
    for _ in $(seq 1 90); do grep -q '^bench:' "$TMP/out" && break; sleep 1; done
    line="$(grep '^bench:' "$TMP/out" | head -1 | sed 's/^bench: //')"
    [ -z "$line" ] && { echo "run $r ($n tabs): no bench line"; kill "$app"; continue; }
    webkit_pids > "$TMP/after"
    helpers="$(comm -13 "$TMP/before" "$TMP/after" | tr '\n' ' ')"
    args=(-p "$app"); for p in $helpers; do args+=(-p "$p"); done
    footprint -f bytes "${args[@]}" > "$TMP/fp" 2>/dev/null || true
    total=$(awk '/^ *phys_footprint:/ {s+=$2} END {printf "%.1f", s/1048576}' "$TMP/fp")
    startup=$(echo "$line" | sed -E 's/.*"startupMs":(-?[0-9]+).*/\1/')
    firstload=$(echo "$line" | sed -E 's/.*"firstLoadMs":(-?[0-9]+).*/\1/')
    echo "run $r: tabs=$n footprint=${total}MB procs=$((1 + $(echo $helpers | wc -w))) startupMs=$startup firstLoadMs=$firstload"
    echo "$total" >> "$TMP/mem-$n"; echo "$startup" >> "$TMP/start-$n"; echo "$firstload" >> "$TMP/load-$n"
    kill "$app" 2>/dev/null || true; wait "$app" 2>/dev/null || true
  done
  echo "median: tabs=$n footprint=$(median < "$TMP/mem-$n")MB startupMs=$(median < "$TMP/start-$n") firstLoadMs=$(median < "$TMP/load-$n")"
done
