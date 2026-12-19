#!/usr/bin/env bash
# HISTORICAL (24 Nov 2026): the first harness, superseded by bench/lang/.
# Kept to reproduce results-2026-11-24-*; see bench/README.md.
#
# Working memory of each workload, for every version:
#
#   goi           token-machine C (goi/NAME.c)
#   goi-share     the same with -DSHARE_SUCC (the version used for energy runs)
#   naive         naive closure C (naive/NAME.c): heap closures, no GC
#   conventional  hand-optimised C (conventional/*.c)
#   ghc           the GHC baseline (haskell/Church.hs), if ghc is available
#
#     bench/memory.sh                                   # default workloads, seconds
#     WORKLOADS="church churcheta" bench/memory.sh      # the Church families
#     WORKLOADS=ack33 bench/memory.sh                   # GoI ack 3 3: tens of minutes
#     VERSIONS="naive ghc" WORKLOADS=church bench/memory.sh
#
# Each C program is built with -DMEMSTATS and run once; results go to
# out/memory.csv (overwritten):
#
#   status       ok; capped (GoI s passed SCAP_MB, default 64 MB: the peaks are
#                those reached so far); or failed
#   peak_bytes   goi*: the largest the token gets at any one moment (m at one
#                bit per entry, i/s/d at 8 bytes per word); naive: stack + heap;
#                conventional: call stack below main; ghc: maximum residency
#   peak_m_bits, peak_i_words, peak_s_words, peak_d_words: goi* per-stack peaks
#   s_words_per_result
#                goi*: peak s words / result. The s stacks grow with the result
#                (about one word per successor on the Church workloads): a known
#                issue with one stack per t node, pending discussion with Ian.
#   stack_bytes, heap_bytes: naive and conventional
#   painted_stack_bytes: conventional, a check on stack_bytes
#   ghc_alloc_bytes, ghc_max_residency_bytes: from +RTS -s (residency is only
#                sampled at major GCs)
#   peak_rss_kb  peak resident set size of the whole process
#
# A row "empty" gives the RSS of a C program that does nothing, for scale.
set -euo pipefail
cd "$(dirname "$0")"
source ./lib.sh
CC=${CC:-gcc}
CFLAGS=${CFLAGS:--O2}
VERSIONS=${VERSIONS:-goi goi-share naive conventional ghc}
SCAP_MB=${SCAP_MB:-64}
if [ "${ACK33:-0}" = 1 ]; then WORKLOADS="${WORKLOADS:-default} ack33"; fi
load_workloads
mkdir -p out
CSV=out/memory.csv

COLS=(peak_m_bits peak_i_words peak_s_words peak_d_words s_words_per_result stack_bytes heap_bytes
      painted_stack_bytes ghc_alloc_bytes ghc_max_residency_bytes peak_rss_kb)
echo "program,version,result,status,peak_bytes,${COLS[*]}" | tr ' ' ',' > "$CSV"

# The value of key=... in the text $1, or empty.
field() { { grep -o " $2=[0-9.-]*" <<< " $1" || true; } | head -1 | cut -d= -f2; }

# Run a program and keep its result and memstats line, without ever aborting
# the script. $1 = binary, rest = args. Sets RESULT, STATS, STATUS; the
# program's whole stderr is in ERRTEXT.
run_stats() {
  local err rc=0
  err=$(mktemp)
  RESULT=$("$@" 2> "$err") || rc=$?
  ERRTEXT=$(cat "$err")
  STATS=$(grep '^memstats' <<< "$ERRTEXT" | tr '\n' ' ' || true)
  case $rc in
    0) STATUS=ok ;;
    3) STATUS=capped; RESULT= ;;
    *) STATUS=failed; RESULT=; echo "  $1 failed ($rc): $(grep -v '^memstats' <<< "$ERRTEXT" | head -3)" >&2 ;;
  esac
  rm -f "$err"
}

row() {   # $1 = name, $2 = version, $3 = peak bytes; uses RESULT STATUS STATS
  local r="$1,$2,$RESULT,$STATUS,$3" c
  for c in "${COLS[@]}"; do r="$r,$(field "$STATS" "$c")"; done
  echo "$r" >> "$CSV"
  printf "  %-13s %-7s result %-9s peak %s bytes\n" "$2" "$STATUS" "$RESULT" "$3"
}

