#!/usr/bin/env bash
# HISTORICAL (24 Nov 2026): the first harness, superseded by bench/lang/.
# Kept to reproduce results-2026-11-24-*; see bench/README.md.
#
# Hardware counters for each workload and version, with Linux perf (run on
# the Pi; on other systems the script says why it can't and exits cleanly).
#
#     bench/perf.sh                                  # default workloads
#     WORKLOADS="church churcheta" bench/perf.sh
#     VERSIONS="goi naive" REPEAT=10 bench/perf.sh
#
# Versions: goi (-DSHARE_SUCC, as in the energy runs), naive, conventional,
# ghc (if ghc is available). Each program is built without -DMEMSTATS, with
# -DREPEAT=$REPEAT (default 1; the GHC baseline runs once), and run once
# under perf stat.
#
# Metrics, each mapped to the first event perf accepts on this machine:
#
#   cycles                 cycles, cpu_cycles
#   instructions           instructions, inst_retired
#   cache-references       cache-references, l1d_cache, L1-dcache-loads
#   cache-misses           cache-misses, l1d_cache_refill
#   L1-dcache-load-misses  L1-dcache-load-misses, l1d_cache_refill_rd, l1d_cache_refill
#   L2-refills             l2d_cache_refill               (Pi 5: 512 KB L2 per core)
#   LLC-load-misses        LLC-load-misses, ll_cache_miss_rd, l3d_cache_refill
#                                                         (Pi 5: 2 MB shared L3)
#   duration_ns            duration_time
#
# Results go to out/perf.csv (overwritten), one row per program, version and
# metric: program, version, repeat, metric, event, value, unit, running_pct
# (below 100 means perf multiplexed the counter and scaled the value). The
# chosen events are also printed. If perf refuses to count, try
#     sudo sysctl kernel.perf_event_paranoid=1
set -euo pipefail
cd "$(dirname "$0")"
source ./lib.sh
CC=${CC:-gcc}
CFLAGS=${CFLAGS:--O2}
REPEAT=${REPEAT:-1}
VERSIONS=${VERSIONS:-goi naive conventional ghc}
PERF=${PERF:-perf}
load_workloads
mkdir -p out
CSV=out/perf.csv
echo "program,version,repeat,metric,event,value,unit,running_pct" > "$CSV"

METRICS=(
  "cycles:cycles cpu_cycles"
  "instructions:instructions inst_retired"
  "cache-references:cache-references l1d_cache L1-dcache-loads"
  "cache-misses:cache-misses l1d_cache_refill"
  "L1-dcache-load-misses:L1-dcache-load-misses l1d_cache_refill_rd l1d_cache_refill"
  "L2-refills:l2d_cache_refill"
  "LLC-load-misses:LLC-load-misses ll_cache_miss_rd l3d_cache_refill"
  "duration_ns:duration_time"
)

if ! command -v "$PERF" > /dev/null; then
  echo "perf not found ($(uname -s)): this script needs Linux perf, so run it on the Pi." >&2
  echo "Wrote only the header to bench/$CSV." >&2
  exit 0
fi
if ! out=$("$PERF" stat -x, -e task-clock -- true 2>&1 > /dev/null) || ! grep -q task-clock <<< "$out"; then
  echo "perf cannot count here:" >&2
  echo "$out" | head -5 >&2
  echo "Try: sudo sysctl kernel.perf_event_paranoid=1" >&2
  exit 0
fi

# Does perf count this event here? (A number in the first CSV field.)
event_ok() {
  local out
  out=$("$PERF" stat -x, -e "$1" -- true 2>&1 > /dev/null) || return 1
  grep -Eq "^[0-9][0-9.]*,[^,]*,$1" <<< "$out"
}

EVENTS=() NAMES=()
for m in "${METRICS[@]}"; do
  metric=${m%%:*}
  chosen=
  for ev in ${m#*:}; do
    if event_ok "$ev"; then chosen=$ev; break; fi
  done
  if [ -n "$chosen" ]; then
    echo "  $metric -> $chosen"
    EVENTS+=("$chosen"); NAMES+=("$metric")
  else
    echo "  $metric: no event available (tried ${m#*:})"
  fi
done
[ ${#EVENTS[@]} -gt 0 ] || { echo "no usable events" >&2; exit 0; }
EVLIST=$(IFS=,; echo "${EVENTS[*]}")

measure() {   # $1 = program, $2 = version, $3 = repeat, rest = command
  local name=$1 version=$2 rep=$3; shift 3
  local out i
  if ! out=$("$PERF" stat -x, -e "$EVLIST" -- "$@" 2>&1 > /dev/null); then
    echo "  $name $version: run failed: $(head -3 <<< "$out")" >&2
    return 0
  fi
  for i in "${!EVENTS[@]}"; do
    # perf -x, fields: value, unit, event, run time, percent running, ...
    awk -F, -v ev="${EVENTS[$i]}" -v m="${NAMES[$i]}" -v p="$name" -v v="$version" -v r="$rep" \
      '$3 == ev || $3 ~ "^" ev "(:u)?$" { printf "%s,%s,%s,%s,%s,%s,%s,%s\n", p, v, r, m, ev, $1, $2, $5; exit }' \
      <<< "$out" >> "$CSV"
  done
  echo "  $name $version done"
}

GHC_BIN=
if [[ " $VERSIONS " == *" ghc "* ]]; then build_ghc; fi

for line in "${WL[@]}"; do
  IFS='|' read -r name conv conv_flags conv_args goi_flags ghc_args <<< "$line"
  echo "== $name"
  for v in $VERSIONS; do
    bin="out/perf-$name-$v"
    case $v in
      goi)
        # shellcheck disable=SC2086
        $CC $CFLAGS $goi_flags -DSHARE_SUCC -DREPEAT="$REPEAT" -o "$bin" "goi/$name.c"
        measure "$name" goi "$REPEAT" "$bin" ;;
      naive)
        $CC $CFLAGS -DREPEAT="$REPEAT" -o "$bin" "naive/$name.c"
        measure "$name" naive "$REPEAT" "$bin" ;;
      conventional)
        # shellcheck disable=SC2086
        $CC $CFLAGS $conv_flags -DREPEAT="$REPEAT" -o "$bin" "$conv"
        # shellcheck disable=SC2086
        measure "$name" conventional "$REPEAT" "$bin" $conv_args ;;
      ghc)
        # shellcheck disable=SC2086
        if [ -n "$GHC_BIN" ]; then measure "$name" ghc 1 "$GHC_BIN" $ghc_args; fi ;;
      *) echo "unknown version $v" >&2; exit 1 ;;
    esac
  done
done
echo "Written to bench/$CSV"
