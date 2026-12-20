# Performance of the generated C: where the instructions per jump go

Phase D, step 1: a profile of the C that `linsyst c` generates by
default, before any performance option existed. Step 2's options and
their measurements are in "Step 2: height-saving records and locals"
below, and the later steps (guard pages, fusion, and what remains per
jump) in "Steps 2b, 3 and 4". It covers the leaping machine
(`-DJUMP`) on ack 3 10 and ack 3 11, and both machines on church16. It
breaks the instructions per jump into stack traffic, branches, checks, and
the leaping machine's record and arena work. The measurements were taken
on 20 December 2026 at commit 2a19e2a. Every run was short, at most a few
seconds; the instruction traces used smaller programs.

Words: a *jump* is any move of the token along an edge, which is one
`goto` in the C. A *leap* is the leaping machine's shortcut from an answer
to its question, and it counts as one jump.

## Summary

- **The leaping machine runs about 12 instructions per jump on Ackermann
  (12.06 on ack 3 10 and on ack 3 11) and 14.7 on church16.** On the Mac
  that is 1.8 to 2.0 cycles per jump on ack. The Pi figure for ack 3 12,
  about 13, is consistent, since the Pi uses gcc and a Cortex-A76.
- **The reversible machine runs 1.3 instructions per jump** on church16,
  the same network and the same blocks. So the leaping machine's cost is
  not in the node rules. It comes from how the leaping machine stores the
  token: m, i and s are linked cells in arenas, so that a record can hold
  a pointer to each.
- **The leap itself is cheap.** One ask and its answer cost roughly 90 to
  180 instructions, which comes to 0.002 per jump on ack (one leap per
  46,000 jumps) and about 1 to 2 per jump on church16 (one leap per 100
  jumps).
- **The cost is in the persistent stacks.** Of ack's 12.06 instructions:
  - 2.6 go to popping linked cells (`jmpop`) and 2.5 to allocating them
    (`jalloc`).
  - Giving popped cells back at once (`JFREE`) costs 3.4 (an ablation).
    It cannot simply be dropped: without it church16's peak memory goes
    from 1.7 MB to 474 MB.
  - The overflow and underflow checks cost 2.8 (an ablation).
  - Without both, ack runs 6.7 instructions per jump, and ack 3 11 takes
    1.03 s instead of 1.33 s.
- **There are no m bit operations.** m is one byte per entry in the
  reversible machine and one 16-byte linked cell per entry in the leaping
  machine. Its height is at most 5 in these programs.
- **The persistent stacks are almost never needed.** In ack 3 10 and in
  church16:
  - The token never pops m below the height saved in the top record, and
    pops i below it once in all of ack 3 10.
  - Copy-on-write copies a cell only once per ask.
  - `JFREE` gives back nearly every popped cell at once.

  So a cheaper representation that gives the same results looks possible
  (see "What this suggests").
- **Pushes and pops of m are a quarter to a half of all jumps.** On ack, 4
  of the 17 blocks in the hot cycle push on m and 4 pop. Half the pushes
  (37% on church16) go straight to a multiplexer's principal port, where
  the next block pops the entry again.
  - In the reversible build, clang removes such pairs. It threads through
    the gotos and keeps the stack tops in registers: only 0.08 of a `b`
    instruction runs per jump, and only 0.13 loads and 0.13 stores.
  - In the leaping build it does not. There, the stores per jump reach 2.8
    and the address computations of globals 1.0.

## Setup

- **Machine:** Apple M3 Pro, macOS 27.3, Apple clang 21.0.0. Every run
  is at `-O2`.
- **Builds:** the same flags as `bench/lang`'s versions. goi-rev uses
  `-DSHARE_SUCC`, and goi-jump uses `-DSHARE_SUCC -DJUMP`. The default
  network is used (`--tpaper`, known base).
- **Timed builds don't count.** They have no `-DCOUNT`, which adds about 4
  instructions per jump (16.0 against 12.06 on ack 3 10). The jump counts
  come from a separate `-DCOUNT` build.
- **No reversible ack runs.** The reversible machine is not run on ack 3 N
  at all, because it is far too slow: ack 3 3 already takes 227,640M
  jumps (README, "Against the paper's table"). ack 3 12 and church17 and
  above are for the Pi.

## Totals

Instructions retired and cycles come from `/usr/bin/time -l`. The empty
program's count, about 11.4 million (the process start), is subtracted
before dividing by the jumps. The times are single runs; RSS is the
process's peak.

