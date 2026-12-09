# Phase 3 and 4 notes: decisions on ambiguous points

This file records each place where the spec for steps 7–14 was ambiguous or
could not be followed literally. It gives the choice made and why.

1. **"The budget" for A.** The spec says a program is in A only if its
   slowest version's block fits "the budget". This is taken as the
   **45-minute script limit**: one block and its two idles must fit in one
   invocation, so `--block-budget` defaults to 1800 s.
   - A smaller budget fails on the Pi. Short programs are dominated by
     start-up: a C launch costs under 1 ms there, and a Java or PyPy launch
     0.1–0.2 s.
   - The same N for every version, with the fastest block at ≥ 3 s, gives
     N ≈ 3000–6000, so Java's block takes 10–20 minutes.
   - With a budget of a few minutes, EMPTY and every short program would
     leave A. B cannot take them either, since it allows no runs under 3 s.
   - **The price is time.** Each start-up-dominated program costs about
     20–30 min per round, so 10 rounds of a-core is on the order of a day or
     more. run.py prints the real figure after the pilots
     (`--estimate-only`).
   - To trim it, use `--items` (e.g. `empty,ack-2-3,ack-3-2,church-20`) or
     `--repeats`.
   - With this budget `ack 2 24` and `ack 3 3` still leave A, as the spec
     expects. goi-rev's single runs of them take seconds to hours, so their
     blocks of thousands of runs cannot fit.
2. **Programs that leave A.** In B, a version is measured on such a program
   only if its single run is ≥ 3 s, since the spec allows no runs under 3 s.
   For `ack 3 3`, the conventional versions take milliseconds, so they are
   not measured on it. Their entries in `skipped.csv` say why.
   - The B families still measure them on larger ack 3 n.
   - goi-rev's ack 3 3 is 227.6 G machine steps, which is hours per run, so
     it is skipped with that reason. `--max-run` can be raised to try it.
3. **Store/stream in B.** These are not calibrated: their sizes are fixed by
   the spec. `b-store` measures the items that left `a-store`, for each
   version whose single run is ≥ 3 s (from a-store's pilots).
4. **The file-cache launch.**
   - In A the pilot launches of each program fill the cache.
   - In B, one launch of the version's EMPTY (same interpreter, JVM or
     binary) is made before its first measured run in each invocation. For
     GoI, the binary is read instead. The real program is not used because
     it would add up to 30 s per input.
5. **Perf groups.** Launch r uses group (r − 1) mod G. With 10 repeats and
   G = 3, each event has 3 or 4 values per (program, version), not 10.
   cycles and instructions are counted in every launch.
6. **Perf in STEADY** counts the whole launch, warm-up included. Only the
   energy is cut to the timed window.
7. **The boot default governor.** The first run.py of each boot saves the
   governor it sees, keyed by the boot id. A difference from the kernel's
   configured default is noted.
   - Run any run.py script, even `--estimate-only`, before setting the
     governor by hand after a reboot.
   - cpufrequtils, installed by `setup-pi.sh`, may set its own governor at
     boot. The governor seen is the one measured.
8. **sudo.** Raspberry Pi OS gives the first user passwordless sudo, which
   is what run.py expects (`sudo -n`).
   - Otherwise `sudo -v` lasts 15 minutes. A later governor change (the
     sweep's next frequency) then stops with the exact command, and the
     restore at the end may fail. The failure is logged.
   - Alternatively, set the condition by hand: run.py proceeds without sudo
     when the condition is already set.
9. **GoI `-DSTACKSPLIT`** cannot be combined with `-DJUMP` (the generated C
   refuses). The jump's memory pass uses `-DMEMSTATS -DWRITESTATS`, which
   give the records and the arena.
10. **PyPy tracemalloc** may be missing or a stub. The memory pass then
    records `tracemalloc=unavailable`, with RSS still from GNU time.
11. **The sweep's subset** is church 22, and store and stream at 16 MB with
    k = 16.
    - These are programs whose cost is computation rather than start-up.
      With a start-up-dominated program in it, four frequencies × 10 rounds
      would take days, for the reason in note 1.
    - N is chosen again at each frequency, by the same rule, so every block
      is still ≥ 3 s.
    - The default-gov script uses the same subset.
12. **The test on the Mac** (`--quick`) needed three substitutes:
    - a fake `vcgencmd` (`VCGENCMD=...`), which gives fixed rails;
    - `--no-governor`, since there is no cpufreq;
    - `--no-perf`, since there is no perf.

    On macOS, Python's `time.monotonic` is not CLOCK_MONOTONIC, so the
    window could not be cut and every row was flagged `window_span`. On
    Linux both clocks are the same. The quick results are not kept.
13. **An observation from the quick test.** goi-jump church 16 takes about
    70 ms of user time, against about 25 ms for goi-rev. This is the jump's
    own work (records, copy-on-write), not start-up; RSS is 3.5 MB. It is
    worth a look when the Pi results arrive.
