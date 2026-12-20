#!/usr/bin/env bash
# Semantic check: does the working tree's linsyst behave exactly like the
# linsyst of a reference commit?
#
#   scripts/semcheck.sh [--big] [--test] [BASE]      (BASE defaults to origin/main)
#
# It builds linsyst from BASE (in a temporary git worktree) and from the
# working tree, runs both on the same inputs, and compares their outputs
# byte for byte. The base's binary and outputs are cached under
# $TMPDIR/linsyst-semcheck/ by commit (and by this script's own hash), so a
# second check against the same base runs only the working tree (about
# 2 minutes).
#
#  1. Machines, for each small program (examples/ that the Haskell machine
#     runs in about a second, the test suite's example list, and the paper's
#     trace programs) under every configuration: 7 network option sets
#     (default, --tpaper, --troot, --tfree, --per-iterator, --no-known-base,
#     --per-iterator --no-known-base), each with and without --share:
#       run          result, jumps, stack heights and peaks
#       --jump run   the leaping machine, and the answer journeys of the
#                    reversible run
#       back         the backward run's final token
#       trace        line count, SHA-256 and last line (the final token)
#     stdout, stderr and the exit status are compared separately. The trace
#     of ack 3 2 (3.5M lines) is taken only for the default network, with
#     and without --share. --big adds church16 with --share (run and
#     --jump run; about 3 minutes per build).
#  2. Generated C: `linsyst c` for every program in examples/ and the bench
#     programs (ack 2 N and ack 3 N for the bench/lang templates and for
#     N = 12..17), under the 7 network option sets; `linsyst cnaive` for
#     the same programs. The C is only generated, never run.
#  3. Committed generated C: bench/lang/goi/, bench/lang/goi-nokb/ and
#     bench/lang/goi-opt/ (as bench/lang/goi/gen.sh writes them; goi-opt/ is
#     skipped if absent, as at older commits) and bench/goi/ (--tfree, as
#     bench/gen.sh writes them) against the working tree's linsyst.
#
# --test also runs `cabal test` on the working tree.
#
# Prints a summary and exits 0 if everything is identical, 1 otherwise. The
# outputs are kept in $TMPDIR/linsyst-semcheck/run-*/ (base/ and new/) for
# inspection with diff -r (base/ links to the cached base outputs). Builds run under nice with -j2.
set -euo pipefail

BIG=0; TEST=0; BASE=origin/main
for a in "$@"; do
  case $a in
    --big) BIG=1 ;;
    --test) TEST=1 ;;
    -h|--help) sed -n 2,40p "$0"; exit 0 ;;
    -*) echo "semcheck: unknown option $a" >&2; exit 2 ;;
    *) BASE=$a ;;
  esac
done

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
BASE_SHA=$(git rev-parse --verify "$BASE^{commit}")
WORK=${TMPDIR:-/tmp}; WORK=${WORK%/}/linsyst-semcheck
mkdir -p "$WORK"
RUN=$(mktemp -d "$WORK/run-XXXXXX")
echo "semcheck: base $BASE (${BASE_SHA:0:7}) against the working tree; output in $RUN"

# --- build both ----------------------------------------------------------------

BASE_BIN=$WORK/linsyst-$BASE_SHA
if [ ! -x "$BASE_BIN" ]; then
  wt=$WORK/wt-$BASE_SHA
  rm -rf "$wt"; git worktree prune
  git worktree add -q --detach "$wt" "$BASE_SHA"
  echo "semcheck: building the base (cached afterwards)"
  (cd "$wt" && nice cabal build -v0 -j2 linsyst && cp "$(cabal list-bin linsyst)" "$BASE_BIN")
  git worktree remove --force "$wt"
fi
echo "semcheck: building the working tree"
nice cabal build -v0 -j2 linsyst
NEW_BIN=$(cabal list-bin linsyst)

# --- inputs ---------------------------------------------------------------------

P=$RUN/programs; mkdir -p "$P"
DEFS='add  = \m n. iter m (\x. S x) n;
mult = \m n. iter m (add n) 0;
two  = \f x. iter 2 f x;
ack  = \m n. (iter m (\g u. iter (S u) g 1) (\x. S x)) n;'
k=0
while IFS= read -r src; do
  [ -n "$src" ] || continue
  k=$((k + 1)); printf '%s\n%s\n' "$DEFS" "$src" > "$P/t$(printf %02d $k).lst"
