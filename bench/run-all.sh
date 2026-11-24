#!/usr/bin/env bash
# Energy comparison on the Raspberry Pi: GoI token-machine C vs conventional C.
#
# Run on the Pi from the project folder, after copying over the generated C
# files (or building linsyst on the Pi):
#
#     bench/run-all.sh            # all workloads, about 15-20 minutes
#     TARGET=10 bench/run-all.sh  # aim for ~10 s per run instead of 5
#     SETTLE=60 bench/run-all.sh  # wait longer for the board to cool before idle
#
# Each program is calibrated, then rebuilt with -DREPEAT=n so one measured
# run lasts about TARGET seconds, and measured with energy.py. Results go to
# out/results.csv, and every power reading of every run to out/traces/.
set -euo pipefail
cd "$(dirname "$0")"
TARGET=${TARGET:-5}
RUNS=${RUNS:-5}
SETTLE=${SETTLE:-30}
CC=${CC:-gcc}
CFLAGS=${CFLAGS:--O2}
mkdir -p out

# name | GoI C file (made by: linsyst c examples/NAME.lst bench/goi/NAME.c) | conventional source | args
WORKLOADS=(
  "ack2-3|goi/ack2-3.c|conventional/ack.c|2 3"
  "ack3-2|goi/ack3-2.c|conventional/ack.c|3 2"
  "two4|goi/two4.c|conventional/two4.c|"
)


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

for w in "${WORKLOADS[@]}"; do
  IFS='|' read -r name goi conv args <<< "$w"
  # shellcheck disable=SC2086
  for kind in goi conventional; do
    src=$([ "$kind" = goi ] && echo "$goi" || echo "$conv")
    a=$([ "$kind" = goi ] && echo "" || echo "$args")
    extra=$([ "$kind" = goi ] && echo "-DSHARE_SUCC" || echo "")
    bin="out/$name-$kind"
    n=$(calibrate "$src" "$extra" $a)
    $CC $CFLAGS $extra -DREPEAT="$n" -o "$bin" "$src"
    echo "== $name ($kind), REPEAT=$n"
    python3 energy.py --runs "$RUNS" --settle "$SETTLE" --repeat "$n" --label "$name-$kind" \
      --csv out/results.csv --trace-dir out/traces -- "$bin" $a
  done
done
echo "All runs appended to bench/out/results.csv; power readings in bench/out/traces/"
