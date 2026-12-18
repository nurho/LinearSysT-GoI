#!/usr/bin/env bash
# Export the talk examples (vis/examples/*.lst) from linsyst into vis/data/:
# NAME.net.json (linsyst export-net), NAME.rev.ndjson (the reversible
# machine) and NAME.leap.ndjson (the leaping machine, linsyst --jump), with
# the default network and the paper's Section 3 rules. Traces are capped at
# MAX jumps (default 20000). The data is committed and bundled into the
# single-file build, so building the page needs no GHC.
set -euo pipefail
cd "$(dirname "$0")"
MAX=${MAX:-20000}
(cd .. && cabal build -v0 exe:linsyst)
LS=$(cd .. && cabal list-bin linsyst)
mkdir -p data
for f in examples/*.lst; do
  b=$(basename "$f" .lst)
  "$LS" export-net "$f" > "data/$b.net.json"
  "$LS" trace "$f" --json --max-steps "$MAX" > "data/$b.rev.ndjson"
  "$LS" trace "$f" --json --jump --max-steps "$MAX" > "data/$b.leap.ndjson"
  echo "$b: $(tail -1 "data/$b.rev.ndjson" | cut -c1-60) / $(tail -1 "data/$b.leap.ndjson" | cut -c1-40)"
done
