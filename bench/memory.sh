#!/usr/bin/env bash
# Working memory of each workload: GoI token-machine C (with and without
# -DSHARE_SUCC) vs conventional C. Run from anywhere:
#
#     bench/memory.sh              # a few seconds
#     ACK33=1 bench/memory.sh      # also ack 3 3: GoI with -DMEMSTATS runs 5-10x
#                                  # slower, so this takes tens of minutes
#
# Each program is built with -DMEMSTATS and run once. Results go to
# out/memory.csv (overwritten), one row per program and version:
#
#   peak_bytes       GoI: the largest the token gets at any one moment
#                    (m at one bit per entry, i/s/d at 8 bytes per word);
#                    conventional: the deepest the call stack gets below main
#                    (frame-address probe, see conventional/memstats.h)
#   peak_m_bits, peak_i_words, peak_s_words, peak_d_words
#                    GoI: each stack's own peak (they need not coincide)
#   painted_stack_bytes
#                    conventional: the same depth measured by painting the
#                    stack, as a check on peak_bytes
#   peak_rss_kb      peak resident set size of the whole process
#
# A row "empty" gives the RSS of a C program that does nothing, for scale.
set -euo pipefail
cd "$(dirname "$0")"
CC=${CC:-gcc}
CFLAGS=${CFLAGS:--O2}
ACK33=${ACK33:-0}
# Extra flags for the GoI builds, e.g. GOI_SIZES=-DDMAX=1048576 if a stack
# overflows (the error names the -D to raise).
GOI_SIZES=${GOI_SIZES:-}
mkdir -p out
CSV=out/memory.csv

# name | GoI C file (made by: linsyst c examples/NAME.lst bench/goi/NAME.c) | conventional source | args
WORKLOADS=(
  "ack2-3|goi/ack2-3.c|conventional/ack.c|2 3"
  "ack3-2|goi/ack3-2.c|conventional/ack.c|3 2"
  "two4|goi/two4.c|conventional/two4.c|"
)
if [ "$ACK33" = 1 ]; then
  WORKLOADS+=("ack3-3|goi/ack3-3.c|conventional/ack.c|3 3")
fi

COLS=(peak_m_bits peak_i_words peak_s_words peak_d_words painted_stack_bytes peak_rss_kb)
echo "program,version,result,peak_bytes,${COLS[*]}" | tr ' ' ',' > "$CSV"

# The value of key=... on the "memstats" line of $1, or empty.
field() { { grep -o " $2=[0-9-]*" <<< " $1" || true; } | head -1 | cut -d= -f2; }

measure() {   # $1 = program, $2 = version, $3 = source, $4 = extra flags, rest = args
  local name=$1 version=$2 src=$3 extra=$4; shift 4
  local bin="out/mem-$name-$version"
  # shellcheck disable=SC2086
  $CC $CFLAGS $extra -DMEMSTATS -o "$bin" "$src"
  local err result
  err=$(mktemp)
  result=$("$bin" "$@" 2> "$err") || { echo "$bin failed:" >&2; cat "$err" >&2; exit 1; }
  local stats
  stats=$(grep '^memstats' "$err" || true)
  if grep -qv '^memstats' "$err"; then cat "$err" >&2; fi
  rm -f "$err"
  local peak
  peak=$(field "$stats" peak_token_bytes)
  [ -n "$peak" ] || peak=$(field "$stats" peak_stack_bytes)
  local row="$name,$version,$result,$peak"
  for c in "${COLS[@]}"; do row="$row,$(field "$stats" "$c")"; done
  echo "$row" >> "$CSV"
  echo "  $name $version: result $result, peak $peak bytes, rss $(field "$stats" peak_rss_kb) KB"
}

for w in "${WORKLOADS[@]}"; do
  IFS='|' read -r name goi conv args <<< "$w"
  echo "== $name"
  measure "$name" goi "$goi" "$GOI_SIZES"
  measure "$name" goi-share "$goi" "$GOI_SIZES -DSHARE_SUCC"
  # shellcheck disable=SC2086
  measure "$name" conventional "$conv" "" $args
done

# RSS of a program that does nothing, for scale.
printf '%s\n' '#include <stdio.h>' '#include <sys/resource.h>' \
  'int main(void) { struct rusage ru; getrusage(RUSAGE_SELF, &ru);' \
  '#ifdef __APPLE__' '  ru.ru_maxrss /= 1024;' '#endif' \
  '  fprintf(stderr, "memstats peak_rss_kb=%ld\n", (long)ru.ru_maxrss); puts("0"); return 0; }' \
  > out/mem-empty.c
measure empty c out/mem-empty.c ""

echo
sed -e ':a' -e 's/,,/,-,/g; ta' -e 's/,$/,-/' "$CSV" | column -s, -t   # show empty fields as -
echo "Written to bench/$CSV"
