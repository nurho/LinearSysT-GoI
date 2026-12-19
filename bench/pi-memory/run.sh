#!/usr/bin/env bash
# HISTORICAL (29-30 Nov 2026): reproduces results-2026-11-29/30-pi-memory;
# see bench/README.md. (rails.py, next to it, is still used by bench/lang.)
#
# Pi 5 memory experiments: A (store vs recompute) and B (conventional
# Ackermann leaving the cache), with energy per rail and perf counters.
#
#     bench/pi-memory/run.sh            # full run on the Pi, about 25 minutes
#     bench/pi-memory/run.sh --quick    # tiny sizes, no energy, no perf: tests the pipeline anywhere
#
# Writes bench/results-YYYY-MM-DD-pi-memory/ (with --quick: ...-pi-memory-quick/):
#   machine.txt        uname, CPU, memory, gcc, governor, clocks, temperature
#   asm/               gcc -O2 -S of memtest.c and ackstack.c, and what was read from it
#   a_runs.csv         every run of A (ns/element, joules above idle and nJ/element: ddr, core, total)
#   a_summary.csv      means and SDs of the repeats
#   a_ddr_per_mb.csv   DDR (and total) joules per MB moved, sizes past the L3
#   b_runs.csv, b_summary.csv, b_perf.csv   the same for B, plus A(3,n) x frame vs L2/L3
#   idle.csv           idle watts per rail, before and after each batch
#   pmic_read_adc.txt  one raw reading (the rail names)
#   traces/            every power reading of every run, per rail
#   raw.log, run.log, summary.txt
#
# Environment: CC (default gcc), CFLAGS (default -O2), BUDGET (seconds,
# default 1800: B stops adding n before passing it), PERF, VCGENCMD; extra
# arguments go to pimem.py (e.g. --settle 30, --nmax 14).
set -euo pipefail
START_EPOCH=$(date +%s)
export START_EPOCH
HERE=$(cd "$(dirname "$0")" && pwd)
BENCH=$(cd "$HERE/.." && pwd)
QUICK=0
ARGS=()
for a in "$@"; do
  if [ "$a" = --quick ]; then QUICK=1; else ARGS+=("$a"); fi
done
CC=${CC:-gcc}
CFLAGS=${CFLAGS:--O2}
BUDGET=${BUDGET:-1800}

# 1. The CPU governor must be "performance" (full run only; --quick only warns).
govs=$(cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor 2> /dev/null | sort -u || true)
if [ "$govs" != performance ]; then
  msg="CPU governor is '${govs:-unknown}', not 'performance'. Set it with:
    echo performance | sudo tee /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor"
  if [ $QUICK = 1 ]; then echo "(--quick) $msg" | head -1; else echo "$msg" >&2; exit 1; fi
fi
if [ $QUICK = 0 ]; then
  command -v "${VCGENCMD:-vcgencmd}" > /dev/null || { echo "no vcgencmd: the full run needs a Raspberry Pi 5 (or use --quick)" >&2; exit 1; }
  ARGS+=(--budget "$BUDGET")
fi

OUT="$BENCH/results-$(date +%Y-%m-%d)-pi-memory"
[ $QUICK = 1 ] && OUT="$OUT-quick" && ARGS+=(--quick)
mkdir -p "$OUT/asm" "$OUT/bin"
exec > >(tee "$OUT/run.log") 2>&1
echo "Output: $OUT"

# 2. Estimate (before building, so it shows at once).
python3 "$HERE/pimem.py" --out "$OUT" --bin "$OUT/bin" --estimate-only "${ARGS[@]+"${ARGS[@]}"}"

# 3. Machine description.
{
  echo "date: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  uname -a
  [ -f /proc/device-tree/model ] && echo "model: $(tr -d '\0' < /proc/device-tree/model)"
  lscpu 2> /dev/null || sysctl hw.model hw.ncpu 2> /dev/null || true
  free -h 2> /dev/null || true
  grep -E 'MemTotal|MemAvailable' /proc/meminfo 2> /dev/null || true
  echo "governor: ${govs:-unknown}"
  for c in /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq; do [ -f "$c" ] && echo "$c: $(cat "$c")"; done
  if command -v "${VCGENCMD:-vcgencmd}" > /dev/null; then
    "${VCGENCMD:-vcgencmd}" measure_clock arm || true
    "${VCGENCMD:-vcgencmd}" measure_temp || true
    "${VCGENCMD:-vcgencmd}" get_throttled || true
  fi
  getconf PAGESIZE 2> /dev/null && echo "(page size)"
  echo "CC=$CC CFLAGS=$CFLAGS"
  "$CC" --version 2>&1 | head -2
  command -v perf > /dev/null && perf --version
} > "$OUT/machine.txt" 2>&1
echo "== $(head -3 "$OUT/machine.txt" | tail -1)"

# 4. Build, and read the assembly.
# shellcheck disable=SC2086
$CC $CFLAGS -o "$OUT/bin/memtest" "$HERE/memtest.c"
# shellcheck disable=SC2086
$CC $CFLAGS -o "$OUT/bin/ackstack" "$HERE/ackstack.c" -lpthread
# shellcheck disable=SC2086
$CC $CFLAGS -S -o "$OUT/asm/memtest.s" "$HERE/memtest.c"
# shellcheck disable=SC2086
$CC $CFLAGS -S -o "$OUT/asm/ackstack.s" "$HERE/ackstack.c"
# shellcheck disable=SC2086
$CC $CFLAGS -S -o "$OUT/asm/ack.s" "$BENCH/conventional/ack.c"   # the original, for comparison
if command -v objdump > /dev/null; then
  objdump -d "$OUT/bin/ackstack" > "$OUT/asm/ackstack.objdump.txt" 2> /dev/null || true
fi
echo "== assembly"
python3 "$HERE/asm_info.py" madd "$OUT/asm/memtest.s" "$OUT/asm/memtest-asm.json"
python3 "$HERE/asm_info.py" ack "$OUT/asm/ackstack.s" "$OUT/bin/ack-asm.json"
python3 "$HERE/asm_info.py" ack "$OUT/asm/ack.s" "$OUT/asm/ack-original-asm.json" > /dev/null
cp "$OUT/bin/ack-asm.json" "$OUT/asm/ack-asm.json"
python3 - "$OUT/asm/ack-asm.json" "$OUT/asm/ack-original-asm.json" <<'PY'
import json, sys
keys = ("frame_bytes", "calls", "tail_branches", "early_exit")
a, b = (json.load(open(p)).get("ack", {}) for p in sys.argv[1:3])
if {k: a.get(k) for k in keys} != {k: b.get(k) for k in keys}:
    print("WARNING: ack in ackstack.c compiles differently from bench/conventional/ack.c (see asm/)")
PY

# 5. Run A then B.
python3 "$HERE/pimem.py" --out "$OUT" --bin "$OUT/bin" "${ARGS[@]+"${ARGS[@]}"}"

END=$(date +%s)
T=$((END - START_EPOCH))
printf '\nTotal run time: %d min %02d s\n' $((T / 60)) $((T % 60)) | tee -a "$OUT/summary.txt"
echo "Results in $OUT"