| program | machine | jumps | leaps | instr/jump | cycles/jump | time | peak RSS |
|---|---|---|---|---|---|---|---|
| church16 | reversible | 112,215,438 | | 1.31 | 0.39 | 0.07 s | 1.6 MB |
| church16 | leaping | 56,107,720 | 559,497 | 14.72 | 2.9 | 0.22 s | 1.7 MB |
| ack 3 10 | leaping | 380,078,900 | 8,180 | 12.06 | 1.8 | 0.4–0.5 s | 2.2 MB |
| ack 3 11 | leaping | 1,520,724,796 | 16,371 | 12.06 | 1.8–2.0 | 1.2–1.3 s | 2.8 MB |

The leaping machine's jump count on ack 3 N grows by a factor of about 4
per step of N. So ack 3 12 is about 6.1 billion jumps.

## Where the jumps go

A block-counting copy of the C (`bench/profile/blocks.py`) counts how
often each (node, port) block runs. The counts sum exactly to the jumps.

On ack 3 10 the run is almost entirely one fixed cycle of 17 blocks,
each run about 22.35 million times:

| blocks in the cycle | rules |
|---|---|
| 4 multiplexer side ports | l, r (push on m) |
| 4 multiplexer principal ports | l*, r* (pop m) |
| 3 counter c blocks | s ×2, and s* at the principal port |
| 3 counter c′ blocks | s′* or z′* at the principal port ×2, z′ |
| 2 t node blocks | t₀ and t₀*: move the top of i to s and back |
| 1 S result side | §5 shared question: S counts itself in the top record |

The other blocks (I, the numbers, z, s′) run about 8,000 times each.

On church16 the mix is the same for both machines, even though the
leaping machine makes half the jumps:

| block kind | share of jumps |
|---|---|
| multiplexer side ports (push on m) | 28% |
| multiplexer principal ports (pop m) | 28% |
| t nodes | 13% |
| known-base t nodes | 6% |
| counters c, c′ | about 20% |
| numbers, I and S | the rest |

## The instruction mix per jump

These figures come from single-stepping one whole run under lldb
(`bench/profile/trace.py`). Each executed instruction is classified by
opcode, and attributed to the inlined helper it came from with `atos`
(`bench/profile/mix.py`). Stepping is slow, so the traced programs are
small but have the same hot blocks:
- ack 3 2, 5,076 jumps;
- `two two two (λx.Sx) 0`, the church16 network with one `two` fewer
  (3,328 leaping jumps, 6,654 reversible).

Their totals match the large runs: 12.46 against 12.06, 14.75 against
14.72, and 1.34 against 1.31.

| per jump | ack 3 2, leaping | church, leaping | church, reversible |
|---|---|---|---|
| **all instructions** | **12.46** | **14.75** | **1.34** |
| load | 2.05 | 2.46 | 0.13 |
| store | 2.82 | 3.65 | 0.13 |
| conditional branch (rule choices) | 1.44 | 1.46 | 0.15 |
| compare (rule choices) | 1.27 | 1.29 | 0.03 |
| check: compare and branch to a fail path | 0.93 | 1.18 | 0.17 |
| goto (`b`) | 0.08 | 0.20 | 0.08 |
| computed goto (`br`, the leap) | 0.01 | 0.01 | — |
| address of a global (`adrp`) | 1.03 | 0.99 | 0.00 |
| other ALU (add, mov, select, …) | 2.84 | 3.50 | 0.66 |
| *of which, by inlined helper:* | | | |
| `jmpop` (pop a linked m cell, with JFREE) | 2.57 | 3.33 | — |
| `jalloc` (allocate an arena cell, with its check) | 2.53 | 3.09 | — |

Notes:

- **Gotos cost almost nothing.** Clang lays the blocks out so that most
  gotos fall through or merge into a conditional branch. A "jump" is
  rarely a branch instruction.
- **The trace's check count is too low.** It counts 0.9 to 1.2 check
  instructions per jump, but removing the checks saves 2.8 (below).
  Without the checks, the compiler also stops computing the values they
  compare, such as each arena's limit, and stops keeping them in
  registers.
- **Code can't be attributed to blocks.** Clang merges code across blocks
  and leaves some without a line number. In the ack trace that is about
  14% of the executed instructions. So the table goes by instruction kind
  and helper, which are exact, not by block.

## Ablations

