# Methodology: time, energy and memory of the bench/lang programs

This document describes how `bench/lang/run.py` measures the programs of
`bench/lang/` on a Raspberry Pi 5, and how `bench/lang/summarise.py` turns
the measurements into figures. Each section gives what is done and why. The
exact commands for a full set of results are at the end.

## 1. What is compared

There are eight **versions** of every program:

| version | what runs |
|---|---|
| `goi-rev` | the token machine of Mackie (2017), compiled to C (`linsyst --tpaper`, cc -O2 -DSHARE_SUCC), with the §5 shared question at S |
| `goi-jump` | the same, with the answer-to-question jump (`-DJUMP`, see [jump.md](jump.md)) |
| `c` | ordinary C; closures are structs with a code pointer |
| `haskell` | GHC -O2 |
| `python` | CPython |
| `pypy` | PyPy, same source file as `python` |
| `java` | OpenJDK, default options |
| `rust` | rustc -C opt-level=3; closures are `Rc<dyn Fn>` |

The **programs** are:

- **Ackermann:** `ack m n`.
- **Church:** `church K` computes 2^K with Church numerals. K = 16 is `two4`.
  K = 23 and 24 are included only if one goi-rev church 22 run takes under
  3 s and memory allows.
- **Store vs stream:** store builds a list of `BYTES/8` values and then sums
  them; stream sums without the intermediate. Sizes run from 16 KB to 256 MB
  in powers of 4, with k = 1, 16, 64. These are conventional versions only.
  Haskell also has `store-uarray` and `store-vector` (unboxed containers),
  to compare against the fused `sum . map`.
- **EMPTY:** start up, print 0, exit. It measures the cost of launching each
  version, so that this cost can be subtracted.

Every program prints its answer, and every answer is checked. `check.py`
compares all versions with each other and with `linsyst eval` before any
measurement. During measurement, blockrun (or run.py, in STEADY mode)
refuses any wrong answer and stops the script.

## 2. Power and energy

**Sensor.** The Pi 5's PMIC reports the current and voltage of each of its
rails, read through `vcgencmd pmic_read_adc`
(`bench/pi-memory/rails.py`). Each rail's power is V × I. Three sums are
kept:

- **DDR:** the rails whose names contain DDR.
- **VDD_CORE:** the CPU cores.
- **total:** every rail.

The total is the board's power after its regulators. It is not wall power.

**Sampling.** The harness reads the rails in a loop while the program runs.
One reading takes about 22 ms. The rate actually achieved is recorded in
`machine.txt` and for every launch (`samples`, `sample_ms`). Power between
readings is interpolated linearly, and energy is the integral by the
trapezium rule.

**Window.** blockrun prints `t_start` and `t_end` around its N runs (in STEADY
mode the program prints its own window around the timed repetitions). Both
use CLOCK_MONOTONIC, the same clock as the sampler, so the integral is cut
to exactly that window. The column `window` says `program` when this
happened. If it says `span`, the clocks did not line up and the whole launch
was used; this is flagged.

**Idle.** Before and after each batch the harness waits 30 s, then measures
idle power for 10 s, per rail. The energy of a launch is reported above idle:
E = ∫(P(t) − P_idle) dt, where P_idle is the mean of the idle before and
after. If the two idles differ by more than 0.15 W, every launch of that
batch is flagged `idle_drift`.

**Pinning.** The harness, and with it the sampler and the vcgencmd processes
it starts, runs on core 0. The program runs on core 3 (`sched_setaffinity`
in the child before exec). Keeping the sampler off the measured core means
the sampler does not take time from the program. The sampler's own power is
present in both idle and run, so it cancels in the subtraction.

**Minimum length.** Every measurement lasts at least 3 s: a block in
experiment A, a single run in B, or the timed part of a STEADY run. At about
22 ms per reading that is at least ~130 readings. The interpolation error at
the two ends of the window then stays small against the whole.

## 3. One launch, the same for every version

Every measured launch is:

    /usr/bin/time -v -o T  perf stat -x, -e EVENTS -o P --  blockrun N EXPECT -- PROGRAM ARGS

EMPTY and STEADY are launched the same way; STEADY leaves out blockrun.

- **blockrun** (`bench/lang/blockrun.c`) does N fork, exec and wait cycles
  back to back. It checks the last number each run prints and exits 3 on a
  wrong answer. It prints `n ok t_start t_end max_rss_kb result`.