goi() {   # $1 = name, $2 = version, $3 = extra flags
  local bin="out/mem-$1-$2" s ratio=
  # shellcheck disable=SC2086
  $CC $CFLAGS $3 -DMEMSTATS -DSCAP_WORDS=$((SCAP_MB * 1024 * 1024 / 8)) -o "$bin" "goi/$1.c"
  run_stats "$bin"
  s=$(field "$STATS" peak_s_words)
  if [ -n "$RESULT" ] && [ -n "$s" ] && [ "$RESULT" -gt 0 ]; then
    ratio=$(awk -v s="$s" -v r="$RESULT" 'BEGIN { printf "%.3f", s / r }')
  fi
  STATS="$STATS s_words_per_result=$ratio"
  row "$1" "$2" "$(field "$STATS" peak_token_bytes)"
}

naive() {   # $1 = name
  local st hp
  $CC $CFLAGS -DMEMSTATS -o "out/mem-$1-naive" "naive/$1.c"
  run_stats "out/mem-$1-naive"
  st=$(field "$STATS" peak_stack_bytes)
  hp=$(field "$STATS" peak_heap_bytes)
  STATS="$STATS stack_bytes=$st heap_bytes=$hp"
  row "$1" naive "$(( ${st:-0} + ${hp:-0} ))"
}

conventional() {   # $1 = name, $2 = source, $3 = flags, $4 = args
  # shellcheck disable=SC2086
  $CC $CFLAGS $3 -DMEMSTATS -o "out/mem-$1-conventional" "$2"
  # shellcheck disable=SC2086
  run_stats "out/mem-$1-conventional" $4
  STATS="$STATS stack_bytes=$(field "$STATS" peak_stack_bytes)"
  row "$1" conventional "$(field "$STATS" peak_stack_bytes)"
}

ghc_row() {   # $1 = name, $2 = args for the GHC baseline
  local rts alloc resid rss
  # shellcheck disable=SC2086
  run_stats "$GHC_BIN" $2 +RTS -s -RTS
  rts=$(tr -d , <<< "$ERRTEXT")
  alloc=$(awk '/bytes allocated in the heap/ { print $1 }' <<< "$rts")
  resid=$(awk '/bytes maximum residency/ { print $1 }' <<< "$rts")
  rss=$(awk '/MiB total memory in use/ { print int($1 * 1024) }' <<< "$rts")
  STATS="memstats ghc_alloc_bytes=$alloc ghc_max_residency_bytes=$resid peak_rss_kb=$rss"
  row "$1" ghc "$resid"
}

GHC_BIN=
if [[ " $VERSIONS " == *" ghc "* ]]; then build_ghc; fi

for line in "${WL[@]}"; do
  IFS='|' read -r name conv conv_flags conv_args goi_flags ghc_args <<< "$line"
  echo "== $name"
  for v in $VERSIONS; do
    case $v in
      goi)          goi "$name" goi "$goi_flags" ;;
      goi-share)    goi "$name" goi-share "$goi_flags -DSHARE_SUCC" ;;
      naive)        naive "$name" ;;
      conventional) conventional "$name" "$conv" "$conv_flags" "$conv_args" ;;
      ghc)          if [ -n "$GHC_BIN" ]; then ghc_row "$name" "$ghc_args"; fi ;;
      *) echo "unknown version $v" >&2; exit 1 ;;
    esac
  done
done

# RSS of a program that does nothing, for scale.
printf '%s\n' '#include <stdio.h>' '#include <sys/resource.h>' \
  'int main(void) { struct rusage ru; getrusage(RUSAGE_SELF, &ru);' \
  '#ifdef __APPLE__' '  ru.ru_maxrss /= 1024;' '#endif' \
  '  fprintf(stderr, "memstats peak_rss_kb=%ld\n", (long)ru.ru_maxrss); puts("0"); return 0; }' \
  > out/mem-empty.c
$CC $CFLAGS -o out/mem-empty out/mem-empty.c
run_stats out/mem-empty
row empty c ""

echo
sed -e ':a' -e 's/,,/,-,/g; ta' -e 's/,$/,-/' "$CSV" | column -s, -t   # show empty fields as -
echo "Written to bench/$CSV"
