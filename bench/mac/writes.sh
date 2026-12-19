#!/usr/bin/env bash
# HISTORICAL (29 Nov 2026): reproduces bench/mac/RESULTS.md; see bench/README.md.
# Running it overwrites the committed C in bench/mac/goi/ and goi-root/.
#
# Step 2: total memory written (or allocated), and peak live bytes, for every
# implementation on the same programs. macOS only (uses otool).
#
#     bench/mac/writes.sh                 # a few minutes
#     ACK33=1 bench/mac/writes.sh         # also GoI ack 3 3 (see below)
#
# Implementations and what is counted:
#
#   goi (free, root)  GoI C with -DSHARE_SUCC -DWRITESTATS -DMEMSTATS, t nodes on
#                     the free-variable edges (goi/) or the root edges (goi-root/).
#                     written = every write to the token (m bits + i/s/d words,
#                     pushed and updated in place); peak = peak_token_bytes.
#   naive             naive closure C with -DALLOCSTATS -DMEMSTATS.
#                     written = total bytes handed out by its allocator;
#                     peak = call stack + heap (from -DMEMSTATS).
#   hand              bench/conventional/{ack,twoN}.c. written = frames written
#                     x frame size; frames are counted by conventional/*-calls.c
#                     and the frame size is read from the disassembly of the
#                     unmodified -O2 build (otool -tv: the prologue's stp/sub sp).
#                     peak = main's frame + deepest nesting x frame size.
#   ghc               bench/haskell/Church.hs, ghc -O2, +RTS -s: written = bytes
#                     allocated in the heap; peak = maximum residency.
#
# GoI ack 3 3: the -DWRITESTATS run alone takes about a minute per placement;
# its peak comes from ack33-memstats-*.txt if present (made with -DMEMSTATS,
# several minutes per placement), else is left empty.
#
# Writes bench/mac/writes.csv and prints it.
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(cd ../.. && pwd)
CC=${CC:-cc}
CFLAGS=${CFLAGS:--O2}
GHC=${GHC:-ghc}
OUT=out
mkdir -p goi goi-root "$OUT"
(cd "$ROOT" && cabal build -v0 linsyst)
LS=$(cd "$ROOT" && cabal list-bin linsyst)

PROGRAMS=(ack2-3 ack3-2 two4 church16 church18 church20 church22)
[ "${ACK33:-0}" = 1 ] && PROGRAMS+=(ack3-3)

field() { { grep -o " $2=[0-9.-]*" <<< " $1" || true; } | head -1 | cut -d= -f2; }
goi_flags() {
  case $1 in church*) local k=${1#church}; echo "-DSMAX=((1<<$k)+4096) -DDMAX=((1<<$k)+4096)" ;; *) echo "" ;; esac
}
hand_args() {   # source, -D flags and arguments of the hand-written C for $1
  case $1 in
    ack*)     local mn=${1#ack}; echo "ack|-|${mn%-*} ${mn#*-}" ;;
    two4)     echo "twoN|-DN=65536|" ;;
    church*)  echo "twoN|-DN=$((1 << ${1#church}))|" ;;
  esac
}

