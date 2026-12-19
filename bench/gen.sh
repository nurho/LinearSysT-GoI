#!/usr/bin/env bash
# HISTORICAL (24 Nov 2026): the first harness, superseded by bench/lang/.
# Kept to reproduce results-2026-11-24-*; see bench/README.md.
#
# Regenerate goi/NAME.c (token machine) and naive/NAME.c (naive closure
# compiler) from ../examples/NAME.lst for every workload in the selected
# lists (WORKLOADS, see lib.sh; default: all of workloads/). Needs linsyst:
# run on a machine with GHC and cabal, then copy bench/ to the Pi.
set -euo pipefail
cd "$(dirname "$0")"
source ./lib.sh
WORKLOADS=${WORKLOADS:-$(ls workloads/*.txt | xargs -n1 basename | sed 's/\.txt$//' | tr '\n' ' ')}
load_workloads
mkdir -p goi naive
for line in "${WL[@]}"; do
  IFS='|' read -r name _ <<< "$line"
  (cd .. && cabal run -v0 linsyst -- --tfree c "examples/$name.lst" "bench/goi/$name.c" &&
            cabal run -v0 linsyst -- cnaive "examples/$name.lst" "bench/naive/$name.c")
done
