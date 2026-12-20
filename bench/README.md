# bench/: what is current and what is historical

Three harnesses have been used, one after the other. Only `lang/` is in use
now. The older two are kept, unchanged, so that the results they produced
(in the `results-*` folders, the README and the FPR2 report, tag
`fpr2-2026`) can be traced and reproduced. Folders are not moved, because
their scripts, the results and the report refer to these paths.

| path | status | what it is | results |
|---|---|---|---|
| `lang/` | **current** | the cross-language harness: GoI (reversible and leaping machines, with and without known-base), C, Haskell, Python, PyPy, Java, Rust. `run.py` measures (experiments A and B, memory, steady, sweep), `check.py` checks every version first, `summarise.py` writes the statistics and `RESULTS.md`, `fpr.sh` runs the stages on the Pi. Method: `docs/methodology.md` | `results-2026-12-*` |
| `lang/goi/`, `lang/goi-nokb/`, `lang/goi-opt/` | current, generated | the GoI C, written by `lang/goi/gen.sh` (default network; `--no-known-base`; and `--opt=heights,regs,fuse`, the leaping machine's fastest C on the Mac, for the `goi-jump-opt` version and `fpr.sh opt`); committed so the Pi needs no GHC | |
| `lang/fpr-*.log` | historical | logs of the `fpr.sh` stages of 12–17 Dec 2026 | |
| `profile/` | **current** (20 Dec 2026) | Mac profiling of the generated C: instructions per jump, block counts, lldb instruction traces, ablations and event counts on throwaway copies of the C. Short runs only. Method and findings: `docs/performance.md` | `docs/performance.md` |
| `pi-memory/rails.py` | **current** | reads the Pi's power rails; `lang/run.py` imports it | |
| `pi-memory/` (the rest) | historical (29–30 Nov 2026) | store against recompute, and conventional Ackermann leaving the cache | `results-2026-11-29-pi-memory`, `results-2026-11-30-pi-memory` |
| `mac/` | historical (29 Nov 2026) | the Mac study: the iterator state by stack, and memory written. Its scripts pass `--no-known-base` to reproduce those figures. **Running them again overwrites the committed C snapshots in `mac/goi/` and `mac/goi-root/`** with today's generator output | `mac/RESULTS.md` |
| `run-all.sh`, `energy.py`, `memory.sh`, `perf.sh`, `gen.sh`, `lib.sh`, `workloads/` | historical (24 Nov 2026) | the first harness: GoI against naive closure C and hand-optimised C | `results-2026-11-24-*`, the README's "Memory" section |
| `goi/` | historical harness, current output | `gen.sh`'s GoI C (`--tfree`); it is what today's `linsyst --tfree c` writes (`scripts/semcheck.sh` checks this) | |
| `naive/` | historical snapshot | `gen.sh`'s naive C, from before `-DALLOCSTATS` | |
| `conventional/` | partly current | hand-written C; `ack.c` is also `#include`d by `pi-memory/ackstack.c` | |
| `haskell/Church.hs` | historical | the first harness's GHC baseline | |
| `results-2026-11-*` | historical | from the first harness and `pi-memory/`; includes the Pi binaries that were measured | |
| `results-2026-12-*` | current | from `lang/` | |

Church-numeral results measured before known-base became the default
(December 2026) are the `--no-known-base` figures; the Ackermann results
are unchanged. See `docs/known-base-default.md`.
