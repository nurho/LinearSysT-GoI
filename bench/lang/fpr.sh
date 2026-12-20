#!/usr/bin/env bash
# The FPR2 Pi runs in three short commands, so nothing has to be pasted on the Pi.
#   bash bench/lang/fpr.sh prep     install, check, calibrate, print the time estimate (~1-1.5 h)
#   bash bench/lang/fpr.sh b        experiment B (ack2, ack3, church) and memory, then push them (~4-5 h)
#   bash bench/lang/fpr.sh a        experiment A (trimmed), then push it (~18 h)
#   bash bench/lang/fpr.sh rest     the memory pass, push, then experiment A, push
#   bash bench/lang/fpr.sh samen    follow-up: ack 3 12-15 at the same n, GoI-jump vs C, Haskell, Java
#   bash bench/lang/fpr.sh samein   follow-up: all six languages on the same input, ack 3 12 (~2.5-3 h)
#   bash bench/lang/fpr.sh expc2    Experiment C extended: ack 3 15-16, GoI-jump vs C, Haskell, Java (~11 h)
#   bash bench/lang/fpr.sh expc3    the same for ack 3 17, 3 rounds (~26-27 h)
#   bash bench/lang/fpr.sh kbrerun  A on church-16 and empty, GoI with and without known-base, and C;
#                                   then the memory pass on them (~3 h)
#   bash bench/lang/fpr.sh opt      A on ack-3-12, church-16 and empty: GoI-jump from the default C and
#                                   from --opt=heights,regs,fuse (goi-jump-opt), and C; then the memory
#                                   pass on them (the time estimate is printed first)
#   bash bench/lang/fpr.sh run      b then a in one go
#   bash bench/lang/fpr.sh finish   summarise, then commit and push the results
# Run inside tmux. Every stage can be started again: finished parts are skipped.
set -u
cd "$(dirname "$0")/../.." || exit 1
ITEMS=empty,ack-2-3,ack-3-2,church-16
LOG=bench/lang/fpr-$(date +%Y%m%d-%H%M%S)-${1:-none}.log

# run.py stops after 45 minutes with status 75; start it again until it finishes
r() { while :; do python3 bench/lang/run.py "$@"; s=$?; [ $s -eq 75 ] || return $s; done; }

# the result folder of a stage: the latest one with this name that the stage
# has not finished (no FPR-DONE), so a stage started again on a later day
# resumes it, else a new one dated today
outdir() {
  local d
  d=$(ls -d bench/results-*-lang-"$1" 2>/dev/null | tail -1)
  if [ -n "$d" ] && [ ! -e "$d/FPR-DONE" ]; then echo "$d"; else echo "bench/results-$(date +%F)-lang-$1"; fi
}

# stop if another measurement is running: a leftover run.py or blockrun
# spoiled one run before (it shares the Pi's cores and power rails)
alone() {
  local p
  p=$(pgrep -f 'bench/lang/run.py|blockrun' 2>/dev/null | tr '\n' ',' | sed 's/,$//')
  if [ -n "$p" ]; then
    echo "WARNING: another run.py or blockrun is running; stop it first (kill the PIDs below), then start again:"
    ps -o pid=,args= -p "$p"
    return 1
  fi
}

# Experiment C (same n) measured whole single runs; the extended stages use N = 1
# and predict each run's time from those results instead of a pilot run
SAME_N=bench/results-2026-12-14-lang-same-n,bench/results-2026-12-16-lang-same-input

# commit and push the result folders, calibration and logs so far
push() {
  git add bench/lang/calibration.json bench/lang/fpr-*.log bench/results-*-lang-* 2>/dev/null
  git commit -q -m "$1" && git push -q && echo "pushed: $1"
}

