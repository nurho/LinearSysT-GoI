# HISTORICAL (24 Nov 2026): part of the first harness; see bench/README.md.
#
# Shared by memory.sh, perf.sh and run-all.sh (source it; don't run it).
#
# WORKLOADS selects the workload lists: space-separated names of files in
# workloads/ (without .txt) or paths to such files. Default: "default".
#     WORKLOADS="church churcheta" bench/memory.sh
#
# After load_workloads, WL holds one line per workload; split one with
#     IFS='|' read -r name conv conv_flags conv_args goi_flags ghc_args <<< "$line"

load_workloads() {
  WL=()
  local w f line
  for w in ${WORKLOADS:-default}; do
    if [ -f "$w" ]; then f=$w; else f="workloads/$w.txt"; fi
    [ -f "$f" ] || { echo "no workload list $w (looked for $f)" >&2; exit 1; }
    while IFS= read -r line || [ -n "$line" ]; do
      line=${line%%#*}
      [[ "$line" =~ [^[:space:]] ]] || continue
      WL+=("$line")
    done < "$f"
  done
}

# GHC baseline binary out/church, built once if ghc is available.
# Sets GHC_BIN, or leaves it empty (and says why) if there is no ghc.
build_ghc() {
  GHC_BIN=
  local ghc=${GHC:-ghc}
  if ! command -v "$ghc" > /dev/null; then
    echo "(no ghc: skipping the GHC baseline; set GHC=/path/to/ghc)" >&2
    return 0
  fi
  mkdir -p out/hs
  if [ ! -x out/church ] || [ haskell/Church.hs -nt out/church ]; then
    "$ghc" -O2 -rtsopts -outputdir out/hs -o out/church haskell/Church.hs > out/hs/build.log 2>&1 ||
      { cat out/hs/build.log >&2; echo "(GHC build failed: skipping the GHC baseline)" >&2; return 0; }
  fi
  GHC_BIN=out/church
}
