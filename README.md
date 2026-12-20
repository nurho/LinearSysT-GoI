# LinearSysT-GoI

A compiler for **Linear System T** following Mackie (2017), *A Geometry of
Interaction Machine for Gödel's System T*. A program is compiled into a fixed
network. A single token travels around it carrying four small stacks, and
it comes back to the root with the answer. Every step can be undone, so the
whole computation is reversible. The network can be run by an interpreter
or compiled to C, where every node becomes a block of code joined by `goto`s.

## Build and test

Needs GHC ≥ 9.2 and cabal.

```sh
cabal build
cabal test                  # paper traces, examples, golden numbers, C checks,
                            # 16 × 1000 QuickCheck cases (about 3 minutes)
scripts/semcheck.sh BASE    # does the working tree behave exactly like commit BASE?
cabal run linsyst -- run examples/ack3-2.lst
```

## Usage

```
linsyst check FILE        linearity + type check, print the type
linsyst eval  FILE        reference evaluator (the test oracle)
linsyst run   FILE        token machine: result, jumps, stack heights, and
                          a check against the reference evaluator
linsyst run --jump FILE   the same with the answer→question jump (docs/jump.md)
linsyst back  FILE        run backwards from the answer to the first question
linsyst trace FILE        print every step of the token
linsyst net   FILE        print the network
linsyst c     FILE [OUT]  compile to C
linsyst cnaive FILE [OUT] compile to C with the naive closure compiler
                          (the "ordinary compiler" baseline, see below)
```

Options, anywhere on the command line:

| option | effect |
|---|---|
| `--tpaper` | t nodes on the root edges of each iterator's step and base, none on a closed one: the paper's recursor figure (p. 8) and its example networks (p. 9, Fig. 2). **The default.** |
| `--troot` | t nodes on every root edge, closed or not |
| `--tfree` | t nodes on the free-variable edges of the step and base (the default before December 2026; `bench/gen.sh` and `bench/mac/` still use it, and `bench/mac/` also `--no-known-base`) |
| `--per-iterator` | one s stack per iterator, as in the paper, instead of one per t node; gets stuck on `two two` with `--no-known-base`, and on a computed count even with known-base (decision 3) |
| `--no-known-base` | turn off the paper's §5 known-base optimisation, which is **on by default**: a t node on the base side of an iterator with a literal count saves nothing (`KTagK`). `--no-known-base` gives the default network before December 2026 (`--known-base` is still accepted and changes nothing) |
| `--share` | `run`, `back`, `trace`: S passes its question to its argument (§5); the Haskell twin of `-DSHARE_SUCC` |
| `--jump` | `run`: the answer→question jump; the Haskell twin of `-DJUMP` |
| `--fuel N` | `run`, `back`, `trace`: stop after N jumps (default 200,000,000) |
| `--opt=heights[,regs][,guard][,fuse]` | `c`: code-generation options for the leaping machine's C (`-DJUMP`), opt-in; without them the C is unchanged. `heights`: m, i and s are arrays, a record saves their heights, and an undo log keeps every entry popped or changed below what a live record saw. The others need `heights`. `regs`: the token's heights, watermarks and the tops of d and i are local variables (and the s stack's height and watermark, if there is one t node). `guard`: guard pages after m, i, d and the s stacks instead of their overflow checks; an overflow still stops with the check's message and exit status 2. `fuse`: a multiplexer's push and the next multiplexer's pop of it are one block. The results, jump counts and statistics are the default's (the tests check this). Fastest on the Mac: `heights,regs,fuse`; see `docs/performance.md` |

An option the command does not use draws a warning on stderr (for `c`,
with the `-D` flag to use instead). An unknown option, or two placements
at once, is an error. When the token gets stuck or runs out of fuel,
`trace` says so on stderr and exits with status 1.

**The default is the configuration closest to the paper that is correct:**
`--tpaper`, one stack per t node, the §3 rules for S, and the §5 known-base
optimisation (the default since December 2026; `docs/known-base-default.md`
compares the old and new defaults). The C backend's
`-DSHARE_SUCC` (or `--share`) gives the §5 implementation the paper's table
was measured with. `docs/faithfulness.md` audits every part of the machine
against the paper.

Options when compiling the generated C:

| flag | effect |
|---|---|
| `-DCOUNT` | count jumps and maximum stack heights (leave off for energy runs) |
| `-DSHARE_SUCC` | S reuses its result's question for its argument (Mackie §5); keeps d small |
| `-DJUMP` | the answer→question jump (Mackie 1995 §5): m, i, s become persistent stacks in arenas, questions push return records, answers jump back; see `docs/jump.md` (`-DARENA`, `-DRMAX` size it) |
| `-DREPEAT=n` | repeat the computation n times (to measure short programs) |
| `-DMEMSTATS` | report the peak size of the token and the peak RSS (see [Memory](#memory)) |
| `-DSCAP_WORDS=n` | with `-DMEMSTATS`: stop with exit code 3 once the s stacks hold more than n words |
| `-DMMAX` `-DIMAX` `-DSMAX` `-DDMAX` | stack sizes in entries: m and i 4096, s 2¹⁶ per t node, d 2¹⁷; an overflow names the flag to raise |
| `-DULMAX` | with `--opt=heights` and `-DJUMP`: undo-log entries (default 2²²) |
| `-DGUARD` | with `--opt=heights,guard` and `-DJUMP`: the guard's size in bytes, a multiple of the page size (default 16384, the page size of macOS on Apple silicon and of the Pi 5's kernel) |

**The same statistics in Haskell and in C.** Some have the same name but
are counted differently:

| `linsyst run` / `run --jump` | generated C | note |
|---|---|---|
| `jumps` | `-DCOUNT` `jumps` | the C's is one more: it also counts the first `goto`, from the root to the first node |
| `answer jumps` (leaps) | `-DJUMP -DCOUNT` `answer jumps` | the same |
| `max m`, `max d` | `-DCOUNT` `max m`, `max d`; `-DMEMSTATS` `peak_m_bits`, `peak_d_words` | the same |
| `max i`: i **and all the s stacks**, in entries | `-DMEMSTATS -DSTACKSPLIT` `peak_is_entries` | the C's `-DCOUNT` `max i` is **i alone** |
| `largest s stack` | `-DMEMSTATS -DSTACKSPLIT` the largest `sN_entries` | |
| `peak words: i`, `s`; `peak token … bits` | `-DMEMSTATS` `peak_i_words`, `peak_s_words`, `peak_token_bits` | the same |
| `max records` | `-DJUMP -DCOUNT` `max records`; `-DJUMP -DMEMSTATS` `peak_records` | the same (the tests check `peak_records`); both count the root's record |

How the records are stored is C-only. The default `-DJUMP` prints
`jumpstats peak_records= record_bytes= peak_arena_bytes=` and, with
`-DWRITESTATS`, `jumpwrites arena_write_bytes= record_write_bytes=`. With
`--opt=heights` these become `peak_undo_entries= undo_entry_bytes=` (the
undo log's peak length and the size of one entry) and `undo_write_bytes=`;
`record_bytes` is then the size of a height-saving record. With
`--opt=…,fuse`, `-DJUMP -DCOUNT` also prints `fused jumps F  executed blocks
B`: F jumps were taken inside a fused block, and B = jumps − F blocks ran.
The `jumps` count is the same as without `fuse`. Every other statistic is
the same in all variants.

The tests check every pair marked "the same", and the C's extra jump.

## The language

```
-- comments start with --
add  = \m n. iter m (\x. S x) n;      -- definitions must be closed
mult = \m n. iter m (add n) 0;
ack  = \m n. (iter m (\g u. iter (S u) g 1) (\x. S x)) n;
ack 2 3                               -- the program: a closed term of type N
```

```
t ::= x | \x y. t | t t | <t, t> | let <x, y> = t in t
    | n | S t | iter t t t
```

`λ` and `⟨ ⟩` are accepted too. `S` and `iter` take atoms as arguments, so
write `S (f x)`. Definitions are copied into the program wherever they're
used. That doesn't break linearity, because each definition is closed and
each copy is used linearly.

## Structure

| module | what it does | paper |
|---|---|---|
| `Syntax` | terms, free variables, closed substitution | §2 |
| `Parser` | megaparsec parser, inlines definitions | |
| `Check` | linearity (each bound variable used exactly once) and type inference (N, ⊸, ⊗) | Fig. 1 |
| `Eval` | reference evaluator from the reduction rules | Def. 1 |
| `Net` | networks and the compilation T(·) | §3 |
| `Machine` | re-exports the three below | |
| `Machine.Rules` | the token (m, i, s, d) and the node rules, with the paper's rule names | Def. 2, §3 |
| `Machine.Run` | the reversible machine as a stream of steps; forward and backward runs, statistics, traces | §3–4 |
| `Machine.Leap` | the leaping machine (`runJump`) and the answer journeys it skips | Mackie 1995 §5 |
| `CGen` | network → C with one labelled block per (node, port) | §5 |
| `CGen.Runtime` | the C run-time system: stacks, macros, the `-D` options, `main` | §5 |
| `CNaive` | term → C the ordinary way: heap closures, C calls, recursive `iter`, bump allocator and no GC | |
| `test/Spec.hs` | the tests | |
| `test/Golden.hs` | the pinned numbers of the golden tests | |
| `scripts/semcheck.sh` | the semantic check against a base commit | |
| `bench/` | Raspberry Pi energy, memory and perf harnesses, and the baselines; `bench/README.md` says which parts are current | |

`docs/`: `faithfulness.md` (the audit against Mackie 2017), `jump.md` (the
leaping machine), `known-base-default.md` (the default network before and
after December 2026), `methodology.md` (how `bench/lang` measures),
`notes-phase1.md` (open questions), `codebase-review.md` (a map of the
code and an assessment), `performance.md` (where the generated C's
instructions per jump go; the tools are in `bench/profile/`).

## How to read this codebase

Read the modules in pipeline order, from the syntax to the C, each next to
the part of the paper it implements. Every module begins with a header
that gives its role, its paper sections and the next stage. Mackie 2017
is the paper, unless another one is named.

1. **`Syntax`, `Parser`**: the language (§2, p. 2). Start with
   `examples/iter-add.lst`, the paper's 2 + 3.
2. **`Check`**: linearity and the types (Fig. 1, p. 3). Only checked
   programs reach the network.
3. **`Eval`**: the reduction rules (Def. 1, p. 3). This is the reference
   evaluator: every machine and backend is tested against it.
4. **`Net`**: the translation into a network (§3, pp. 7–9; the
   recursor's figure is on p. 8). Its header explains the ports, where the
   t nodes go (`--tpaper`, `--troot`, `--tfree`), one stack per t node
   against `--per-iterator`, and the known base (§5, p. 11). Try
   `linsyst net examples/iter-add.lst`.
5. **`Machine.Rules`**: the token (m, i, s, d) (Def. 2, pp. 4–5) and every
   node rule (pp. 5–7). Each rule has the paper's name and says what it
   does to the token. Read it beside `linsyst trace
   examples/iter-add.lst`, which is the trace printed in §3.
6. **`Machine.Run`**: the reversible machine, run forwards and
   backwards, and its statistics (§4, p. 10).
7. **`Machine.Leap`**: the leaping machine. Each answer leaps back to
   the place its question was asked (Mackie 1995 §5, p. 207; the 1994
   thesis §6.4.3). Background and measurements are in `docs/jump.md`.
8. **`CGen`, then `CGen.Runtime`**: the C backend (§5, pp. 10–11). There
   is one labelled block per (node, port), joined by `goto`s. The runtime
   gives the token's stacks, the `-D` options and their statistics, and,
   for `-DJUMP`, the persistent stacks and copy-on-write arenas.
9. **`CNaive`**: the baseline, an ordinary closure compiler. It is not
   from the paper.
10. **`app/Main.hs`**: the command line. **`test/Spec.hs`**: the
    tests. Its header lists what each section checks.

Two words are used throughout. A *jump* is any move of the token along
an edge. A *leap* is the leaping machine's shortcut from an answer to
its question, and counts as one jump. The option `--jump`, the function
`runJump` and the output line "answer jumps" keep their older names.

Then the documents:

- `docs/faithfulness.md`: where the code follows the paper, and where
  the paper had to be completed.
- The decisions above.
- `docs/known-base-default.md`: the default network.
- `docs/jump.md`: the leaping machine.
- `docs/codebase-review.md`: a map of the code.
- `bench/README.md` and `docs/methodology.md`: the measurements.
- `docs/performance.md`: the instructions per jump of the generated C.

## Decisions where the paper is incomplete

1. **Iterator nodes (I, c, c′) are exactly the paper's definitions.** The
   paper doesn't say which port of I is wired to what. With I's principal
   port facing the count term, the prose rules and the §3 trace of
   `iter 2 (λx.Sx) 3` agree, and the tests check that trace step by step.
   - The counters route only by the top pair (c₁, c₂) of i. Going towards
     the base, (c₁, 0) becomes the bare number c₁ (z′*).
   - Higher-order iteration (A ≠ N) needs no extra rules. When the token
     leaves the iterator upwards, I hands the count back to the count term,
     which "un-computes" it, and recomputes it on the way back in.
2. **t nodes go on the root edges of the step function and the base,**
   as in the paper's figure of the recursor (p. 8), **but not on a closed
   step or base.** A closed term never leaves through its t node, so the
   node would only save the state on the way in and restore it on the way
   out. The paper's own networks leave them out: `iter 2 (λx.Sx) 3` (p. 9)
   has none, and Ackermann (Fig. 2) has one, on the edge of `g`. Until
   December 2026 the default was `--tfree`: one t node on each
   free-variable edge. For Ackermann and the Church towers the two give the
   same network. `--troot` puts a t node on every root edge, which costs
   about 20% more jumps (4.29M for `ack 3 2`).
3. **Each t node has its own stack in s.** The paper indexes s by iterator.
   With one stack per iterator (`--per-iterator`), `two two (λx.Sx) 0`
   breaks under every placement: the token leaves through the base, comes
   back in through the step function and restores the wrong state. One
   stack per t node fixes this, and every test passes. This should be
   checked with Ian, since it isn't proved here.

   With the paper's §5 known-base optimisation (the default; off with
   `--no-known-base`), the base's t node saves nothing when the count is a
   literal. One stack per iterator
   then works on `two two` and on all of the paper's examples, so the
   paper's own implementation may never have met the problem. It still
   breaks when a count is computed: `two (λf x. iter (S 0) f x) (λy. S y) 0`
   gets stuck (a test checks this).
4. **t moves whatever is on top of i,** which is a bare number inside the
   base. The paper only defines it on pairs. This bare number is always the
   iteration count, which is why §5's known-base optimisation works.
5. **The step function may have free variables** (Θ in the Rec rule).
   Ackermann needs this. Closedness is only a condition on when the
   reduction rules fire, which the evaluator respects.

## Against the paper's table (§5)

With `-DSHARE_SUCC`, default networks (for these programs `--tpaper` and
`--tfree` give the same network). `docs/faithfulness.md` §6.5 explains each
column.

| program | result | i (paper) | largest s stack (here) | d (paper) | d (here) | jumps (paper) | jumps (here) |
|---|---|---|---|---|---|---|---|
| two two two two (λx.Sx) 0 | 65536 | 16 | 16; 65,535 with `--no-known-base` | 2 | 2 | 92M | 112M |
| ack 3 2 | 29 | 3 | 3 | 15 | 15 | 2.4M | 3.5M |
| ack 2 24 | 51 | 2 | 2 | 26 | 26 | 537M | 7,114M |
| ack 3 3 | 61 | 3 | 3 | 31 | 31 | 4.7M | 227,640M |

- **d matches exactly** in every row. So does **i**, read as the height of
  the fullest single stack of saved iterator state. For `two4` this holds
  once the bare base count is no longer saved, which is what the paper's §5
  optimisation does (the default network).
- **Jump counts are close for the two smaller programs** but much larger
  for `ack 2 24` and `ack 3 3`.
  - The node rules can't explain the gap: I, c and c′ are the paper's
    rules, and t nodes never choose a direction, so moving them changes
    the count by about 20% at most.
  - Linear β-reduction of `ack m n` (Mackie's Fig. 2) saves only 48 jumps.
  - So the gap must come from the network optimisations the paper mentions
    but doesn't describe, or from the table itself. Its 4.7M for `ack 3 3`
    is only about twice its 2.4M for `ack 3 2`, whereas here each step from
    `ack 3 1` to `ack 3 2` to `ack 3 3` multiplies the count by about 250
    and then 65,000. Worth asking Ian. The jump machine (`--jump`,
    `docs/jump.md`) is one candidate.

## Testing

- The two traces in §3, compared step by step.
- The networks of the paper's examples have the t nodes the paper draws
  (none for `iter 2 (λx.Sx) 3`, one for Ackermann). One stack per iterator
  gets stuck on `two two` without known-base (`--no-known-base`) and on a
  computed count with it. The default network has known-base.
- Example programs through four checks: type checker, evaluator, machine,
  and a backward run that must end at the initial question. They run under
  every placement (with known-base, the default), with `--no-known-base`,
  and with `--share`.
- Programs the type system must reject.
- The generated C, compiled with `-DMEMSTATS`, reports the same peaks as the
  Haskell machine for every example (skipped if there is no `cc`).
- The naive closure compiler agrees with the evaluator on every program in
  `examples/`, the example list, and 600 random programs from the
  QuickCheck generator (each set compiled into one C file; skipped without
  `cc`).
- The C with `-DSHARE_SUCC -DCOUNT` gives the same jumps (plus the first
  jump from the root) and peak m and d as the Haskell machine with
  `--share`, under every placement.
- The jump machine (`--jump`) agrees with the evaluator on every example
  and in QuickCheck, and its jump count equals the ordinary run's jumps
  minus the steps of its answer journeys plus their number. The C's
  `-DJUMP` agrees with it on every count.
- The generated C on 40 random programs (fixed seeds), with and without
  `-DJUMP` and `-DSHARE_SUCC`, and on the `--per-iterator` network, gives
  the same results and counts as the Haskell machines.
- Golden numbers (`test/Golden.hs`): for 13 small programs under six
  configurations, the result, every statistic of both machines, and the
  trace's length and hash are pinned. They catch a change that alters the
  two machines, or the C and the machine, in the same way.
- `scripts/semcheck.sh BASE` compares the working tree with commit BASE:
  every command's output for every small program under every
  configuration, the generated C for every example and bench program, and
  the committed C in `bench/`. Run it after any change meant to leave the
  behaviour alone.
- QuickCheck on random closed, linear, well-typed programs, under each of
  the configurations above:
  - the generator only produces programs the checker accepts
  - the machine agrees with the evaluator
  - every forward run reverses
  - about 70% of the cases iterate at a function type, and about 45% apply
    a numeral to a numeral

**Numeral towers.** The generator also builds programs like
`two two (λx.Sx) 0`: numerals `λf x. iter k f x` (sometimes with the step
η-expanded as `λy. f y`) applied to each other, then to a generated step
function and base, `N_d … N_1 N_0 step base` with d ≤ 2 and k ≤ 2. Every
numeral above N_0 is an iterator at a function type whose step and base
are both free variables, and its step argument is itself an iterator. This
covers the shared-stack bug in decision 3. With all t nodes of an iterator
sharing one stack, `prop_machineAgrees` fails within the first ~15 cases
and shrinks to `(λf x. iter 2 f x) (λf x. iter 1 f x) (λy. y) 0`, where the
machine gets stuck. Programs whose forward run fails are discarded by
`prop_reversible`, so that property doesn't catch the bug.

## Energy measurements

**Across languages (`bench/lang/`):** the same programs exist in eight
versions: goi-rev, goi-jump, C, Haskell, Python, PyPy, Java and Rust. The
programs are Ackermann, Church numerals, store vs stream, and EMPTY. The
workflow on the Pi:

1. `bench/lang/setup-pi.sh` installs the toolchains.
2. `bench/lang/check.sh` checks that every version gives the right answer.
3. `bench/lang/run.py SCRIPT` measures, with blocks (A), single runs (B),
   STEADY, a memory pass, and a frequency sweep.
4. `bench/lang/summarise.py` makes the statistics, ratios, plots and
   `RESULTS.md`.

The method is in [docs/methodology.md](docs/methodology.md).

**The older harness (historical, November 2026; see `bench/README.md`):** `bench/energy.py` samples `vcgencmd pmic_read_adc` on a Pi 5,
integrates power over the run and subtracts idle power, giving joules used by
the program. `bench/run-all.sh` builds each version of each workload,
calibrates `REPEAT` so each run lasts a few seconds, and measures them.

**Workloads** are listed in `bench/workloads/*.txt` and chosen with
`WORKLOADS` by `run-all.sh`, `memory.sh` and `perf.sh` (default `default`):

| list | programs |
|---|---|
| `default` | `ack 2 3`, `ack 3 2`, `two two two two (λx.Sx) 0` |
| `ack33` | `ack 3 3` (GoI is slow, so it is separate) |
| `church` | `church16` … `church22`: towers of `two`/`three` and a linear `mul = λm n f x. m (n f) x`, giving 2¹⁶ … 2²² successor applications |
| `churcheta` | the same with the innermost numeral η-expanded (`twoe = λf x. iter 2 (λy. f y) x`) |

In this calculus a numeral applied to a numeral is exponentiation
(`m n = nᵐ`), so towers alone jump from 2¹⁶ to 2⁶⁵⁵³⁶. `mul` fills the gaps.
Every program is in `examples/`, and the evaluator checks each one gives 2ᵏ.

**Versions** (the "kinds" of `run-all.sh`, default `goi naive conventional`):

| version | source | what it is |
|---|---|---|
| `goi` | `bench/goi/NAME.c` (`linsyst c`) | the token machine, with `-DSHARE_SUCC` |
| `naive` | `bench/naive/NAME.c` (`linsyst cnaive`) | what an ordinary, unoptimising compiler would produce |
| `conventional` | `bench/conventional/` | hand-optimised C: `ack.c`, and `twoN.c` (N successor calls through a function pointer, `-DN=…`) |
| `ghc` | `bench/haskell/Church.hs` | the same definitions in Haskell, `ghc -O2`; in `memory.sh` and `perf.sh` only |

`bench/gen.sh` regenerates `goi/` and `naive/` from `examples/`; it needs
GHC, so run it before copying `bench/` to the Pi.

**Hardware counters:** `bench/perf.sh` runs each version under
`perf stat` and writes `bench/out/perf.csv`. It counts cycles,
instructions, cache references and misses, L1D load misses, L2 refills,
LLC load misses and duration. For each metric it uses the first event perf
accepts on the machine; on the Pi 5's Cortex-A76 that may mean the Arm
events (`l1d_cache_refill`, `l2d_cache_refill`, `ll_cache_miss_rd`). Without
perf (e.g. on macOS) it says so and exits. It has only been checked against
a stand-in `perf` so far, not on the Pi.

## Memory

> **Measured in November 2026** with the first harness, on the networks of
> that time: `--tfree` and without known-base. The Ackermann rows still
> hold. The `two4` and Church rows, and the conclusions drawn from them,
> are the `--no-known-base` figures: with today's default network the
> Church tokens are 377 bytes. See `docs/known-base-default.md`.

`bench/memory.sh` builds each workload with `-DMEMSTATS` (every version:
`goi`, `goi-share`, `naive`, `conventional`, `ghc`), runs it once and writes
`bench/out/memory.csv`. `WORKLOADS` chooses the lists, as above
(`WORKLOADS="default church churcheta"` takes about 100 s on a Mac).
`WORKLOADS=ack33` (or `ACK33=1`) adds `ack 3 3`, which takes a while: sampling the token at every jump makes the GoI C about 5–10× slower.
On an Apple M-series Mac the `-DSHARE_SUCC` build took 7.3 minutes with
`-DMEMSTATS`, against 43 s without. So never use `-DMEMSTATS` for energy
runs. What is counted:

- **GoI:** the token, sampled after every step, the same way as the
  Haskell machine's `Stats`. A test checks that the two agree.
  - m is one bit per entry (Mackie §5).
  - In i and s, a pair of counters is 2 words and a bare count is 1 word.
  - d is 1 word per entry.
  - `peak_bytes` is the largest the whole token gets at any one moment,
    rounded up to whole bytes. This is not the sum of the separate peaks.
- **Conventional:** how far the call stack goes below `main`, from probing
  `__builtin_frame_address(0)` in each call. Taking a local's address
  instead would stop the compiler turning `ack`'s tail calls into a loop,
  so the measured build would no longer match the one used for energy.
  Painting the stack gives the same figure to within 16 bytes (the deepest
  frame's saved registers).
- **Naive closure C:** call-stack depth (the same frame-address probe) plus
  the heap the bump allocator hands out.
- **GHC:** total allocation and maximum residency from `+RTS -s`.
  Residency is only sampled at major GCs, and `peak_rss_kb` for GHC is the
  RTS's "total memory in use".
- **Cap:** a GoI run whose s stacks pass 64 MB (`SCAP_MB`) stops cleanly
  and is recorded as `capped`, with the peaks reached so far.
- **RSS** is that of the whole process. It is mostly the C runtime: a
  program that does nothing uses about 1.7 MB.

macOS (Apple clang, `-O2`):

| program | version | peak bytes | m bits | i words | s words | d words | RSS KB |
|---|---|---|---|---|---|---|---|
| ack 2 3 | GoI | 121 | 2 | 4 | 4 | 9 | 1792 |
| | GoI + SHARE_SUCC | 81 | 2 | 4 | 4 | 5 | 1792 |
| | conventional | 464 (stack) | | | | | 1728 |
| ack 3 2 | GoI | 297 | 2 | 4 | 6 | 29 | 1792 |
| | GoI + SHARE_SUCC | 177 | 2 | 4 | 6 | 15 | 1792 |
| | conventional | 1104 (stack) | | | | | 1728 |
| two two two two (λx.Sx) 0 | GoI | 1,048,913 | 5 | 2 | 65577 | 65538 | 3536 |
| | GoI + SHARE_SUCC | 524,625 | 5 | 2 | 65577 | 2 | 3024 |
| | conventional | 240 (stack) | | | | | 1744 |
| ack 3 3 | GoI | 553 | 2 | 4 | 6 | 61 | 1776 |
| | GoI + SHARE_SUCC | 305 | 2 | 4 | 6 | 31 | 1776 |
| | conventional | 2128 (stack) | | | | | 1744 |

- **For Ackermann the token is smaller than the conventional call stack:**
  about 4× smaller, or 6–7× with `-DSHARE_SUCC`. The d stack is the
  part that grows.
  - The conventional stack holds a 32-byte frame for each pending inner
    call, and how many calls are pending grows with the result.
  - The token's d stack also grows with the result, but at 8 bytes an
    entry. `-DSHARE_SUCC` roughly halves it.
- **For `two4` the token is very large,** although m, i and d stay tiny
  with `-DSHARE_SUCC`. At its peak the s stacks hold 65,577 words (about
  2¹⁵ saved counter pairs). One t node alone needs more than 32,769
  entries, which is why `SMAX` stays at 2¹⁶. The conventional loop needs a
  constant 240 bytes. Worth checking whether this growth is inherent, or
  comes from the one-stack-per-t-node choice in decision 3.
- These are the token's own sizes. The generated C reserves static arrays
  of the maximum sizes, but pages it never touches aren't resident, as the
  RSS column shows.

### The Church workloads

macOS, `WORKLOADS="church churcheta" bench/memory.sh`. GoI and naive figures
are exact counts and should be the same on the Pi; the GHC figures may
differ slightly.

| program | result | GoI token | GoI + SHARE_SUCC token | naive heap + stack | hand-optimised stack | GHC allocated | GHC max residency |
|---|---|---|---|---|---|---|---|
| church16 | 2^16 | 1.0 MB | 512 KB | 1.2 KB | 240 B | 1.1 MB | 43.3 KB |
| church17 | 2^17 | 2.0 MB | 1.0 MB | 1.3 KB | 240 B | 2.1 MB | 43.3 KB |
| church18 | 2^18 | 4.0 MB | 2.0 MB | 1.4 KB | 240 B | 4.1 MB | 43.3 KB |
| church19 | 2^19 | 8.0 MB | 4.0 MB | 1.4 KB | 240 B | 8.1 MB | 43.3 KB |
| church20 | 2^20 | 16.0 MB | 8.0 MB | 1.5 KB | 240 B | 16.1 MB | 43.3 KB |
| church21 | 2^21 | 32.0 MB | 16.0 MB | 5.0 MB | 240 B | 40.1 MB | 43.3 KB |
| church22 | 2^22 | 64.0 MB | 32.0 MB | 1.6 KB | 240 B | 64.1 MB | 43.3 KB |
| churcheta16 | 2^16 | 1.0 MB | 512 KB | 1.0 MB | 240 B | 2.1 MB | 43.3 KB |
| churcheta17 | 2^17 | 2.0 MB | 1.0 MB | 1.0 MB | 240 B | 2.1 MB | 43.3 KB |
| churcheta18 | 2^18 | 4.0 MB | 2.0 MB | 3.0 MB | 240 B | 7.1 MB | 43.3 KB |
| churcheta19 | 2^19 | 8.0 MB | 4.0 MB | 7.0 MB | 240 B | 15.1 MB | 43.3 KB |
| churcheta20 | 2^20 | 16.0 MB | 8.0 MB | 15.0 MB | 240 B | 31.1 MB | 43.3 KB |
| churcheta21 | 2^21 | 32.0 MB | 16.0 MB | 21.0 MB | 240 B | 40.1 MB | 43.3 KB |
| churcheta22 | 2^22 | 64.0 MB | 32.0 MB | 63.0 MB | 240 B | 127 MB | 43.3 KB |

- **The GoI token is the largest thing here.** The s stacks grow by one
  word per successor application (`s_words_per_result` is 1.000 in every
  row), so with `-DSHARE_SUCC` the token is 8 bytes per successor. It
  just exceeds the Pi 5's 512 KB L2 at 2¹⁶ and its 2 MB L3 at 2¹⁸. Without
  `-DSHARE_SUCC`, d grows at the same rate and doubles it. η-expansion
  makes no difference to GoI.
- **Plain towers cost the naive closure code almost nothing.** Applying a
  numeral to a function builds a few closures once; after that there are
  only calls, so `church16` … `church22` need about 1.5 KB.
  - `church21` is the exception (5 MB). Its inner `mul` sits under a λ that
    is called 2¹⁶ times, and each call allocates.
  - In `churcheta`, the η-expanded numeral allocates `λy. f y` on every
    call. That is about 16 bytes per successor: 1 MB at 2¹⁶ and 63 MB at
    2²², past L3 from 2¹⁸ on. This is the family where the ordinary
    baseline is out of cache too.
- **The hand-optimised loop** needs a constant 240 bytes of stack.
- **GHC allocates 16–32 bytes per successor** (64–127 MB at 2²²), but it
  all dies young. Residency stays at the RTS's 43 KB, so the live data
  stays in cache.
- **So on these workloads the hypothesis runs the other way.** GoI's token
  isn't small: because of the one-stack-per-t-node choice in decision 3,
  it is the version that leaves the caches first. The two `churcheta`
  columns (GoI and naive) are the pair where both sides are out of cache.