These are throwaway copies of the generated C with one cost removed
(`bench/profile/ablate.sh`). Each copy gives the same result and the same
jump and leap counts as the original. The ablations overlap, so their
savings do not add up.

| variant | ack 3 10 | ack 3 11 | ack 3 11 time | church16 | church16 peak RSS |
|---|---|---|---|---|---|
| as generated | 12.06 | 12.06 | 1.33 s | 14.72 | 1.7 MB |
| no overflow or underflow checks | 9.30 | 9.30 | 1.10 s | 11.84 | 1.7 MB |
| no `JFREE` (cells given back only at the answer) | 8.65 | 8.65 | 1.10 s | 14.78 | 474 MB |
| neither | 6.66 | 6.66 | 1.03 s | 12.16 | 474 MB |

The figures are instructions per jump.

- **Checks:** 2.8 instructions per jump on ack, 23% of the total. The
  checks are:
  - the overflow tests on d, m and i;
  - the arena limit in `jalloc`;
  - the record limit in `ASK`;
  - the underflow tests on m and s.
- **`JFREE`:** 3.4 per jump on ack, 28% of the total. It costs a compare
  with the arena's mark and its top on every pop. On church16 it costs
  nothing extra, and it is what keeps memory small. With few records the
  arenas are rarely cut back, so popped cells must be given back at once.

## Events in the persistent stacks

A counting copy (`bench/profile/events.py`):

| | ack 3 10 | church16 |
|---|---|---|
| jumps | 380,078,900 | 56,107,720 |
| asks = answers (leaps, plus the root) | 8,180 | 559,497 |
| m cells allocated (per jump) | 89.4M (0.235) | 15.6M (0.279) |
| i cells allocated | 22.4M | 5.7M |
| s cells allocated | 22.4M | 3.6M |
| cells given back at once by `JFREE` | 134.1M | 24.9M |
| pops not given back (shared with a record) | 8,177 | 0 |
| copy-on-write copies of i / of the s heads | 8,178 / 8,178 | 0 / 1 |
| m pops below the top record's saved height | **0** | **0** |
| i pops below the top record's saved height | 1 | 0 |

Copy-on-write happens about once per ask. Between a question and its
answer the token never popped m below the height it had when the question
was asked, and popped i below it once in all of ack 3 10. That is only
what these two programs do, not a property proved for every program.

## The leap's records

- **Size:** a record is 96 bytes on ack, which has 1 t node, and 152 bytes
  on church16. It holds a pointer per stack and the top of every arena,
  so it grows with the number of t nodes.
- **Cost per leap:** from the traces, an ask and its answer cost
  - about 19 instructions on the `ASK` line,
  - about 21 on the `ANSWER()` line,
  - and up to about 48 more of merged code, run at most twice per leap.

  That totals roughly 90 instructions on ack. It is roughly 180 on the
  small church program, whose loops over the arenas have 9 entries
  instead of 4.
- **Per jump:** that is negligible on ack (0.002) and about 1 to 2 on
  church16.
- **Memory at peak, ack 3 11** (`-DMEMSTATS`):
  - 8,191 records, 786 KB;
  - 459 KB of arena cells;
  - d of 8,191 words, 64 KB.

  The whole process peaks at 2.8 MB.

## What this suggests for step 2

These are ordered by the size of the cost they address. None of them is
implemented yet.

1. **Cheaper leap bookkeeping (`--opt=heights` or similar).** In these
   programs the token keeps m and i intact below the height a question
   saw until its answer comes. If so, m, i and s can be plain arrays as
   in the reversible build, and a record can save heights instead of
   pointers.
   - The rare pop below a saved height, or an in-place change below it,
     would have to save the overwritten entries, for example in an undo
     log, to keep results identical.
   - This would remove `jalloc`, `jmpop`, `JFREE` and copy-on-write: about
     5 to 8 of the 12 instructions per jump.
   - It would also let the compiler do what it does for the reversible
     build.

   This is the "cheaper leap bookkeeping" item, and the profile says it
   is the big one. The undo log needs care: it must save every entry the
   rare pop overwrites, in order, so that restoring gives exactly what
   the record saw.
2. **Stack tops in local variables (`--opt=regs`).** In the leaping build
   the tops of m, i and s, the arena tops and the record pointer are
   globals, written through `char *` arena pointers that may alias them.
   So they are reloaded and stored around every block: 1.0 `adrp` and 2.8
   stores per jump. Locals whose address is never taken would let them
   live in registers. This partly overlaps with item 1.
