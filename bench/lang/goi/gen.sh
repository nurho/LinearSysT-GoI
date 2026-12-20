#!/usr/bin/env bash
# Generate the GoI C for bench/lang from ../../../examples, with linsyst's
# default network (--tpaper, the paper's placement, with the Section 5
# known-base optimisation), here in goi/, and the same with --no-known-base
# (the default before December 2026) in ../goi-nokb/ for the goi-*-nokb
# versions, and with --opt=heights,regs,fuse (the leaping machine's fastest
# C on the Mac, docs/performance.md) in ../goi-opt/ for goi-jump-opt. Run on
# a machine with GHC and cabal; the output is committed, so the Pi needs
# neither.
#
#   ack2.c.in, ack3.c.in   ack 2 N and ack 3 N with N = 999999937, a
#                          sentinel the harness replaces with the input (it
#                          is the literal of one number node; the network
#                          does not depend on N)
#   churchK.c              K = 16 .. 24 (examples/churchK.lst)
#   empty.c                the program 0: the runtime with nothing to do
#
# Both GoI versions are compiled from these files: goi-rev with
# -DSHARE_SUCC, goi-jump with -DSHARE_SUCC -DJUMP (see versions.py); the
# -nokb versions the same from ../goi-nokb/, and goi-jump-opt with
# -DSHARE_SUCC -DJUMP from ../goi-opt/.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=../../..
(cd "$ROOT" && cabal build -v0 linsyst)
LS=$(cd "$ROOT" && cabal list-bin linsyst)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p ../goi-nokb ../goi-opt
for opt in "" --no-known-base --opt=heights,regs,fuse; do
  case $opt in
    "") dir=. ;;
    --no-known-base) dir=../goi-nokb ;;
    *) dir=../goi-opt ;;
  esac
  for m in 2 3; do
    { head -5 "$ROOT/examples/ack3-3.lst"; echo "ack $m 999999937"; } > "$tmp/ack$m.lst"
    "$LS" $opt c "$tmp/ack$m.lst" "$dir/ack$m.c.in" > /dev/null
  done
  for k in 16 17 18 19 20 21 22 23 24; do
    "$LS" $opt c "$ROOT/examples/church$k.lst" "$dir/church$k.c" > /dev/null
  done
  "$LS" $opt c "$ROOT/examples/empty.lst" "$dir/empty.c" > /dev/null
  grep -c 999999937 "$dir/ack2.c.in" "$dir/ack3.c.in"
done