stage() {
  case "$1" in
    prep)
      sh bench/lang/setup-pi.sh || return
      bench/lang/check.sh || return
      r calibrate --max-run 600 || return
      python3 bench/lang/run.py a-core --items "$ITEMS" --repeats 5 --estimate-only
      ;;
    b)
      r b-ack2 --max-run 600 || return
      r b-ack3 --max-run 600 || return
      r b-church || return
      r memory || return
      push "Pi results: B (ack2, ack3, church) and memory"
      ;;
    rest)
      # after B: finish the memory pass, push, then A, push
      r memory || return
      push "Pi results: memory"
      r a-core --items "$ITEMS" --repeats 5 || return
      push "Pi results: A (trimmed)"
      ;;
    samen)
      # follow-up: Ackermann at the SAME n for GoI with the jump and the
      # compiled languages, as whole single runs (N = 1 or 2), 5 rounds (~3.5-4 h)
      r a-core --items ack-3-12,ack-3-13,ack-3-14,ack-3-15 --versions goi-jump,c,haskell,java \
        --repeats 5 --block-budget 2400 --out bench/results-2026-12-14-lang-same-n || return
      python3 bench/lang/summarise.py || true
      push "Pi results: Ackermann at the same n (follow-up)"
      ;;
    samein)
      # follow-up: every language on the SAME input (ack 3 12), for a direct
      # comparison; the same N for every version, as in A; 5 rounds (~2.5-3 h)
      python3 bench/lang/run.py a-core --items ack-3-12 --versions goi-jump,c,haskell,java,python,pypy \
        --repeats 5 --block-budget 2400 --out bench/results-2026-12-16-lang-same-input --estimate-only
      r a-core --items ack-3-12 --versions goi-jump,c,haskell,java,python,pypy \
        --repeats 5 --block-budget 2400 --out bench/results-2026-12-16-lang-same-input || return
      python3 bench/lang/summarise.py || true
      push "Pi results: all languages on the same input (ack 3 12)"
      ;;
    expc2)
      # Experiment C extended: ack 3 15 and 16 at the same n, whole single runs
      # (N = 1, the same for every version), 5 rounds; the time per run is
      # predicted from Experiment C (ack 3 12-15), so no pilot run is spent
      alone || return
      local o; o=$(outdir expc-ext)
      local args=(a-core --items ack-3-15,ack-3-16 --versions goi-jump,c,haskell,java --repeats 5
                  --fixed-n 1 --predict-from "$SAME_N" --block-budget 10800 --out "$o")
      python3 bench/lang/run.py "${args[@]}" --estimate-only || return
      r "${args[@]}" || return
      python3 bench/lang/summarise.py || true
      date > "$o/FPR-DONE"
      push "Pi results: Experiment C extended (ack 3 15, 16)"
      ;;
    expc3)
      # the same for ack 3 17: one run of Haskell, the slowest, is about 4 h;
      # the block budget (10 h) covers it; 3 rounds
      alone || return
      local o; o=$(outdir expc-ext-17)
      local args=(a-core --items ack-3-17 --versions goi-jump,c,haskell,java --repeats 3
                  --fixed-n 1 --predict-from "$SAME_N" --block-budget 36000 --out "$o")
      python3 bench/lang/run.py "${args[@]}" --estimate-only || return
      r "${args[@]}" || return
      python3 bench/lang/summarise.py || true
      date > "$o/FPR-DONE"
      push "Pi results: Experiment C extended (ack 3 17)"
      ;;
    kbrerun)
      # the known-base optimisation (now the default) against the old GoI
      # network, in the same session: A on church-16 with empty as the
      # reference (the same N for every version), 5 rounds; then the memory
      # pass for the same items and versions, into the same folder
      alone || return
      local o; o=$(outdir kb)
      local vs=goi-rev,goi-jump,goi-rev-nokb,goi-jump-nokb,c
      python3 bench/lang/run.py a-core --items church-16,empty --versions $vs --repeats 5 --out "$o" --estimate-only || return
      r a-core --items church-16,empty --versions $vs --repeats 5 --out "$o" || return
      r memory --items church-16,empty --versions $vs --out "$o" || return
      python3 bench/lang/summarise.py || true
      date > "$o/FPR-DONE"
      push "Pi results: known-base default against the old network (church-16, empty)"
      ;;
    opt)
      # the leaping machine's C with --opt=heights,regs,fuse (goi-jump-opt,
      # bench/lang/goi-opt/) against the default C (goi-jump), the same
      # machine with the same jump counts, and C: A with empty as the
      # reference, 5 rounds; then the memory pass, into the same folder
      alone || return
      local o; o=$(outdir opt)
      local vs=goi-jump,goi-jump-opt,c
      python3 bench/lang/run.py a-core --items ack-3-12,church-16,empty --versions $vs --repeats 5 --out "$o" --estimate-only || return
      r a-core --items ack-3-12,church-16,empty --versions $vs --repeats 5 --out "$o" || return
      r memory --items ack-3-12,church-16,empty --versions $vs --out "$o" || return
      python3 bench/lang/summarise.py || true
      date > "$o/FPR-DONE"
      push "Pi results: the leaping machine's --opt=heights,regs,fuse C against the default C"
      ;;
    a)
      r a-core --items "$ITEMS" --repeats 5 || return
      push "Pi results: A (trimmed)"
      ;;
    run)
      # B and memory first (about 4-5 h), then A, whose interleaved rounds each
      # finish whole: if time runs out, the completed rounds are still usable
      r b-ack2 --max-run 600
      r b-ack3 --max-run 600
      r b-church
      r memory
      r a-core --items "$ITEMS" --repeats 5
      ;;
    finish)
      python3 bench/lang/summarise.py || return
      git add bench/lang/calibration.json bench/lang/fpr-*.log bench/results-*-lang-* &&
        git commit -m "Pi results: a-core (trimmed), B ack2/ack3/church, memory" &&
        git push
      ;;
    *)
      echo "usage: bash bench/lang/fpr.sh prep|b|a|rest|samen|samein|expc2|expc3|kbrerun|opt|run|finish"; return 2
      ;;
  esac
}

[ $# -eq 1 ] || { echo "usage: bash bench/lang/fpr.sh prep|b|a|rest|samen|samein|expc2|expc3|kbrerun|opt|run|finish"; exit 2; }
stage "$1" 2>&1 | tee "$LOG"
s=${PIPESTATUS[0]}
echo
echo "== fpr.sh $1 finished with status $s (log: $LOG)"
exit $s
