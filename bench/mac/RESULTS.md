# Mac results: iterator state by stack, and total memory written

> **Historical (29 Nov 2026).** These results were measured on the networks of
> that time: `--tfree` (then the default) and without known-base. The scripts
> here pass those options explicitly. See `bench/README.md` and
> `docs/known-base-default.md`.

Run on 2026-11-29 on an Apple M3 Pro (Mac15,6, 11 cores, 36 GB), macOS 27.2.1,
Apple clang 21.0.0, GHC 9.4.8. Details are in [machine.txt](machine.txt). Every C build is
`-O2`, and every GoI build uses `-DSHARE_SUCC`, the configuration used for the energy runs.
Every figure is an exact count from one run, apart from the GHC ones.

**Placements.** "free" puts the t nodes on the free-variable edges of each iterator's step and
base, which is the default (README, decision 2). "root" puts them on the root edges of the step
and base. That is the other reading of the paper's diagram, now available as `linsyst --troot`.
For `ack 3 2`, root gives 4,293,373 jumps, the figure the README quotes for that variant, so it
is the same placement that was tried before. The tests now also run the examples and both
QuickCheck properties (machine = evaluator, reversibility) with root placement, and they pass.

## What was run

| step | script | output |
|---|---|---|
| 0 | `sysctl`, `sw_vers`, compiler versions | [machine.txt](machine.txt) |
| 1 | [stack-split.sh](stack-split.sh): `-DMEMSTATS -DSTACKSPLIT -DSHARE_SUCC -DCOUNT` | [stack-split.csv](stack-split.csv), [stack-split.md](stack-split.md) |
| 2 | [writes.sh](writes.sh) (`ACK33=1` for ack 3 3), [writes-table.py](writes-table.py) | [writes.csv](writes.csv), [writes.md](writes.md), [disasm-conventional.txt](disasm-conventional.txt) |

New code (none of it changes existing targets):

- `linsyst --troot` (`Net.compileWith TRoot`). `compile` is unchanged.
- `-DSTACKSPLIT` (with `-DMEMSTATS`) in the generated GoI C. It reports the peak of i on its
  own, of each t node's s stack, and of all of them together.
- `-DWRITESTATS` in the generated GoI C. It counts every write to the token: m in bits; i, s
  and d in words, pushed and updated in place. It prints totals and bytes written at exit.
- `-DALLOCSTATS` in the naive closure C: total bytes allocated, number of allocations,
  applications and `iter` calls.
- [conventional/ack-calls.c](conventional/ack-calls.c) and
  [conventional/twoN-calls.c](conventional/twoN-calls.c): copies of the hand-written C with
  call counters. The originals in `bench/conventional/` are untouched.

Checks that nothing else changed:

- With the new flags off, the generated GoI C and naive C compile to **byte-identical machine
  code** to what the previous generator produced. This was compared with `otool -tv` for ack 2 3,
  ack 3 2, two4, church16, church20 and churcheta18, under every flag combination in use (none,
  `SHARE_SUCC`, `COUNT`, `MEMSTATS`, `MEMSTATS SHARE_SUCC SCAP_WORDS`).
- `bench/goi/` and `bench/naive/` were not regenerated. The new C is in `bench/mac/goi/` and
  `bench/mac/goi-root/`.
- `cabal test` passes. New tests:
  - **Write counts:** for every example, under both placements, the C `-DWRITESTATS` counts
    equal counts derived step by step from the Haskell machine's trace. The `-DSTACKSPLIT` peak
    of i + s entries equals the machine's `max i`. The answers with `-DWRITESTATS -DSHARE_SUCC`
    are unchanged.
  - **Naive C:** with `-DALLOCSTATS` it gives the same answers on all 35 example programs.

## Step 1: iterator state, split by stack

