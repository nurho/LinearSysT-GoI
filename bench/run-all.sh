#!/usr/bin/env bash
# HISTORICAL (24 Nov 2026): the first harness, superseded by bench/lang/.
# Kept to reproduce results-2026-11-24-*; see bench/README.md.
#
# Energy comparison on the Raspberry Pi: GoI token-machine C vs the naive
# closure C and hand-optimised C.
#
# Run on the Pi from the project folder. The C files are checked in
# (goi/, naive/, conventional/; regenerate goi/ and naive/ with gen.sh):
#
#     bench/run-all.sh                          # default workloads, about 25-30 minutes
#     WORKLOADS=church bench/run-all.sh         # one family (lists in workloads/, see lib.sh)
#     WORKLOADS="church churcheta" KINDS="goi naive" bench/run-all.sh
#     TARGET=10 bench/run-all.sh  # aim for ~10 s per run instead of 5
#     SETTLE=60 bench/run-all.sh  # wait longer for the board to cool before idle
#
# KINDS (default "goi naive conventional"):
#   goi           goi/NAME.c with -DSHARE_SUCC and the workload's GoI flags
#   naive         naive/NAME.c, the naive closure compiler
#   conventional  the workload's hand-optimised C
#
# Each program is calibrated, then rebuilt with -DREPEAT=n so one measured
# run lasts about TARGET seconds, and measured with energy.py. Results are
# appended to out/results.csv (label NAME-KIND), and every power reading of
# every run goes to out/traces/.
set -euo pipefail
cd "$(dirname "$0")"
source ./lib.sh
TARGET=${TARGET:-5}
RUNS=${RUNS:-5}
SETTLE=${SETTLE:-30}
CC=${CC:-gcc}
CFLAGS=${CFLAGS:--O2}
KINDS=${KINDS:-goi naive conventional}
load_workloads
mkdir -p out

# Find REPEAT so that one run takes about TARGET seconds: grow REPEAT by 10x
# until a run takes at least 0.5 s (so start-up time is negligible), then scale.
calibrate() {   # $1 = source, $2 = extra flags, rest = program args
  local src=$1 extra=$2; shift 2
  local n=1 t
  while :; do
    $CC $CFLAGS $extra -DREPEAT="$n" -o out/calib "$src"
    t=$(python3 -c "import subprocess,sys,time; t=time.monotonic(); subprocess.run(sys.argv[1:], stdout=subprocess.DEVNULL, check=True); print(time.monotonic()-t)" out/calib "$@")
    if python3 -c "import sys; sys.exit(0 if $t >= 0.5 else 1)"; then break; fi
    n=$((n * 10))
  done
  python3 -c "import math; print(max(1, math.ceil($n * $TARGET / $t)))"
}

for line in "${WL[@]}"; do
  IFS='|' read -r name conv conv_flags conv_args goi_flags _ <<< "$line"
  for kind in $KINDS; do
    case $kind in
      goi)          src="goi/$name.c";   extra="$goi_flags -DSHARE_SUCC"; a="" ;;
      naive)        src="naive/$name.c"; extra="";                       a="" ;;
      conventional) src="$conv";         extra="$conv_flags";            a="$conv_args" ;;
      *) echo "unknown kind $kind (use goi, naive, conventional)" >&2; exit 1 ;;
    esac
    bin="out/$name-$kind"
    # shellcheck disable=SC2086
    n=$(calibrate "$src" "$extra" $a)
    # shellcheck disable=SC2086
    $CC $CFLAGS $extra -DREPEAT="$n" -o "$bin" "$src"
    echo "== $name ($kind), REPEAT=$n"
    # shellcheck disable=SC2086
    python3 energy.py --runs "$RUNS" --settle "$SETTLE" --repeat "$n" --label "$name-$kind" \
      --csv out/results.csv --trace-dir out/traces -- "$bin" $a
  done
done
echo "All runs appended to bench/out/results.csv; power readings in bench/out/traces/"
