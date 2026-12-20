#!/usr/bin/env bash
# Generate the profiling programs' C into WORK (default: a new temp dir):
#   ack3_N.c for N = 2 3 10 11 (ack 3 N, examples/ack3-3.lst's definitions),
#   church16.c, ch4.c (two two two (λx.Sx) 0, a small church16), empty.c.
# Mac-sized only: ack 3 12 and above, and church17 and above, are for the Pi.
# With OPT set (e.g. OPT=heights,regs) the C is written with --opt=$OPT.
# usage: [OPT=...] bench/profile/gen.sh [WORK]   (prints WORK)
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
WORK=${1:-$(mktemp -d)}
mkdir -p "$WORK"
(cd "$ROOT" && cabal build -v0 linsyst)
LS=$(cd "$ROOT" && cabal list-bin linsyst)
LSC=("$LS"); [ -n "${OPT:-}" ] && LSC+=("--opt=$OPT")
for n in 2 3 10 11; do
  { head -5 "$ROOT/examples/ack3-3.lst"; echo "ack 3 $n"; } > "$WORK/ack3_$n.lst"
  "${LSC[@]}" c "$WORK/ack3_$n.lst" "$WORK/ack3_$n.c" > /dev/null
done
{ sed -n 4,6p "$ROOT/examples/church16.lst"; printf '%s\n' 'two two two (\x. S x) 0'; } > "$WORK/ch4.lst"
"${LSC[@]}" c "$WORK/ch4.lst" "$WORK/ch4.c" > /dev/null
"${LSC[@]}" c "$ROOT/examples/church16.lst" "$WORK/church16.c" > /dev/null
"${LSC[@]}" c "$ROOT/examples/empty.lst" "$WORK/empty.c" > /dev/null
echo "$WORK"