Peaks over one run, `-DMEMSTATS -DSTACKSPLIT -DSHARE_SUCC -DCOUNT`. Each column is its own peak, so the peaks need not occur at the same moment.
Entries are stack slots; words count a counter pair as 2 and a bare count as 1. Jumps are as `-DCOUNT` reports them
(one more than `linsyst run`, which doesn't count the first edge out of the root).

| program | placement | result | i entries (words) | all s entries (words) | largest one s stack: entries (tag) | i + s entries | d words | m bits | token bytes | jumps |
|---|---|---|---|---|---|---|---|---|---|---|
| two4 | free | 65,536 | 1 (2) | 65,554 (65,577) | 65,535 (t7) | 65,554 | 2 | 5 | 524,625 | 112,215,438 |
| two4 | root | 65,536 | 1 (2) | 65,554 (65,577) | 65,535 (t7) | 65,554 | 2 | 5 | 524,625 | 112,215,438 |
| church16 | free | 65,536 | 1 (2) | 65,554 (65,577) | 65,535 (t7) | 65,554 | 2 | 5 | 524,625 | 112,215,438 |
| church16 | root | 65,536 | 1 (2) | 65,554 (65,577) | 65,535 (t7) | 65,554 | 2 | 5 | 524,625 | 112,215,438 |
| church17 | free | 131,072 | 1 (2) | 131,090 (131,113) | 65,536 (t9) | 131,090 | 2 | 5 | 1,048,913 | 123,618,742 |
| church17 | root | 131,072 | 1 (2) | 131,090 (131,113) | 65,536 (t9) | 131,090 | 2 | 5 | 1,048,913 | 123,618,742 |
| church18 | free | 262,144 | 1 (2) | 262,162 (262,185) | 196,608 (t11) | 262,162 | 2 | 5 | 2,097,489 | 155,862,454 |
| church18 | root | 262,144 | 1 (2) | 262,162 (262,185) | 196,608 (t11) | 262,162 | 2 | 5 | 2,097,489 | 155,862,454 |
| church19 | free | 524,288 | 1 (2) | 524,306 (524,329) | 458,752 (t11) | 524,306 | 2 | 5 | 4,194,641 | 203,572,662 |
| church19 | root | 524,288 | 1 (2) | 524,306 (524,329) | 458,752 (t11) | 524,306 | 2 | 5 | 4,194,641 | 203,572,662 |
| church20 | free | 1,048,576 | 1 (2) | 1,048,594 (1,048,617) | 983,040 (t13) | 1,048,594 | 2 | 5 | 8,388,945 | 591,021,494 |
| church20 | root | 1,048,576 | 1 (2) | 1,048,594 (1,048,617) | 983,040 (t13) | 1,048,594 | 2 | 5 | 8,388,945 | 591,021,494 |
| church21 | free | 2,097,152 | 1 (2) | 2,097,170 (2,097,193) | 1,048,576 (t15) | 2,097,170 | 2 | 5 | 16,777,553 | 818,038,198 |
| church21 | root | 2,097,152 | 1 (2) | 2,097,170 (2,097,193) | 1,048,576 (t15) | 2,097,170 | 2 | 5 | 16,777,553 | 818,038,198 |
| church22 | free | 4,194,304 | 1 (2) | 4,194,322 (4,194,346) | 4,128,768 (t13) | 4,194,322 | 2 | 5 | 33,554,777 | 1,157,776,822 |
| church22 | root | 4,194,304 | 1 (2) | 4,194,322 (4,194,346) | 4,128,768 (t13) | 4,194,322 | 2 | 5 | 33,554,777 | 1,157,776,822 |
| ack2-3 | free | 9 | 2 (4) | 2 (4) | 2 (t0) | 3 | 5 | 2 | 81 | 3,026 |
| ack2-3 | root | 9 | 1 (2) | 3 (6) | 2 (t1) | 3 | 5 | 2 | 81 | 3,690 |
| ack3-2 | free | 29 | 2 (4) | 3 (6) | 3 (t0) | 4 | 15 | 2 | 177 | 3,500,790 |
| ack3-2 | root | 29 | 1 (2) | 4 (8) | 3 (t1) | 4 | 15 | 2 | 177 | 4,293,374 |

- **The i stack on its own never holds more than 1 entry (a pair, 2 words)** on two4 and
  church16–22, under either placement. Mackie's table gives i = 16 for 2^16, so this doesn't match.
  In our machine the iterator state sits in s instead: 65,554 entries at 2^16, about one per successor.
- **On the Church workloads the two placements give the same network** (`linsyst net` output is
  identical). Every iterator here is `iter k f x` with a variable as its step and its base, so the root
  edge of the step or base *is* its free-variable edge. Placement can't explain the s growth here.
- **One t node holds almost all of s:** the one on the *base* edge (`x`) of one `two` (t7 in two4;
  checked with `linsyst net`). Its stack reaches 2^16 − 1 entries in two4. The other t nodes hold
  ≤ 16 entries each. The only 16 in the split is t6, the step edge of that same `two`. Whether that is
  what Mackie's i column counts is a question for Ian, not something these runs show.
- **Ackermann is where the placements differ.** With root placement i holds 1 entry instead of 2 and s
  one more. Peak token bytes are the same (81 and 177 B), and there are 22–23% more jumps.

## Step 2: total memory written

`-O2`; GoI with `-DSHARE_SUCC`. "Peak live" is the most held at one moment.

| program | implementation | t nodes | written / allocated | what is counted | exact bytes | peak live |
|---|---|---|---|---|---|---|
| ack2-3 | GoI | free | 13.38 KB | token writes | 13,379 | 81 B |
|  | GoI | root | 21.84 KB | token writes | 21,843 | 81 B |
|  | naive closure C | - | 72 B | heap allocated | 72 | 616 B |
|  | hand C | - | 640 B | frames × frame size | 640 | 320 B |
|  | GHC -O2 | - | 60.98 KB | heap allocated | 60,976 | 44.33 KB |
| ack3-2 | GoI | free | 15.69 MB | token writes | 15,691,393 | 177 B |
|  | GoI | root | 25.73 MB | token writes | 25,731,313 | 177 B |
|  | naive closure C | - | 88 B | heap allocated | 88 | 1.27 KB |
|  | hand C | - | 8.26 KB | frames × frame size | 8,256 | 960 B |
|  | GHC -O2 | - | 64.84 KB | heap allocated | 64,840 | 44.33 KB |
| two4 | GoI | free | 491.27 MB | token writes | 491,271,225 | 524.62 KB |
|  | GoI | root | 491.27 MB | token writes | 491,271,225 | 524.62 KB |
|  | naive closure C | - | 408 B | heap allocated | 408 | 1.24 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 1.10 MB | heap allocated | 1,102,608 | 44.33 KB |
| church16 | GoI | free | 491.27 MB | token writes | 491,271,225 | 524.62 KB |
|  | GoI | root | 491.27 MB | token writes | 491,271,225 | 524.62 KB |
|  | naive closure C | - | 408 B | heap allocated | 408 | 1.24 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 1.10 MB | heap allocated | 1,101,904 | 44.33 KB |
| church18 | GoI | free | 627.36 MB | token writes | 627,356,732 | 2.10 MB |
|  | GoI | root | 627.36 MB | token writes | 627,356,732 | 2.10 MB |
|  | naive closure C | - | 552 B | heap allocated | 552 | 1.45 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 4.25 MB | heap allocated | 4,248,800 | 44.33 KB |
| church20 | GoI | free | 2.39 GB | token writes | 2,385,130,556 | 8.39 MB |
|  | GoI | root | 2.39 GB | token writes | 2,385,130,556 | 8.39 MB |
|  | naive closure C | - | 624 B | heap allocated | 624 | 1.58 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 16.83 MB | heap allocated | 16,832,696 | 44.33 KB |
| church22 | GoI | free | 4.22 GB | token writes | 4,221,842,492 | 33.55 MB |
|  | GoI | root | 4.22 GB | token writes | 4,221,842,492 | 33.55 MB |
|  | naive closure C | - | 640 B | heap allocated | 640 | 1.66 KB |
|  | hand C | - | 0 B | frames × frame size | 0 | 48 B |
|  | GHC -O2 | - | 67.17 MB | heap allocated | 67,165,384 | 44.33 KB |
| ack3-3 | GoI | free | 1.02 TB | token writes | 1,020,354,540,901 | 305 B |
|  | GoI | root | 1.67 TB | token writes | 1,673,209,643,477 | 305 B |
|  | naive closure C | - | 88 B | heap allocated | 88 | 2.30 KB |
|  | hand C | - | 38.02 KB | frames × frame size | 38,016 | 1.98 KB |
|  | GHC -O2 | - | 112.49 KB | heap allocated | 112,488 | 44.33 KB |

What each implementation's "written" figure counts:

- **GoI:** every write to the token (`-DWRITESTATS`, documented in `CGen.runtime`), in the same
  units as `-DMEMSTATS`. m is 1 bit an entry; i, s and d are 8 bytes a word (a counter pair is 2
  words, a bare count 1).
  - Pushes count. So do in-place changes of a top entry: a counter incremented or decremented is
    1 word, a d top rewritten is 1 word.
  - Pops and stack-pointer updates don't count.
  - Peak live is the peak token size from `-DMEMSTATS`.
- **Naive closure C:** total bytes its bump allocator hands out (`-DALLOCSTATS`). Nothing is
  ever freed, so this equals its peak heap. Peak live is call stack + heap from `-DMEMSTATS`.
- **Hand C:** frames written × frame size.
  - **How the frame size was found:** `writes.sh` compiles the unmodified
    `bench/conventional/*.c` at `-O2`, disassembles it with `otool -tv` and reads each function's
    prologue (`stp …, [sp, #-0xNN]!` or `sub sp, sp, #0xNN`). The listings are kept in
    [disasm-conventional.txt](disasm-conventional.txt).
  - `ack`'s prologue saves x19, x20, x29 and x30: **32 bytes**. clang turns both tail calls into
    a loop, so the only real call is the inner `ack(m, n-1)` (one `bl`). `ack(0, n)` returns
    before the prologue and writes nothing.
  - So the frames counted are the call from `main` plus every inner call, counted in
    `ack-calls.c`. The "calls" in the CSV detail are every source-level call, for comparison
    (44 for ack 2 3, the textbook count).
  - In `twoN`, `iterate` is inlined into `main`, and `succ` is a leaf (`add x0, x0, #1; ret`)
    with a **0-byte** frame: the return address stays in x30. So the N calls write no memory.
  - Peak live is `main`'s frame (64 B for ack.c, 48 B for twoN.c) plus the deepest nesting of
    `ack` frames × 32.
- **GHC:** "bytes allocated in the heap" and "maximum residency" from `+RTS -s`. Residency is
  sampled only at major GCs. About 60 KB of the allocation and the 44 KB residency are the RTS
  starting up, which is why the two Ackermann rows look alike.

**GoI `ack 3 3` timing.** It finished well inside the 15-minute budget, so it is included. Times
were measured one after another on this Mac:

| t nodes | `-DWRITESTATS` | `-DMEMSTATS` |
|---|---|---|
| free | 29 s | 368 s |
| root | 72 s | 408 s |

The `-DMEMSTATS` runs were made separately, both at once, and are kept in
[ack33-memstats-free.txt](ack33-memstats-free.txt) and
[ack33-memstats-root.txt](ack33-memstats-root.txt). The free-placement peak of 305 bytes matches
the README.

**What this shows**

- **GoI writes much more than it holds.**
  - Total token writes come to 3.6–4.5 bytes per jump on every program, so they follow the jump
    count, not the token size.
  - church22 writes 4.22 GB through a 33.6 MB token (about 1,000 bytes per successor).
  - ack 3 3 writes about 1.02 TB through a 305-byte token.
  - The writes are spread over m (bits), i updates (counter increments) and i/s pushes (t nodes).
    The i updates are a third (church22) to a half (ack 3 3) of all words written.
- **Placement:**
  - **Church workloads:** the two placements give identical networks, so the writes are
    identical too.
  - **Ackermann:** root placement writes 63–64% more. Every entry to the step or base moves a
    pair from i to s and back, so the i/s pushes go up about 2.7×. The peak token is unchanged.
- **The conventional versions write little or nothing for the same work:**
  - **Hand C, Church workloads:** writes no memory per successor, because the successor is a
    leaf call and its return address stays in a register.
  - **Hand C, Ackermann:** writes 32 bytes per non-tail call: 8.3 KB for ack 3 2 and 38 KB for
    ack 3 3.
  - **GHC:** allocates about 16 bytes per successor (67 MB at 2²²), but its residency stays at
    the RTS's 44 KB.
  - **Naive closure C:** allocates under 1 KB of heap on all of these programs, because none of
    them is an η-expanded workload. Its stack writes aren't counted (see below).
- **Ratio at 2²² successors:** GoI's token writes are about 63× GHC's heap allocation.

## Problems and caveats

- **Not like for like.**
  - The GoI figure is every write to its whole working state.
  - Hand C counts only stack frames. Its stores in `main`, 48–56 bytes, are a constant and
    are left out.
  - GHC counts only heap allocation, not stack writes or GC copying (the GC copies 3–17 KB, which
    is shown in the CSV detail).
  - The naive closure C counts only heap allocation, as asked. It makes 8.4M applications and
    12.6M `iter` calls for church22 (in the CSV detail), and each of those is a real call that
    writes a stack frame. So its total writes are probably far above the 640 B shown and could
    be comparable to GoI's. Counting them would need per-function frame sizes from the
    disassembly and per-function call counts; I didn't do it.
- **The frame sizes are for Apple clang 21 at `-O2` on arm64.** gcc on the Pi 5 may lay out
  `ack`'s frame differently or keep a call that clang turned into a loop, so these figures should
  be rerun there. `writes.sh` needs `otool` (macOS only); on Linux the frame-size step would need
  `objdump -d`.
- **GoI write accounting is per word of the model token, not per C store.**
  - Pushing a bare count stores an extra `NOPAIR` marker word in the C, but counts as 1 word.
  - Turning a pair back into a bare count rewrites only the marker, and counts 0.
  - Stack-pointer updates aren't counted.
  - The rules are in the comment on `CGen.runtime`, and the test checks the C against them.
- **Mackie's i = 16 for 2¹⁶ is not reproduced** under either placement. i alone never holds more
  than 1 entry on the Church programs.
- **Root placement changes nothing on the Church workloads**, because there the root and the
  free-variable edges coincide. So it can't be the fix for the s growth these workloads show.
  - The one-stack-per-t-node choice (decision 3) is unchanged in both placements.
  - A placement with one s stack per *iterator* was not tried here. The README says it breaks
    `two two`.
- **Small differences:**
  - `-DCOUNT` reports one jump more than `linsyst run`: the first edge out of the root.
  - The C `-DWRITESTATS` d count includes the initial question pushed before the first step.
- **Timing:** the `ack 3 3` `-DWRITESTATS` run with root placement takes 2.5× as long as with
  free placement. That is more than the extra jumps (about 23% on ack 3 2) would explain. I
  haven't looked into why; it isn't an energy-build figure.
- **Mac only.** Nothing here was rerun on the Pi.