3. **Cheaper checks (`--opt=nocheck` or guard pages).** The checks cost 2.8
   instructions per jump. Overflow could instead be caught by an unmapped
   guard page after each array or arena; underflow cannot happen in a
   checked program. To keep the default safe, this should stay opt-in,
   or use guard pages so that an overflow still stops the program.
4. **Superblocks (`--opt=fuse`).** A push whose next block is a
   multiplexer's principal port is always popped again, with a known
   direction: 12% of ack's jumps are such pairs. Fusing fixed sequences
   removes the stack traffic and keeps the jump count, which can be
   reported separately from the executed blocks. The reversible build
   shows how much the compiler already gains when it can see through a
   sequence.
5. **Stack layout for locality.** Not a bottleneck on the Mac: the
   working set is a few hundred KB and ack runs at about 6 instructions
   per cycle. It may matter on the Pi's A76, which should be measured
   there.

## Step 2: height-saving records and locals

Two opt-in code-generation options for the leaping machine's C were
measured on 20 December 2026. They are `linsyst c --opt=heights` and
`linsyst c --opt=heights,regs` (`CodeOpts` in `src/CGen.hs`, `Stacks` in
`src/CGen/Runtime.hs`). Without `--opt` the C is byte-identical to
before, and `scripts/semcheck.sh` checks that. Both options change only
the code inside `#ifdef JUMP`, so the same file compiled without `-DJUMP`
is the default reversible machine.

- **`heights`.**
  - m, i and s are arrays, as in the reversible machine. A record saves
    their heights instead of pointers.
  - Each stack has a watermark: below it, every entry is as all live
    records saw it. Popping an entry below the watermark, or changing the
    top of i in place below it, first saves the entry in an undo log and
    lowers the watermark. A push writes at the height, never below the
    watermark, so it needs nothing.
  - A question saves the heights, the watermarks and the log's length,
    then raises the watermarks to the heights. Its answer undoes the log
    back to that length and restores the heights and watermarks.
  - Each entry is saved at most once per record, and the scheme nests
    correctly; the argument is in the comment on `Stacks`.
  - It replaces the linked cells, the arenas, copy-on-write and `JFREE`.
- **`regs`** (needs `heights`). The heights, the watermarks, the numbers
  of records and undo entries, the top of d and the top entry of i are
  local variables of `run_once`. The rest of d and i is in memory.

### Tests

The test suite's section 5e compiles the default, `heights` and
`heights,regs` C for 132 cases:
- the 13 golden programs, and the small `examples/` files including
  `two4` (church16), each under the default network and `--per-iterator`,
  with and without the shared question;
- 40 random programs, chosen because their leaping run pops below a
  record's saved heights, so the undo log is used. About 2% of the
  generator's programs do.

All three Cs must print the same result, exit status and stuck message,
jump and leap counts, heights, peak records, token peaks (`-DMEMSTATS`)
and token writes (`-DWRITESTATS`). Each must also agree with the Haskell
leaping machine on the result, jumps, leaps and peak records. On the
golden programs, the options' reversible C must also print what the
default's does. The undo log reaches 56 entries on the golden programs,
131,070 on `two4` and up to 30 on the random programs.

### Results

The figures come from the same scripts as step 1: `OPT=… bench/profile/gen.sh`,
then `bench/profile/totals.sh`. The builds use `-DSHARE_SUCC -DJUMP` at
`-O2`. The results, jump and leap counts are the same in every variant.

| per jump | default | heights | heights,regs |
|---|---|---|---|
| ack 3 10: instructions | 12.06 | 7.71 | **6.30** |
| ack 3 11: instructions | 12.06 | 7.71 | **6.30** |
| church16: instructions | 14.72 | **8.05** | 9.00 |
| ack 3 10: cycles | 1.80 | 1.37 | **1.08** |
| ack 3 11: cycles | 1.78 | 1.36 | **1.07** |
| church16: cycles | 2.83 | **1.82** | 1.91 |

| run | default | heights | heights,regs |
|---|---|---|---|
| ack 3 10: time | 0.32 s | 0.28 s | 0.25 s |
| ack 3 11: time | 0.88 s | 0.73 s | 0.66 s |
| ack 3 11: peak RSS | 2.8 MB | 2.8 MB | 2.8 MB |
| church16: peak RSS | 1.65 MB | 1.70 MB | 1.70 MB |

