#!/usr/bin/env bash
# Ablations on throwaway copies of generated -DJUMP C, for profiling only:
#   nochecks  the stack and arena overflow/underflow checks removed
#   nofree    JFREE (giving back a popped cell at once) removed
# Each variant must give the same result and jump count as base.
# usage: bench/profile/ablate.sh WORK PROG...
set -u
cd "$1"; shift
mk() {  # mk VARIANT PROG
  local v=$1 p=$2 out=$p.$1.c
  cp $p.c $out
  case $v in
    base) ;;
    nochecks) python3 - "$out" <<'PY'
import sys,re
p=sys.argv[1]; s=open(p).read()
for pat in [r'if \(dp >= DMAX\) fail\("d overflow: raise -DDMAX"\); ',
            r'if \(mp >= MMAX\) fail\("m overflow: raise -DMMAX"\); ',
            r'if \(ip >= IMAX\) fail\("i overflow: raise -DIMAX"\); ',
            r'\n  if \(ap\[x\] > arenas\[x\] \+ ARENA\) fail\("arena overflow: raise -DARENA \(bytes per arena\)"\);',
            r'if \(!c\) fail\("m underflow"\); ',
            r'if \(!c_\) fail\("s underflow"\); ',
            r'if \(rp >= RMAX\) fail\("record overflow: raise -DRMAX"\); ',
            r'if \(sp\[t\] >= SMAX\) fail\("s overflow: raise -DSMAX \(per t node\)"\); ',
            r'if \(sp\[t\] <= 0\) fail\("s underflow"\); ']:
    s, n = re.subn(pat, '', s)
s = s.replace('#define MPOP() (mp <= 0 ? (fail("m underflow"), 0) : ms[--mp])', '#define MPOP() (ms[--mp])')
open(p,'w').write(s)
PY
    ;;
    nofree) sed -i '' 's|^#define JFREE(x, c, n) do .*$|#define JFREE(x, c, n) ((void)0)|' $out ;;
  esac
}
meas() { ( ulimit -t 20; /usr/bin/time -l "$@" ) 2>&1 | awk '/^jumps/{printf "%s | ", $0} /^answer/{printf "%s | ", $0} /instructions retired/{printf "instr %s ", $1} /cycles elapsed/{printf "cycles %s ", $1} /real/{printf "real %s ", $1} /maximum resident/{printf "rss %s ", $1} /^[0-9]+$/{printf "result %s ", $1}'; echo; }
for p in "$@"; do for v in base nochecks nofree; do
  mk $v $p
  cc -O2 -DSHARE_SUCC -DJUMP -o $p.$v $p.$v.c && cc -O2 -DSHARE_SUCC -DJUMP -DCOUNT -o $p.$v.count $p.$v.c
  echo "== $p $v"; meas ./$p.$v; meas ./$p.$v.count
done; done
