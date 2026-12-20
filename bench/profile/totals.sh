#!/usr/bin/env bash
# Totals per program and machine: instructions retired, cycles, time and peak
# RSS from macOS's /usr/bin/time -l, and the jump count from a -DCOUNT build.
# Both machines as bench/lang builds them: rev = -DSHARE_SUCC, jump =
# -DSHARE_SUCC -DJUMP (ack 3 N: jump only; the reversible machine is far too
# slow). Each run is capped at 20 CPU seconds. Subtract empty's instructions
# (the process start, about 11 million) before dividing by the jumps.
# usage: bench/profile/totals.sh WORK PROG...   (PROG = ack3_10, church16, empty, ...)
set -u
cd "$1"; shift
CFLAGS=${CFLAGS:-}
run() { ( ulimit -t 20; /usr/bin/time -l "$@" ) 2>&1 | awk '/^jumps/{printf "%s | ", $0} /^answer/{printf "%s | ", $0} /real/{printf "real %s ", $1} /instructions retired/{printf "instr %s ", $1} /cycles elapsed/{printf "cycles %s ", $1} /maximum resident/{printf "rss %s ", $1} /^[0-9]+$/{printf "result %s ", $1}'; echo; }
for p in "$@"; do
  for v in rev jump; do
    case $p in ack*) [ $v = rev ] && continue;; esac
    f="-DSHARE_SUCC"; [ $v = jump ] && f="$f -DJUMP"
    cc -O2 $CFLAGS $f -o $p.$v $p.c && cc -O2 $CFLAGS $f -DCOUNT -o $p.$v.count $p.c
    echo "== $p $v"; run ./$p.$v; run ./$p.$v.count
  done
done