The times are single runs. Under about 0.3 s they are dominated by the
process start, which varies from 0.03 to 0.2 s here. Cycles are the better
measure there.

- **`heights` removes 4.4 of ack's 12.1 instructions per jump and 6.7 of
  church16's 14.7.** The persistent stacks' allocation, freeing and
  copy-on-write go, and the compiler can keep the stack pointers in
  registers.
  - On the small church program, which has church16's network, the
    instruction mix goes from 2.46 loads and 3.65 stores per jump to 1.02
    and 1.28.
  - The address computations of globals go from 0.99 to 0.21 per jump.
- **`regs` removes another 1.4 per jump on ack (cycles −21%), but costs
  0.95 on church16.**
  - Per jump it is cheaper. On the small church program it runs 7.58
    instructions per jump against `heights`' 8.02, with 0.66 loads and
    0.80 stores.
  - Per leap it is dearer: about 170 instructions against about 120.
    `ASK` must spill the cached top of i, and the per-t-node heights and
    watermarks are local arrays the compiler keeps on the stack. church16
    has 8 t nodes and leaps once every 100 jumps; ack has one t node and
    leaps once every 46,000 jumps.
- **The checks are now a bigger share.** On the small church program they
  are 1.2 to 1.4 of the 7.6 to 8.0 instructions per jump, so step (3)
  matters more than before.

### What the memory statistics mean with `--opt=heights`

| `-DMEMSTATS` | default | `heights`, `heights,regs` |
|---|---|---|
| `peak_m_bits` … `peak_token_bits` | the token's peaks | the same, and checked equal by the tests |
| `peak_records` | records live at once | the same |
| `record_bytes` | one record: a pointer per stack and the top of every arena (96 bytes on ack, 152 on church16) | one record: the heights and watermarks of m, i and every s stack, and the log's length (80 bytes on ack, 192 on church16) |
| `peak_arena_bytes` | arena cells in use at the peak | (absent) |
| `peak_undo_entries`, `undo_entry_bytes` | (absent) | the undo log's peak length, and the size of one entry (32 bytes) |

With `-DWRITESTATS`, `jumpwrites arena_write_bytes=` becomes
`undo_write_bytes=`; the token's own write counts are unchanged.

At the peak, ack 3 11 takes:
- with the default, 8,191 records of 96 bytes (786 KB) and 459 KB of
  arena cells;
- with `heights`, 8,191 records of 80 bytes (655 KB) and 16,380 undo
  entries (524 KB), two per record.

Church16 with `-DSHARE_SUCC` uses no undo entries at all. Without
`-DSHARE_SUCC`, `two4` reaches 131,070. The arrays m, i, s and the undo
log are static and reserved at their maximum sizes; only the pages
touched become resident.

### Next

Done in "Steps 2b, 3 and 4" below: `regs`' leap made cheaper, cheaper
checks, fusion, and a `bench/lang` version of the best combination.

## Steps 2b, 3 and 4: `regs` fixed, guard pages, fusion

Measured on 20 December 2026, with the same scripts and builds as step 2
(`OPT=… bench/profile/gen.sh`, `bench/profile/totals.sh`, `-DSHARE_SUCC
-DJUMP -O2`). All three changes are opt-in and change only the code inside
`#ifdef JUMP`. The default C is byte-identical, and `scripts/semcheck.sh`
checks that.

- **`regs`, fixed.** The s stacks' heights and watermarks are back in
  memory unless the program has a single t node. Only the scalars stay in
  locals. The top of i is no longer spilled to the array at a question:
  the record keeps it.
- **`guard`** (needs `heights`). m, i, d and every s stack end at a page
  boundary, followed by a guard page that cannot be touched. Each array is
  padded at the front, so each stack holds exactly `-DMMAX`, `-DIMAX`,
  `-DDMAX` or `-DSMAX` entries as before. A push past the end faults, and
  a `SIGSEGV`/`SIGBUS` handler prints the message the check would have
  printed (for example `token machine stuck: m overflow: raise -DMMAX`)
  and exits with status 2.
  - The check for m underflow goes too. i and d are unchecked in every
    variant, and m does not underflow on checked programs either: no test
    reaches that check.
  - The s underflow check stays: `--per-iterator` reaches it on checked
    programs.
  - The rare checks on the records and the undo log stay.
  - `-DGUARD` sets the guard size. The default is 16 KB, the page size on
    Apple silicon and on the Pi 5's kernel. The Mac's linker will not
    align static data to more than 16 KB.