done <<'EOF'
add 2 3
mult 3 4
two two (\x. S x) 0
two two two (\x. S x) 0
iter 0 (\x. S x) 7
let <a, b> = <2, 5> in iter a (\x. S x) b
(\p. let <a, b> = p in iter b (\y. S (S y)) a) <1, 3>
(\f. iter 2 f (\y. S y)) (\h u. h (S u)) 0
let <f, g> = <\x. S x, \y. S (S y)> in f (g 0)
(\x. S x) 3
iter 2 (\x. S x) 3
two (\f x. iter (S 0) f x) (\y. S y) 0
(\f x. iter 2 f x) (\f x. iter 1 f x) (\y. y) 0
EOF
for f in add mult iter-add pairs succ3 empty ack2-3 ack3-2; do cp "examples/$f.lst" "$P/$f.lst"; done

# bench programs, C only
B=$RUN/bench; mkdir -p "$B"
for f in examples/*.lst; do cp "$f" "$B/"; done
for m in 2 3; do
  for n in 999999937 12 13 14 15 16 17; do
    { head -5 examples/ack3-3.lst; echo "ack $m $n"; } > "$B/ack$m-$n.lst"
  done
done

NETS=("" "--tpaper" "--troot" "--tfree" "--per-iterator" "--no-known-base" "--per-iterator --no-known-base")
tag() { local t=${1// /}; t=${t//--/_}; echo "net${t:-_default}"; }

# --- run one build ----------------------------------------------------------------

# cap one command at 10 minutes; nothing here should come near it
cap() { perl -e 'alarm shift; exec @ARGV' 600 "$@"; }

# out DIR NAME CMD...: stdout, stderr and status of CMD into DIR/NAME.*
out() {
  local d=$1 n=$2; shift 2
  local s=0; cap "$@" > "$d/$n.out" 2> "$d/$n.err" || s=$?
  echo "$s" > "$d/$n.status"
}

# trace: line count, SHA-256 and last line, in one pass, without keeping it
SUMMARY='import hashlib, sys
h = hashlib.sha256(); n = 0; last = b""
for line in sys.stdin.buffer:
    h.update(line); n += 1; last = line
print(n); print(h.hexdigest()); print(last.decode().rstrip("\n"))'
trace_summary() {
  local d=$1; shift
  set +o pipefail
  cap "$@" 2> "$d/trace.err" | python3 -c "$SUMMARY" > "$d/trace.out"
  local s=${PIPESTATUS[0]}
  set -o pipefail
  echo "$s" > "$d/trace.status"
}

one_build() {
  local bin=$1 dst=$2
  mkdir -p "$dst"
  # 1. machines
  for f in "$P"/*.lst; do
    local name; name=$(basename "$f" .lst)
    for net in "${NETS[@]}"; do
      for share in "" "--share"; do
        local d="$dst/machine/$name/$(tag "$net")${share:+_share}"
        mkdir -p "$d"
        # shellcheck disable=SC2086
        out "$d" run nice "$bin" $net $share run "$f"
        # shellcheck disable=SC2086
        out "$d" jump nice "$bin" $net $share --jump run "$f"
        # shellcheck disable=SC2086
        out "$d" back nice "$bin" $net $share back "$f"
        if [ "$name" != ack3-2 ] || [ -z "$net" ]; then
          # shellcheck disable=SC2086
          trace_summary "$d" nice "$bin" $net $share trace "$f"
        fi
      done
    done
  done
  if [ $BIG = 1 ]; then
    local d="$dst/machine/church16/share"; mkdir -p "$d"
    out "$d" run nice "$bin" --share run examples/church16.lst
    out "$d" jump nice "$bin" --share --jump run examples/church16.lst
  fi
  # 2. generated C
  for f in "$B"/*.lst; do
    local name; name=$(basename "$f" .lst)
    local d="$dst/c/$name"; mkdir -p "$d"
    for net in "${NETS[@]}"; do
      # shellcheck disable=SC2086
      out "$d" "$(tag "$net").gen" "$bin" $net c "$f" "$d/$(tag "$net").c"
    done
    out "$d" naive.gen "$bin" cnaive "$f" "$d/naive.c"
    # the "wrote PATH" line names the build's own folder: drop it
    rm -f "$d"/*.gen.out
  done
}

# the base's outputs depend only on the base commit and this script: cache them
BASE_OUT=$WORK/out-$BASE_SHA-$(shasum -a 256 "$0" | cut -c1-12)-big$BIG
if [ ! -d "$BASE_OUT" ]; then
  echo "semcheck: running the base (cached afterwards)"
  one_build "$BASE_BIN" "$BASE_OUT.tmp"
  mv "$BASE_OUT.tmp" "$BASE_OUT"
else
  echo "semcheck: the base's outputs are cached"
fi
ln -s "$BASE_OUT" "$RUN/base"
echo "semcheck: running the working tree"
one_build "$NEW_BIN" "$RUN/new"

# --- compare --------------------------------------------------------------------

fail=0
nfiles=$(cd "$RUN/new" && find . -type f | wc -l | tr -d ' ')
if diff -rq "$RUN/base/" "$RUN/new/" > "$RUN/diff.txt"; then
  echo "semcheck: machines and generated C: identical ($nfiles files)"
else
  fail=1
  echo "semcheck: machines and generated C: DIFFER ($(wc -l < "$RUN/diff.txt" | tr -d ' ') files; list in $RUN/diff.txt):"
  head -20 "$RUN/diff.txt"
fi
stuck=$(grep -l . "$RUN"/new/machine/*/*/run.err 2>/dev/null | wc -l | tr -d ' ')
echo "semcheck: ($stuck machine runs print an error, e.g. --per-iterator where it gets stuck; compared like the rest)"

