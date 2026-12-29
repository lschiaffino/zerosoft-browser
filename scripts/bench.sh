#!/bin/bash
# Memory and startup benchmark for ZeroBrowser (local pages only, no network).
#
#   scripts/bench.sh [runs] [tab counts...] [--suspend]   default: 3 runs of 1 and 5 tabs
#   BENCH_URL=http://127.0.0.1:8765/page.html scripts/bench.sh 3 8 --restore
#     tabs load that URL (?tab=i); with --restore they come back from a session
#     (asleep except the first), as on a relaunch.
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
# Numbers are tab counts; flags (e.g. --suspend: sleep background tabs before
# measuring) are passed to the app.
COUNTS=(); FLAGS=()
DETAIL=""
for a in "$@"; do case "$a" in --detail) DETAIL=1 ;; --*) FLAGS+=("$a") ;; *) COUNTS+=("$a") ;; esac; done
[ ${#COUNTS[@]} -eq 0 ] && COUNTS=(1 5)
TMP="$(mktemp -d)"; trap 'pkill -f "$BIN --bench" 2>/dev/null || true; rm -rf "$TMP"' EXIT

# Plain text sort: comm(1) needs lexically sorted input.
webkit_pids() { pgrep -f 'com.apple.WebKit\.' | sort || true; }

median() { sort -n | awk '{a[NR]=$1} END {if (NR==0) print "n/a"; else print (NR%2) ? a[(NR+1)/2] : (a[NR/2]+a[NR/2+1])/2}'; }

for n in "${COUNTS[@]}"; do
  : > "$TMP/mem-$n"; : > "$TMP/start-$n"; : > "$TMP/load-$n"
  for r in $(seq 1 "$RUNS"); do
    pkill -f "$BIN --bench" 2>/dev/null || true; sleep 1
    webkit_pids > "$TMP/before"
    URLARGS=(); [ -n "${BENCH_URL:-}" ] && URLARGS=(--bench-url "$BENCH_URL")
    "$BIN" --bench "$n" ${URLARGS[@]+"${URLARGS[@]}"} ${FLAGS[@]+"${FLAGS[@]}"} > "$TMP/out" 2>&1 &
    app=$!
    for _ in $(seq 1 90); do grep -q '^bench:' "$TMP/out" && break; sleep 1; done
    line="$(grep '^bench:' "$TMP/out" | head -1 | sed 's/^bench: //' || true)"
    if [ -z "$line" ]; then echo "run $r ($n tabs): no bench line, skipped"; kill "$app" 2>/dev/null || true; continue; fi
    webkit_pids > "$TMP/after"
    # New WebKit helpers since launch, plus the WebContent pids the app reported.
    reported="$(echo "$line" | sed -E 's/.*"webPids":\[([0-9,]*)\].*/\1/' | tr ',' '\n')"
    helpers="$( (comm -13 "$TMP/before" "$TMP/after"; echo "$reported") | grep -E '^[0-9]+$' | sort -u | tr '\n' ' ' || true)"
    args=(-p "$app"); for p in $helpers; do args+=(-p "$p"); done
    nprocs=$((1 + $(echo $helpers | wc -w)))
    footprint -f bytes "${args[@]}" > "$TMP/fp" 2>"$TMP/fp.err" || true
    got=$(grep -c '^ *phys_footprint:' "$TMP/fp" || true)
    if [ "$got" != "$nprocs" ]; then
      echo "run $r ($n tabs): footprint returned $got of $nprocs processes, skipped"; head -3 "$TMP/fp.err"
      kill "$app" 2>/dev/null || true; continue
    fi
    total=$(awk '/^ *phys_footprint:/ {s+=$2} END {printf "%.1f", s/1048576}' "$TMP/fp")
    startup=$(echo "$line" | sed -E 's/.*"startupMs":(-?[0-9]+).*/\1/')
    firstload=$(echo "$line" | sed -E 's/.*"firstLoadMs":(-?[0-9]+).*/\1/')
    echo "run $r: tabs=$n footprint=${total}MB procs=$nprocs startupMs=$startup firstLoadMs=$firstload"
    # --detail: each process's footprint, to see which one moved.
    [ -n "$DETAIL" ] && awk '/^[^ ].*\[[0-9]+\]: .*Footprint:/ {name=$1} /^ *phys_footprint:/ {printf "  %6.1f MB  %s\n", $2/1048576, name}' "$TMP/fp"
    echo "$total" >> "$TMP/mem-$n"; echo "$startup" >> "$TMP/start-$n"; echo "$firstload" >> "$TMP/load-$n"
    kill "$app" 2>/dev/null || true; wait "$app" 2>/dev/null || true
  done
  echo "median: tabs=$n footprint=$(median < "$TMP/mem-$n")MB startupMs=$(median < "$TMP/start-$n") firstLoadMs=$(median < "$TMP/load-$n")"
done