- **`fuse`** (needs `heights`). When a multiplexer's side port leads to a
  multiplexer's principal port, the first block pushes l or r and the next
  pops it at once. The fused block does neither and goes straight on to
  where the pop leads. It still counts both jumps, the height m reached
  and the bit written, so every statistic is as before. Under `-DCOUNT` it
  also prints `fused jumps F  executed blocks B`, where F + B is the jump
  count. Pairs counted with `bench/profile/pairs.py` show why the other
  frequent pairs are left alone:
  - ack's hot loop is a fixed cycle of 17 blocks. In it, the multiplexer
    pairs are the only ones where the first block decides the second's
    branch.
  - The other pairs are already joined by direct branches, which the
    compiler places itself, so fusing them would save nothing.
  - 12% of ack 3 2's jumps and 10% of church16's are fused.

### Tests

Section 5e of the test suite now compiles the default C and five
`heights` variants for every case: `heights`, `heights,regs,guard`,
`heights,regs,fuse`, `heights,guard,fuse` and `heights,regs,guard,fuse`.
Between them they cover every pair of settings of `regs`, `guard` and
`fuse`, and all three together. The cases:
- the golden programs, the small `examples/` files and 40 random programs
  that use the undo log, under both networks, with and without the shared
  question;
- 32 stack-size cases: two programs, with and without `-DSHARE_SUCC`, and
  each stack size set to just below what the program needs or exactly
  what it needs (`-DMMAX=1`, `-DMMAX=2`, `-DIMAX=1`, …, `-DULMAX=1`).

The checks:
- As in step 2, every variant must print what the default prints (result,
  exit status, counts, heights, peak records, token peaks and writes) and
  agree with the Haskell leaping machine.
- With `fuse`, F + B must equal the jumps.
- In the stack-size cases, `heights,guard`, `heights,fuse` and
  `heights,regs,guard,fuse` must stop exactly as `heights` does: the same
  message and status, or the same result where the size is just enough.
  19 of the 32 stop with an overflow, so the guard pages are hit on m, i,
  d and s.
- The statistics builds are now `-O0`, because `-DMEMSTATS` makes `-O1`
  slow to compile. The `examples/` files are also built at `-O1 -DCOUNT`.
- Instead of being run, the variants' reversible C is preprocessed and
  must be the default's, token for token.
- `SPEC_SECTION=cCodeOpts $(cabal list-bin spec)` runs only this section,
  in about 7 minutes. Most of that time goes to starting about a thousand
  freshly linked test binaries.

### Results

