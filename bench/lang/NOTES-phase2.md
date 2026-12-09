# Phase 2 notes: the programs

Decisions and open points for `bench/lang/` (programs, STEADY mode, check).

- **two4 is church16.** `two two two two (λx.Sx) 0` is both the paper's
  `two4` and `examples/church16.lst`. The harness measures it once, as
  `church-16`.
- **church23 and church24** are `mul two4 (mul (three (two two)) two)` and
  `mul two4 (two (two (two two)))`, in `examples/` and every language. The
  spec includes them only if a single GoI church22 run takes under 3 s
  and memory allows, so `run.py` decides on the Pi. It times one goi-rev
  church22 run before experiment A and records the decision. On the Mac,
  goi-rev church22 takes 0.5 s. Its s stacks need about 2^K × 16 bytes per
  t node of address space (SMAX), so church24 reserves 4 GB.
  `linsyst eval` takes minutes on church23 and 24, so the check uses the
  closed form 2^K for those.
- **GoI inputs.** The GoI C is generated on the Mac (`goi/gen.sh`) and
  committed, so the Pi needs no GHC build of linsyst. `ack 2 N` and
  `ack 3 N` are templates: the network has one number node for N, so the
  harness writes N into the C (`versions.goi_source`). Other m are not
  generated.
- **goi-rev cannot run ack 3 n for n > 3** in any reasonable time
  (`ack 3 3` is 227,640M jumps, about 45 s on the Mac). Experiment A's
  budget rule excludes it. goi-jump runs `ack 3 n` up to about n = 11 (its
  jumps grow 16× per step of n).
- **Store vs stream.** "Size" is the logical data, n = BYTES / 8 values of
  64 bits. What a language actually holds differs: a Python list is about
  40 bytes a value (pointer and int object), a Haskell list about 40 bytes
  a cell. The harness records max RSS. Haskell's `store` is the idiomatic
  list. `store-uarray` (always available) and `store-vector` (needs the
  `vector` package, `libghc-vector-dev`) are extra Haskell-only programs.
  `+RTS -s` in the instrumented pass checks that `stream` fuses (on the
  Mac it allocates 67 KB at 16 MB, against 235 MB for the list).
- **C store** uses a compiler barrier between building and summing the
  array, as `bench/pi-memory/memtest.c` does, so the compiler cannot fuse
  the two loops away. Rust uses `black_box` for the same purpose.
- **Constants.** Every program reads its inputs at run time, and the base
  0 of the Church programs is not a compile-time constant (volatile in C,
  black_box in Rust, derived from the repeat number in Haskell), so no
  compiler can compute the answer at build time. In STEADY mode the
  Haskell repeats depend on the repeat number, so GHC cannot share one
  repeat's result with the next.
- **Clocks.** STEADY's t_start/t_end are CLOCK_MONOTONIC in every
  language: `clock_gettime` in C, GoI and Rust; `GHC.Clock`;
  `time.clock_gettime(CLOCK_MONOTONIC)` in Python (`time.monotonic()` is
  not the same clock on macOS); `System.nanoTime()` in Java, which is
  CLOCK_MONOTONIC on Linux.
- **Warm-up** in STEADY mode defaults to 1 s for Java and PyPy and 0
  otherwise (`WARMUP` overrides).
- **Large stacks.** C, Rust, Java and Python run the computation on a
  thread with a 1 GB stack. Python also raises the recursion limit to
  10^8. GHC's stack is on the heap and grows on demand.
- **Steps 4 and 5 are one commit.** The STEADY mode is a few lines in
  each program's driver, so the programs were written with it.
  `linsyst c` output gained it as `-DSTEADY`; without that flag the
  generated C is unchanged.
- **PyPy** is not installed on the Mac, so the Mac checks skip it; the Pi
  setup installs it. It runs the same `python/lang.py`.
