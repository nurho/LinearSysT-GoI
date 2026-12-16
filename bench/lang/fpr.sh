#!/usr/bin/env bash
# The FPR2 Pi runs in three short commands, so nothing has to be pasted on the Pi.
#   bash bench/lang/fpr.sh prep     install, check, calibrate, print the time estimate (~1-1.5 h)
#   bash bench/lang/fpr.sh b        experiment B (ack2, ack3, church) and memory, then push them (~4-5 h)
#   bash bench/lang/fpr.sh a        experiment A (trimmed), then push it (~18 h)
#   bash bench/lang/fpr.sh rest     the memory pass, push, then experiment A, push
#   bash bench/lang/fpr.sh samen    follow-up: ack 3 12-15 at the same n, GoI-jump vs C, Haskell, Java
#   bash bench/lang/fpr.sh samein   follow-up: all six languages on the same input, ack 3 12 (~2.5-3 h)
#   bash bench/lang/fpr.sh run      b then a in one go
#   bash bench/lang/fpr.sh finish   summarise, then commit and push the results
# Run inside tmux. Every stage can be started again: finished parts are skipped.
set -u
cd "$(dirname "$0")/../.." || exit 1
ITEMS=empty,ack-2-3,ack-3-2,church-16
LOG=bench/lang/fpr-$(date +%Y%m%d-%H%M%S)-${1:-none}.log

# run.py stops after 45 minutes with status 75; start it again until it finishes
r() { while :; do python3 bench/lang/run.py "$@"; s=$?; [ $s -eq 75 ] || return $s; done; }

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
      echo "usage: bash bench/lang/fpr.sh prep|b|a|rest|samen|samein|run|finish"; return 2
      ;;
  esac
}

[ $# -eq 1 ] || { echo "usage: bash bench/lang/fpr.sh prep|b|a|rest|samen|samein|run|finish"; exit 2; }
stage "$1" 2>&1 | tee "$LOG"
s=${PIPESTATUS[0]}
echo
echo "== fpr.sh $1 finished with status $s (log: $LOG)"
exit $s
