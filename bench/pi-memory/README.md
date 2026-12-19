# Pi 5 memory experiments

> **Historical (29–30 Nov 2026),** except `rails.py`, which `bench/lang/run.py`
> still uses. See `bench/README.md`.

One entry point, run from the repository root on the Pi:

```sh
echo performance | sudo tee /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor
bench/pi-memory/run.sh            # about 25-30 minutes; prints its estimate first
bench/pi-memory/run.sh --quick    # tiny sizes, no energy, no perf: tests the pipeline (works on a Mac)
```

Results go to `bench/results-YYYY-MM-DD-pi-memory/` (see the header of `run.sh` for every file).

| file | what |
|---|---|
| `run.sh` | checks the governor, builds with `gcc -O2`, saves and reads the assembly, runs A then B, prints the summary and the total time |
| `pimem.py` | the driver: batches, idle, energy per run, perf, CSVs, summary |
| `rails.py` | power per PMIC rail from `vcgencmd pmic_read_adc`: sums DDR (rails containing "DDR"), VDD_CORE and all rails; idle per rail; also usable like `energy.py` (`python3 rails.py -- ./prog`) |
| `memtest.c` | A: store (`a[i] = f(i,k)`, then sum `a[i]`) vs recompute (sum `f(i,k)`); f is k dependent multiply-adds |
| `ackstack.c` | B: `bench/conventional/ack.c`'s `ack` (the file is `#include`d) on a pthread with a 512 MB stack |
| `asm_info.py` | reads the assembly: f's multiply in each pass; `ack`'s frame size, recursive call sites, tail branches, loops |

Notes:

- Every measured run times itself and loops until about 3 s have passed. It prints `t_start`/`t_end` (CLOCK_MONOTONIC), so energy above idle is integrated over the timed loop only (column `window` = `program`).
- **Idle and pinning:** idle is measured per rail before and after each batch (A: one batch per k; B: one batch). The benchmark runs on the last core, and the sampler on core 0.
- **Ackermann budget:** `ack(3, n)` makes 1.8×10¹¹ calls at n = 16, so B adds n while the budget (`BUDGET`, default 1800 s from the start) allows. Before each n it predicts the cost from the measured ns per call, and the n it skips are listed as `skipped_budget`.
- **Calls and frames:** ns and nJ "per call" divide by every source-level call of `ack`, counted exactly by `pimem.ack_counts` (checked against a brute-force count). `b_summary.csv` also gives the frames written under the model read from the asm: `loop` means the tail calls became a loop, so one frame per non-tail call.
- **DDR joules per MB:** taken for sizes past the 2 MB L3, counting 16 B moved per element in store (8 written, 8 read; write-allocate may add a read of the line). `delta` subtracts recompute, so the computation cancels out.
