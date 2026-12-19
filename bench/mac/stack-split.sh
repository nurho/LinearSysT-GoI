#!/usr/bin/env bash
# HISTORICAL (29 Nov 2026): reproduces bench/mac/RESULTS.md; see bench/README.md.
# Running it overwrites the committed C in bench/mac/goi/ and goi-root/.
#
# Step 1: the iterator state, split by stack, under both t-node placements.
#
#     bench/mac/stack-split.sh            # about a minute on an M-series Mac
#
# For two4 and church16..church22 (and, as a contrast, ack 2 3 and ack 3 2,
# the only ones where the placements differ), generates the GoI C with t nodes on the
# free-variable edges (free, the default) and on the root edges of each
# step and base (root, linsyst --troot) into bench/mac/goi{,-root}/, builds
# it with -DMEMSTATS -DSTACKSPLIT -DSHARE_SUCC -DCOUNT and runs it once.
# Writes bench/mac/stack-split.csv:
#
#   peak_i_entries   height of the i stack on its own (entries)
#   peak_i_words     words in i (a pair 2, a bare count 1)
#   peak_s_entries, peak_s_words   all the s stacks together
#   peak_is_entries  i and all the s stacks together (the Haskell "max i")
#   max_s1_entries, max_s1_tag     the largest single t node's stack and its index
#   s_per_tag        tag:entries/words for every t node
#   peak_d_words, peak_m_bits, peak_token_bytes, jumps
set -euo pipefail
cd "$(dirname "$0")"
ROOT=$(cd ../.. && pwd)
CC=${CC:-cc}
CFLAGS=${CFLAGS:--O2}
PROGRAMS=${PROGRAMS:-two4 church16 church17 church18 church19 church20 church21 church22 ack2-3 ack3-2}
OUT=out
mkdir -p goi goi-root "$OUT"
LS=$(cd "$ROOT" && cabal list-bin linsyst)
(cd "$ROOT" && cabal build -v0 linsyst)

# Stack sizes as in bench/workloads: s and d per t node hold up to 2^k + 4096.
flags_for() {
  case $1 in
    two4|ack*) echo "" ;;
    church*) local k=${1#church}; echo "-DSMAX=((1<<$k)+4096) -DDMAX=((1<<$k)+4096)" ;;
  esac
}
field() { { grep -o " $2=[0-9.-]*" <<< " $1" || true; } | head -1 | cut -d= -f2; }

CSV=stack-split.csv
echo "program,placement,result,peak_i_entries,peak_i_words,peak_s_entries,peak_s_words,peak_is_entries,max_s1_entries,max_s1_tag,ntags,peak_d_words,peak_m_bits,peak_token_bytes,jumps,s_per_tag" > "$CSV"
for p in $PROGRAMS; do
  for pl in free root; do
    # --no-known-base: the network these Mac results were measured with (the
    # default before December 2026), so this script still reproduces them
    if [ $pl = free ]; then dir=goi; opt="--tfree --no-known-base"; else dir=goi-root; opt="--troot --no-known-base"; fi
    "$LS" $opt c "$ROOT/examples/$p.lst" "$dir/$p.c" > /dev/null
    bin="$OUT/split-$p-$pl"
    # shellcheck disable=SC2046
    $CC $CFLAGS -DSHARE_SUCC -DMEMSTATS -DSTACKSPLIT -DCOUNT $(flags_for $p) -o "$bin" "$dir/$p.c"
    err=$(mktemp)
    res=$("$bin" 2> "$err")
    mem=$(grep '^memstats' "$err"); split=$(grep '^stacksplit' "$err"); jumps=$(awk '/^jumps/ { print $2 }' "$err")
    rm -f "$err"
    nt=$(field "$split" ntags)
    per=; best=-1; bt=
    for ((t = 0; t < nt; t++)); do
      e=$(field "$split" "s${t}_entries"); w=$(field "$split" "s${t}_words")
      per="$per${per:+;}$t:$e/$w"
      if [ "$e" -gt "$best" ]; then best=$e; bt=$t; fi
    done
    echo "$p,$pl,$res,$(field "$split" peak_i_entries),$(field "$mem" peak_i_words),$(field "$split" peak_s_entries),$(field "$mem" peak_s_words),$(field "$split" peak_is_entries),$best,$bt,$nt,$(field "$mem" peak_d_words),$(field "$mem" peak_m_bits),$(field "$mem" peak_token_bytes),$jumps,$per" >> "$CSV"
    printf '  %-9s %-5s result %-8s i %s entries, s %s entries, d %s\n' "$p" "$pl" "$res" \
      "$(field "$split" peak_i_entries)" "$(field "$split" peak_s_entries)" "$(field "$mem" peak_d_words)"
  done
done
echo "Written to bench/mac/$CSV"