# 3. committed generated C, against the working tree
C=$RUN/committed; mkdir -p "$C"
cdiff=0
for opt in "" --no-known-base --opt=heights,regs,fuse; do
  case $opt in
    "") dir=bench/lang/goi ;;
    --no-known-base) dir=bench/lang/goi-nokb ;;
    *) dir=bench/lang/goi-opt ;;
  esac
  [ -d "$dir" ] || continue
  for m in 2 3; do
    # shellcheck disable=SC2086
    "$NEW_BIN" $opt c "$B/ack$m-999999937.lst" "$C/x.c" > /dev/null
    cmp -s "$C/x.c" "$dir/ack$m.c.in" || { cdiff=$((cdiff + 1)); echo "  differs: $dir/ack$m.c.in"; }
  done
  for f in "$dir"/church*.c "$dir"/empty.c; do
    n=$(basename "$f" .c)
    # shellcheck disable=SC2086
    "$NEW_BIN" $opt c "examples/$n.lst" "$C/x.c" > /dev/null
    cmp -s "$C/x.c" "$f" || { cdiff=$((cdiff + 1)); echo "  differs: $f"; }
  done
done
for f in bench/goi/*.c; do
  n=$(basename "$f" .c)
  "$NEW_BIN" --tfree c "examples/$n.lst" "$C/x.c" > /dev/null
  cmp -s "$C/x.c" "$f" || { cdiff=$((cdiff + 1)); echo "  differs: $f"; }
done
ncomm=$(ls bench/lang/goi/*.c* bench/lang/goi-nokb/*.c* bench/goi/*.c 2>/dev/null | wc -l | tr -d ' ')
[ -d bench/lang/goi-opt ] && ncomm=$((ncomm + $(ls bench/lang/goi-opt/*.c* | wc -l | tr -d ' ')))
if [ $cdiff = 0 ]; then
  echo "semcheck: committed generated C: all $ncomm files are what the working tree writes"
else
  fail=1; echo "semcheck: committed generated C: $cdiff of $ncomm files DIFFER"
fi

if [ $TEST = 1 ]; then
  echo "semcheck: cabal test"
  if nice cabal test -v0 -j2 --test-show-details=direct > "$RUN/cabal-test.log" 2>&1; then
    echo "semcheck: cabal test: $(grep -c '  pass  ' "$RUN/cabal-test.log") checks passed, $(grep -c 'OK, passed' "$RUN/cabal-test.log") QuickCheck properties passed"
  else
    fail=1; echo "semcheck: cabal test FAILED (log: $RUN/cabal-test.log)"; tail -5 "$RUN/cabal-test.log"
  fi
fi

if [ $fail = 0 ]; then echo "semcheck: PASS"; else echo "semcheck: FAIL"; fi
exit $fail