- **GNU time** gives, from the same launch: max RSS, page faults, context
  switches, and user and system time.
- **perf stat** counts hardware events over the same launch. It follows
  blockrun's children.

A single wrapper for everything means the overhead of `time`, `perf` and
blockrun is identical for every version. EMPTY is measured through it too,
so "less EMPTY" also removes that overhead.

**File cache.** Before the first measured launch of each version in a run,
one unmeasured launch is made: the version's EMPTY (same interpreter, JVM or
binary), or for a GoI program a read of its binary. The first measured run
therefore does not pay for reading files from the SD card. In experiment A
the pilot runs (§4) do the same job for each program.

## 4. Experiment A: blocks of N runs

Experiment A covers programs whose runs are too short to measure one at a
time (most take milliseconds).

**Cost.** Short programs are dominated by start-up, and the same N makes
the slow starters pay for the fast ones. On the Pi a C launch takes under
1 ms and a Java launch about 0.1–0.2 s, so N is in the thousands and Java's
block runs for 10–20 minutes. A is therefore by far the longest experiment.
`--estimate-only` prints its length after the pilots. `--items` restricts
it, and `--repeats` sets the number of rounds.

**Choosing N.** run.py first pilots every version of the program:

1. one launch (which also fills the file cache);
2. then a pilot block of at least 0.5 s, to get the time per run.

N is chosen so that the **fastest** version's block lasts at least 3 s:
N = 3 s ÷ (fastest time per run), rounded up to 1, 2, 3 or 5 × 10^k. N is
recorded in `plan.json` and `order.csv`, and **the same N is used for every
version of that program**. Energy per run is then directly comparable, and
each version pays the same number of launches.

**Which programs are in A.** A program is in A only if its **slowest**
version's block (N × slowest time per run) fits the block budget. The
default is 1800 s, so that one block and its idles fit in one 45-minute
invocation. Otherwise the program goes to experiment B, and the reason is
written to `skipped.csv`.

- `ack 2 24` and `ack 3 3` are expected to go to B. For goi-rev they are
  7.1 G and 227.6 G machine steps.
- Large store/stream sizes in Python go to B in the same way.

**What a block measures.** Let a block's N runs have energies E₁ … E_N.
Energy is additive and the idle subtraction is linear, so the block's energy
above idle is exactly E₁ + … + E_N. **Block energy ÷ N is therefore exactly
the mean single-run energy**: it is neither an approximation nor a model,
and the same holds for time. The gaps between runs inside a block (fork,
exec, wait) belong to the runs as much as a single launch's start-up does.
EMPTY measures that cost so it can be subtracted.

What the block loses is the **spread between individual runs**: their
variance, outliers, and any trend across the N runs. The repeats (§7) give
the spread of the block mean instead. That spread is about 1/√N of the
spread of single runs, and it is what the confidence intervals describe.

## 5. Experiment B: single runs against input

Experiment B covers programs and inputs where a single run lasts 3 s or more.

**Calibration** (`run.py calibrate`) runs on the Pi and is saved in
`bench/lang/calibration.json`. For each version and family it climbs a grid
of inputs, one run each, until a run takes 30 s. The next input is never
started if it is predicted to pass 90 s. The families and grids are:

- `ack2` = ack 2 n, for n on a √2 grid that includes 24;
- `ack3` = ack 3 n, for n = 2 … 16;
- `church` = church K.

From the measured points (log-log interpolation) it picks the inputs nearest
3, 10 and 30 s.

- goi-rev is not climbed past ack 3 2: ack 3 3 is 227.6 G steps.
- The same calibration decides church 23 and 24.

**Inputs.** Each version runs its own calibrated inputs. Inputs are shared
like-for-like where they exist:

- The family's grid point that the most versions can run in 3 to 120 s is
  run by all of them.
- The inputs that left A (`ack 2 24`, `ack 3 3`) are also run by every
  version that can run them in that range.

No run shorter than 3 s is made. An input predicted under 3 s for a version
is skipped and recorded, as is one predicted over `--max-run` (120 s). Each
input is run in at least 10 repeats (§7). Energy and time are reported
against input.

`b-store` takes the store/stream items that left `a-store` and runs every
version whose single run is 3 s or more.

**Future work.** A faster external meter would allow single runs under 3 s,
and so the spread of individual short runs that A cannot give. An inline
shunt meter sampling in kHz on the 5 V input would do, measuring the wall
side as well.

## 6. Memory and hardware counters