Instructions per jump (the empty program's instructions subtracted),
cycles per jump (the best of three runs), and time and peak RSS (single
runs). The results, jump and leap counts are the same in every column.

| per jump | ack 3 10 instr. | ack 3 11 instr. | church16 instr. | ack 3 11 cycles | church16 cycles |
|---|---|---|---|---|---|
| default | 12.06 | 12.06 | 14.72 | 1.77 | 2.82 |
| heights | 7.71 | 7.71 | 8.05 | 1.36 | 1.77 |
| heights,regs | 6.30 | 6.30 | 7.14 | 1.12 | 1.66 |
| heights,fuse | 6.36 | 6.36 | 6.80 | 1.06 | 1.40 |
| **heights,regs,fuse** | **5.18** | **5.18** | 6.33 | 0.95 | **1.39** |
| heights,guard | 9.77 | 9.77 | 8.95 | 1.48 | 2.79 |
| heights,regs,guard | 5.47 | 5.47 | 6.27 | 1.24 | 1.80 |
| heights,regs,guard,fuse | 4.53 | 4.53 | **5.76** | **0.89** | 1.81 |
| reversible (`-DSHARE_SUCC`) | | 1.72 (ack 3 2) | 1.32 | 0.49 (ack 3 2) | 0.37 |

| run | ack 3 11 time | ack 3 11 peak RSS | church16 peak RSS |
|---|---|---|---|
| default | 1.18 s | 2.8 MB | 1.65 MB |
| heights | 0.92 s | 2.8 MB | 1.72 MB |
| heights,regs | 0.84 s | 3.0 MB | 1.70 MB |
| heights,regs,fuse | 0.71 s | 3.0 MB | 1.70 MB |
| heights,regs,guard,fuse | 0.68 s | 3.0 MB | 1.74 MB |

The reversible figures for ack are from ack 3 2 run 100 times
(`-DREPEAT=100`, 350 million jumps); ack 3 3 is too long for it.

- **`regs` now loses nowhere.**
  - church16: 7.14 instructions per jump (step 2's `regs`: 9.00;
    `heights`: 8.05) and 1.66 cycles (`heights`: 1.77).
  - ack: 6.30 instructions, as in step 2.
  - ack's cycles are 1.12 against step 2's 1.07, but this is code layout,
    not work. A build that runs exactly the same instructions as step 2's,
    differing only in code that runs at leaps (16,371 times in ack 3 11),
    also takes 5% more cycles. ack's cycle count moves by about that much
    with layout alone, so instructions are the steadier measure there.
- **`fuse` is the biggest single gain after `heights`.**
  - ack: 1.4 instructions and 0.3 cycles per jump fewer.
  - church16: 1.25 instructions and 0.37 cycles fewer.
  - With `regs` too: ack 3 11 runs at 0.95 cycles per jump against the
    default's 1.77 (−46%), and church16 at 1.39 against 2.82 (−51%).
- **`guard` removes instructions but not cycles on this Mac.**
  - With `regs` it saves 0.8 to 0.9 instructions per jump, yet the
    cycles go up 11% on ack and 8% on church16. With `fuse` as well, ack
    gains 6% in cycles but church16 loses 30%.
  - The cause is removing the checks themselves, not the guard pages'
    layout. A copy of the `regs` C with every check deleted by hand, and
    no guard pages, does the same: 1.89G cycles against 1.71G on ack 3 11,
    though it runs 1.9G fewer instructions.
  - Aligning every block (`-mllvm -align-all-blocks=4`, and others) does
    not bring the cycles back.
  - The checks are well predicted and were nearly free here. Why removing
    them slows the M3 down is not known; the branch predictors seeing a
    different pattern of branches is a guess.
  - Without `regs`, `guard` is worse in every way: clang restructures the
    multiplexer blocks into a loop with more loads and stores.
  - The Pi (gcc, Cortex-A76) may well differ, so the option stays for
    measuring there.
- **Peak memory does not change.** The guard pages and the padding
  reserve address space only.

### What remains per jump on ack

The best leaping C (`heights,regs,fuse`) runs 5.18 instructions and 0.95
cycles per jump on ack 3 11. The reversible machine runs 1.72 and 0.49 on
ack (1.32 on church16). The two machines run different mixes of blocks,
though: most of the reversible machine's jumps are answer journeys. So the
comparison below is per block, from instruction traces of ack 3 2 with
`bench/profile/attr.py`. It assigns each executed instruction to the C
block its line belongs to. Code that the compiler merged and gave no line
cannot be assigned: 28% of the instructions in the leaping trace and 24%
in the reversible one.

| block (ack 3 2) | leaping, instr. per execution | reversible |
|---|---|---|
| m, principal (pop and branch) | 6 | 2 |
| t0, entering the iterator (s pop, i push) | 11.4 | 5 |
| t0, leaving the iterator (i pop, s push) | 9 | 5 |
| c, s (in-place increment of the top of i) | 2 to 4 | 1 to 2 |
| c, principal | 3 | 1 |
| S, from the result side (question passes) | 6 | 6 |
| merged code without a line, per cycle | 26 | 8 |

The leaping machine's hot loop is a cycle of 15 blocks (17 jumps, two of
them fused) and about 100 instructions. Reading its disassembly:

- **About 45 are work the reversible machine does too:** the stores and
  loads of pushes and pops, the counters' arithmetic, the tests of popped
  values and of counts, and the branches between blocks.
- **About 25 keep the stacks restorable for a leap** (the undo log's
  watermarks):
  - each pop of m compares the height with m's watermark;
  - each in-place change of the top of i (`IOWN`, in 6 of the 15 blocks)
    compares with i's;
  - the s stack's push and pop compare with theirs;
  - register copies keep the watermarks live across blocks.

  A leap must find the stacks as its question saw them, so some such cost
  is inherent to leaping. This form is far cheaper than step 1's
  persistent stacks, and some of it is removable:
  - i is at most 2 entries deep on ack. A record could copy i whole when
    it is that small, which removes i's tests, about 10 of the 25.
  - A pop that follows a push with no question in between can never go
    below a watermark. A static analysis of heights since the last
    question could drop those tests (`fuse` does this for the multiplexer
    pairs only).