# Frame size of a function in an -O2 object file, from its prologue:
# "stp ..., [sp, #-0xNN]!" or "sub sp, sp, #0xNN"; 0 if it never moves sp.
frame_bytes() {   # $1 = object, $2 = symbol
  local h
  h=$(otool -tv "$1" | awk -v f="_$2:" '
    $0 == f { on = 1; next }
    on && /^_/ { exit }
    on && /sub\tsp, sp, #0x/ { sub(/.*#0x/, ""); print; exit }
    on && /stp\t.*\[sp, #-0x[0-9a-f]+\]!/ { s = $0; sub(/.*#-0x/, "", s); sub(/\].*/, "", s); print s; exit }')
  if [ -n "$h" ]; then printf '%d\n' "0x$h"; else echo 0; fi
}

CSV=writes.csv
echo "program,implementation,placement,bytes_written_or_allocated,peak_live_bytes,metric,detail" > "$CSV"
add() { echo "$1" >> "$CSV"; echo "  $1"; }

# --- hand-written C: frame sizes from the disassembly ------------------------
$CC $CFLAGS -c -o "$OUT/ack.o" ../conventional/ack.c
$CC $CFLAGS -c -o "$OUT/twoN.o" ../conventional/twoN.c
F_ACK=$(frame_bytes "$OUT/ack.o" ack)
F_ACKMAIN=$(frame_bytes "$OUT/ack.o" main)
F_SUCC=$(frame_bytes "$OUT/twoN.o" succ)
F_TWOMAIN=$(frame_bytes "$OUT/twoN.o" main)
{ echo "# otool -tv of the -O2 objects (frame sizes used by writes.sh)"
  echo "# ack: $F_ACK bytes, main (ack.c): $F_ACKMAIN, succ: $F_SUCC, main (twoN.c): $F_TWOMAIN"
  otool -tv "$OUT/ack.o"; otool -tv "$OUT/twoN.o"; } > disasm-conventional.txt
echo "frame sizes: ack $F_ACK, main(ack.c) $F_ACKMAIN, succ $F_SUCC, main(twoN.c) $F_TWOMAIN bytes"
$CC $CFLAGS -o "$OUT/ack-calls" conventional/ack-calls.c

# --- GHC ---------------------------------------------------------------------
GHC_BIN=
if command -v "$GHC" > /dev/null; then
  mkdir -p "$OUT/hs"
  "$GHC" -O2 -rtsopts -outputdir "$OUT/hs" -o "$OUT/church" ../haskell/Church.hs > "$OUT/hs/build.log" 2>&1 && GHC_BIN=$OUT/church
fi

for p in "${PROGRAMS[@]}"; do
  echo "== $p"
  # GoI, both placements
  for pl in free root; do
    # --no-known-base: the network these Mac results were measured with (the
    # default before December 2026), so this script still reproduces them
    if [ $pl = free ]; then dir=goi; opt="--tfree --no-known-base"; else dir=goi-root; opt="--troot --no-known-base"; fi
    "$LS" $opt c "$ROOT/examples/$p.lst" "$dir/$p.c" > /dev/null
    if [ "$p" = ack3-3 ]; then
      # -DWRITESTATS only (MEMSTATS is several times slower); timed
      # shellcheck disable=SC2046
      $CC $CFLAGS -DSHARE_SUCC -DWRITESTATS -o "$OUT/w-$p-$pl" "$dir/$p.c"
      t0=$(date +%s)
      res=$("$OUT/w-$p-$pl" 2> "$OUT/w-$p-$pl.err")
      secs=$(( $(date +%s) - t0 ))
      err=$(cat "$OUT/w-$p-$pl.err")
      mem=$(grep '^memstats' "ack33-memstats-$pl.txt" 2> /dev/null || true)
      extra=" seconds=$secs"
    else
      # shellcheck disable=SC2046
      $CC $CFLAGS -DSHARE_SUCC -DWRITESTATS -DMEMSTATS $(goi_flags "$p") -o "$OUT/w-$p-$pl" "$dir/$p.c"
      res=$("$OUT/w-$p-$pl" 2> "$OUT/w-$p-$pl.err")
      err=$(cat "$OUT/w-$p-$pl.err"); mem=$err; extra=
    fi
    w=$(grep '^writestats' <<< "$err")
    detail="result=$res m_bits=$(field "$w" m_bits) i_push=$(field "$w" i_push_words) i_update=$(field "$w" i_update_words) s_push=$(field "$w" s_push_words) d_push=$(field "$w" d_push_words) d_update=$(field "$w" d_update_words) (words)$extra"
    add "$p,goi,$pl,$(field "$w" total_bytes),$(field "$mem" peak_token_bytes),token bytes written; peak token,$detail"
  done
  # naive closure C
  "$LS" cnaive "$ROOT/examples/$p.lst" "$OUT/$p.naive.c" > /dev/null
  $CC $CFLAGS -DALLOCSTATS -DMEMSTATS -o "$OUT/a-$p-naive" "$OUT/$p.naive.c"
  res=$("$OUT/a-$p-naive" 2> "$OUT/a-$p-naive.err"); err=$(cat "$OUT/a-$p-naive.err")
  st=$(field "$err" peak_stack_bytes); hp=$(field "$err" peak_heap_bytes)
  add "$p,naive,-,$(field "$err" alloc_bytes),$((st + hp)),heap bytes allocated; peak stack + heap,result=$res allocs=$(field "$err" allocs) applies=$(field "$err" applies) iter_calls=$(field "$err" iter_calls) stack=$st heap=$hp"
  # hand-written C
  IFS='|' read -r src dflags args <<< "$(hand_args "$p")"
  if [ "$src" = ack ]; then
    # shellcheck disable=SC2086
    res=$("$OUT/ack-calls" $args 2> "$OUT/c-$p.err"); err=$(cat "$OUT/c-$p.err")
    fr=$(field "$err" frames); mx=$(field "$err" max_frames)
    add "$p,hand,-,$((fr * F_ACK)),$((F_ACKMAIN + mx * F_ACK)),frames x frame size; main frame + deepest frames,result=$res calls=$(field "$err" calls) frames=$fr frame_bytes=$F_ACK max_frames=$mx main_frame=$F_ACKMAIN"
  else
    $CC $CFLAGS "$dflags" -o "$OUT/c-$p" conventional/twoN-calls.c
    res=$("$OUT/c-$p" 2> "$OUT/c-$p.err"); err=$(cat "$OUT/c-$p.err")
    c=$(field "$err" calls)
    add "$p,hand,-,$((c * F_SUCC)),$((F_TWOMAIN + F_SUCC)),calls x frame size; main frame + succ frame,result=$res calls=$c frame_bytes=$F_SUCC main_frame=$F_TWOMAIN"
  fi
  # GHC
  if [ -n "$GHC_BIN" ]; then
    case $p in ack*) mn=${p#ack}; gargs="ack ${mn%-*} ${mn#*-}" ;; *) gargs=$p ;; esac
    # shellcheck disable=SC2086
    res=$("$GHC_BIN" $gargs +RTS -s -RTS 2> "$OUT/g-$p.err")
    rts=$(tr -d , < "$OUT/g-$p.err")
    alloc=$(awk '/bytes allocated in the heap/ { print $1 }' <<< "$rts")
    resid=$(awk '/bytes maximum residency/ { print $1 }' <<< "$rts")
    copied=$(awk '/bytes copied during GC/ { print $1 }' <<< "$rts")
    add "$p,ghc,-,$alloc,$resid,heap bytes allocated; max residency,result=$res copied_during_GC=$copied"
  fi
done
echo "Written to bench/mac/$CSV"