**From the measured launches.** Max RSS (GNU time, and blockrun's
`RUSAGE_CHILDREN`), page faults and the perf counters all come from the
same launches as time and energy.

**Perf events.** run.py asks `perf list` for these events and takes
whichever exist and count:

- cycles, instructions;
- l1d_cache, l1d_cache_refill, l1d_cache_wb;
- l2d_cache, l2d_cache_refill, l2d_cache_wb;
- ll_cache_miss_rd;
- mem_access, then mem_access_wr or else st_spec;
- bus_access.

The Cortex-A76 has six programmable counters plus the cycle counter, so the
events are **split over launches instead of multiplexed**. Every launch
counts cycles and instructions plus at most four others. Launch r of an item
uses group (r − 1) mod G. The groups are listed in `machine.txt`, and each
row of `runs.csv` says which group it counted (`perf_group`,
`perf_events`). If perf reports that a counter ran less than 100% of the
time (multiplexing), the row is flagged.

**The instrumented pass** (`run.py memory`) is separate because the
instrumentation changes time and energy. It makes one run of each item,
under GNU time:

- **GoI:** `-DMEMSTATS -DSTACKSPLIT -DWRITESTATS`. These give the peak token
  size, the stacks, the words written, and for the jump the records and
  arena bytes. STACKSPLIT is not available with `-DJUMP`.
- **GHC:** `+RTS -s` (allocation, copying, maximum residency, total memory).
- **Java:** `-Xlog:gc` (pauses, heap before and after GC, committed heap).
- **CPython and PyPy:** `tracemalloc` (peak traced bytes), where the
  implementation has it.
- **C and Rust:** RSS only.

## 7. Repeats, order and sessions

- **Repeats.** Every A and B measurement is repeated at least 10 times,
  STEADY 5 times.
- **Order.** The repeats are **interleaved, shuffled rounds**. Round r holds
  every (program, version) once, in a random order. Slow drifts such as
  temperature or a background task therefore spread over all versions
  instead of landing on one. The seed is the session, script and job, and
  the order is saved in `order.csv` before anything runs.
- **Batches.** Launches are grouped into batches of about 10 minutes. Each
  batch has its idle before and after, and its machine state before and
  after (`state.csv`).
- **Session.** The session id is the boot id plus the date. It goes on every
  row, so results from different boots can be told apart.

**Resuming.** No script runs for more than 45 minutes per invocation. Run
the same command again to continue from the next unfinished batch. The plan,
including each N and the order, is kept in `plan.json` and never re-drawn.
A batch interrupted part-way is not saved and is run again. Before starting
run.py prints an estimate of its total time, and `--estimate-only` stops
there. `--quick` runs tiny items with short targets, to test the pipeline
(not for results).

## 8. CPU frequency conditions

**Primary condition: the performance governor at the maximum frequency.**
run.py checks that every policy's governor is `performance` and that
`scaling_max_freq` equals `cpuinfo_max_freq`. The reasons:

- With a dynamic governor (the Pi's default is `ondemand`), the frequency
  depends on recent load. A short run, or the first part of a longer one,
  runs at whatever frequency the governor has reached. The result then mixes
  the program's cost with the governor's reaction time, and that reaction
  differs between versions: a 1 ms C run never ramps up, while a JIT
  warm-up or a GC pause changes the load pattern.
- A fixed frequency makes time and energy depend on the program alone. It
  is also how the Pi runs when it is busy, so it is the relevant setting for
  compute-bound work.
- The maximum frequency is the one fixed setting that every user of the Pi
  can reproduce without choosing a point on the voltage curve.

**The sweep** (`run.py sweep`) runs a subset at four fixed frequencies with
the userspace governor: the lowest, the highest and two between, taken from
`scaling_available_frequencies`. The subset is church 22, and store and
stream at 16 MB with k = 16: programs whose cost is computation rather than
start-up, so their blocks stay short for every version (see the cost note in
§4). The sweep shows whether the ranking
of the versions, or the energy per run, depends on the frequency.
Race-to-idle and voltage scaling pull in opposite directions.

**The default governor** (`run.py default-gov`) runs the same subset under
the governor the Pi booted with. The first run.py of each boot records that
governor in `bench/lang/build/boot-governor-BOOTID.txt`, and it is noted if
it differs from the kernel's configured default. This condition shows what
a user of an untuned Pi would see.

**Setting the governor needs root.** run.py uses `sudo -n` (no prompt). If
that fails, it prints the exact command, for example:

    sudo sh -c 'for p in /sys/devices/system/cpu/cpufreq/policy*; do echo performance > $p/scaling_governor; cat $p/cpuinfo_max_freq > $p/scaling_max_freq; done'

and stops. It never carries on in a condition it could not set.

- **During the run.** Before and after every batch the condition is checked
  again. If it changed, the batch is flagged and the script stops.
- **At the end.** The governor the script found is restored.

**Machine state and throttling.** Before and after every batch run.py
records the following in `state.csv` and on every row:

- the governor;
- `scaling_cur_freq` of each policy;
- the temperature (`vcgencmd measure_temp`);
- `vcgencmd get_throttled`.

A launch is flagged in these cases:

- `throttled_now`: the low bits of get_throttled show under-voltage, a
  frequency cap, throttling or the soft temperature limit at either check.
- `throttled_during`: a sticky bit was newly set during the batch.
- `freq_below_max`: the condition is `performance` but the frequency read
  was below the maximum.

The Pi should have its active cooler fitted.

## 9. STEADY mode

STEADY=S makes the program repeat its computation inside one process for S
seconds, after a WARMUP that is not timed. For Java and PyPy the warm-up is
2 s, so the JIT has compiled the hot code; for the others it is 0. The
program then prints `result= reps= seconds= warmup= t_start= t_end=`.
Energy is cut to that window and divided by `reps`. This gives the cost of
the computation without start-up, exit or JIT warm-up, and so complements
A's "less EMPTY".

The perf counters and RSS cover the whole launch, warm-up included.

## 10. Statistics (summarise.py)

**Groups.** For every (script, condition, kind, item, version) and every
figure, summarise.py reports:

- n, the mean, SD and CV;
- a **bootstrap 95% CI of the mean**: 2000 resamples of the repeats, fixed
  seed, percentile interval.

The figures are:

- time per run;
- DDR, VDD_CORE and total energy per run;
- mean power;
- max RSS;
- each perf event per run;
- energy per run less EMPTY (the same version's EMPTY energy per run, same
  condition). Its CI resamples both groups.

**Ratios** are ratios of means. Each CI resamples the two groups
independently. The comparisons are:

- every version against `c`;
- `goi-rev` against `goi-jump`;
- store against stream, for the same version, size and k. Haskell's UArray
  and Vector stores are compared with its stream.

**Flags** (`flags.csv`):

- a CV over 10% in time or energy;
- every flag run.py set: `throttled_*`, `freq_below_max`, `idle_drift`,
  `under_3s`, `window_span`, `perf_multiplexed`, `condition_changed`;
- every skipped measurement, with its reason.

**Output.** `RESULTS.md` is `bench/lang/RESULTS-TEMPLATE.md` with its tables
filled in. The plots (matplotlib) show:

- A: time and energy per run, by program and version, log scale, with CIs;
- B: energy and time against input;
- store over stream against size;
- the sweep: energy against frequency;
- STEADY: energy per repetition.

## 11. Limitations

- **What the energy covers.** It is PMIC rail power, after the 5 V input's
  conversion losses. The ~22 ms sampling cannot see anything shorter. A
  measures only means, never single short runs.
- **Same algorithm, different implementations.** The GoI versions are
  generated C, and their cost is the machine's, not a compiler's. The
  conventional versions are idiomatic but not tuned. Each version's README
  comment says how its closures are represented.
- **Startup.** Java's and PyPy's start-up dominate short programs. "Less
  EMPTY" and STEADY are the two ways of looking past it, and they answer
  different questions.
- **Perf scope.** With `perf_event_paranoid` = 2 (the Pi OS default), perf
  counts user space only. The setting is recorded in `machine.txt`.

## 12. Files of a results directory

`bench/results-YYYY-MM-DD-lang-SCRIPT/` holds:

| file | what |
|---|---|
| `runs.csv` | one row per measured launch, the same columns for every version and script |
| `order.csv` | the shuffled order of every job, written before it runs |
| `plan.json` | jobs, N, pilot times, why each item left A, batches |
| `skipped.csv` | everything not measured, and why |
| `state.csv` | governor, frequency, temperature and throttling, before and after each batch |
| `idle.csv` | idle power per rail, before and after each batch |
| `machine.txt` | the Pi, kernel, toolchains, perf groups, sampling rate, governors, settings |
| `memory.csv` | the instrumented pass (`memory` only) |
| `raw.log` | everything printed, and every command with its output |
| `DONE` | written when the script has finished |
