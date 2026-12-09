#!/usr/bin/env bash
# Generate the GoI C for bench/lang from ../../../examples, with linsyst's
# default network (--tpaper, the paper's placement). Run on a machine with
# GHC and cabal; the output is committed, so the Pi needs neither.
#
#   ack2.c.in, ack3.c.in   ack 2 N and ack 3 N with N = 999999937, a
#                          sentinel the harness replaces with the input (it
#                          is the literal of one number node; the network
#                          does not depend on N)
#   churchK.c              K = 16 .. 24 (examples/churchK.lst)
#   empty.c                the program 0: the runtime with nothing to do
#
# Both GoI versions are compiled from these files: goi-rev with
# -DSHARE_SUCC, goi-jump with -DSHARE_SUCC -DJUMP (see versions.py).
set -euo pipefail
cd "$(dirname "$0")"
ROOT=../../..
(cd "$ROOT" && cabal build -v0 linsyst)
LS=$(cd "$ROOT" && cabal list-bin linsyst)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for m in 2 3; do
  { head -5 "$ROOT/examples/ack3-3.lst"; echo "ack $m 999999937"; } > "$tmp/ack$m.lst"
  "$LS" c "$tmp/ack$m.lst" "ack$m.c.in" > /dev/null
done
for k in 16 17 18 19 20 21 22 23 24; do
  "$LS" c "$ROOT/examples/church$k.lst" "church$k.c" > /dev/null
done
"$LS" c "$ROOT/examples/empty.lst" empty.c > /dev/null
grep -c 999999937 ack2.c.in ack3.c.in