- **About 15 are overflow and underflow checks.** The reversible C has
  the same checks in its source, but clang removes most of them there.
  Its blocks form a fixed control-flow graph, so clang can prove the
  heights across blocks: the reversible machine's multiplexer pop runs 2
  instructions, the load and the test. In the leaping C every resume
  label of a record is a possible target of `goto *resume`, which stops
  that reasoning. These are removable (`guard` removes them), but on this
  Mac their removal does not pay.
- **5 go to `recs[rp-1].ns++`.** With the shared question, an S that the
  question passes counts itself in the top record, so that the answer can
  be corrected at the leap. This is inherent to leaping with
  `-DSHARE_SUCC`, but its cost is removable: kept in a local and saved in
  the record only at a question, it would be 1 instruction.
- **About 10 are register copies** that the compiler adds because more
  state is live: two watermarks, the cached tops of d and i, and the
  heights. They are partly inherent.
- **The leap itself costs nothing per jump here.** About 82 instructions
  per leap, at one leap per 93,000 jumps, is 0.001 per jump.

In cycles the gap is narrower than in instructions: 0.95 against 0.49,
about 2× rather than 3×. The extra instructions are cheap ones. The
leaping loop retires 5.5 instructions per cycle, the reversible one 3.5.

### Next

- Measure the options on the Pi. `bench/lang` has a version for the best
  combination, `goi-jump-opt`, built from `bench/lang/goi-opt/` (C written
  with `--opt=heights,regs,fuse`). `bash bench/lang/fpr.sh opt` measures
  it against `goi-jump` and C on ack 3 12, church-16 and empty, then runs
  the memory pass on them.
- The removable items above, cheapest first:
  - the top record's `ns` in a local;
  - a small i copied whole into the record;
  - static elision of watermark tests after a push.
- Answer caching is not started, as agreed.

## Reproducing

Every tool is in `bench/profile/` and works on a scratch directory.
Nothing there changes the compiler or the committed C.

```sh
W=$(bench/profile/gen.sh)                       # ack3_{2,3,10,11}.c, church16.c, ch4.c, empty.c
bench/profile/totals.sh  $W empty church16 ack3_10 ack3_11
bench/profile/ablate.sh  $W church16 ack3_10 ack3_11
python3 bench/profile/events.py $W/ack3_10.c $W/ev.c && cc -O2 -DSHARE_SUCC -DJUMP -o $W/ev $W/ev.c && $W/ev
python3 bench/profile/blocks.py $W/ack3_10.c $W/cnt.c && cc -O2 -DSHARE_SUCC -DJUMP -o $W/cnt $W/cnt.c && BLOCKS=$W/blocks $W/cnt
# instruction traces (slow, about 300 steps a second: small programs only)
cd $W && cc -O2 -g -DSHARE_SUCC -DJUMP -c -o t.o ack3_2.c && cc -g -o t t.o && dsymutil t
TRACE_BIN=t TRACE_OUT=t.pcs xcrun lldb -b -o "command script import $OLDPWD/bench/profile/trace.py"
python3 $OLDPWD/bench/profile/mix.py t ack3_2.c t.pcs 5076 --leaps 28
python3 $OLDPWD/bench/profile/attr.py t ack3_2.c t.pcs            # instructions per block
# the options: the same, on C written with --opt (here the best combination)
W2=$(OPT=heights,regs,fuse bench/profile/gen.sh)
bench/profile/totals.sh $W2 empty church16 ack3_10 ack3_11
python3 bench/profile/pairs.py $W2/ack3_10.c $W2/p.c && cc -O1 -DSHARE_SUCC -DJUMP -o $W2/p $W2/p.c && PAIRS=$W2/pairs $W2/p
python3 bench/profile/pairs.py --top $W2/pairs $W2/p.c.labels 20     # the most frequent block pairs
# the reversible machine on ack: ack 3 2, 100 times
cc -O2 -DSHARE_SUCC -DREPEAT=100 -o $W/a2 $W/ack3_2.c && /usr/bin/time -l $W/a2
```

Caveats:

- These are Mac figures from clang. The Pi's gcc and Cortex-A76 give
  somewhat different counts, and a much lower number of instructions per
  cycle.
- `-DCOUNT` builds cost about 4 more instructions per jump, so they are
  used only for the counts.
- Instruments' CPU counters (`xctrace`) were not used. The traces are
  exact for the small programs, and the totals check that those programs
  are representative.
