# The answer→question jump

`linsyst run --jump` (Haskell, `Machine.runJump`) and `-DJUMP` (the
generated C) run the token machine with the optimisation of Mackie's 1995
POPL paper (§5, "Questions and answers", p. 207) and his 1994 thesis
(§6.4.3, pp. 189–191). The 2017 paper only mentions it: "computations can
be significantly shortened by jumping in the network" (p. 12).

## The idea

A question travels into a subnetwork and, by well-balancedness (thesis
Theorem 4.5.9), its answer comes back out of the same port with the same m,
i and s as the question had. The walk back carries the answer but changes
nothing else. So when a question is asked, the machine can push a **return
record** holding the port to come back to and the token's m, i and s. When
the answer is produced, it pops the record, restores m, i and s, and jumps
straight to that port with the answer. The 1995 machine does this with a
question stack `qs ::= (M, E, l) : qs` (p. 207) and calls it "reducing the
length of the path traversed by half". It trades space (the records) for
time.

The jump machine is **not reversible**: the walk back is where an ordinary
run keeps the information it needs to undo itself.

## Where records are pushed and popped

| event | node, port, token | the record's port |
|---|---|---|
| question | the root, at the start | the root |
| question | I, arriving from its parent (i₁): it asks for the count | I's count port (where i₂ takes the answer) |
| question | S, arriving at its result side with ∗ (s₁): it asks for its argument (without `--share`) | S's argument port (where s₂ takes the answer) |
| answer | a number node n with ∗ on top: n produces the answer | pop: jump with n |
| answer | S's argument port with n : ∗ (s₂, without `--share`): S produces n + 1 | pop: jump with n + 1 |

With the shared question at S (`--share`, `-DSHARE_SUCC`), S asks nothing:
its result's question goes straight on to its argument. The machine instead
counts the S nodes the question passes in the top record (`recSucc`, `ns`),
and adds that count to the answer when it pops the record. Otherwise the
answer would skip the S nodes that should have incremented it.

The record does not save d. Between a question and its answer, d below the
question's ∗ does not change, so d is already right when the answer jumps
back.

**Answers on the way down.** When the token leaves an iterator upwards, I
hands the count back to the count term (i₂*). The answer then walks down
into the count term until n* turns it back into a question, which comes back
up and leaves through i₁*. The jump machine walks this give-back excursion
like the ordinary machine; it involves no records. If the count term itself
contains an iterator, the excursion re-enters it from above, I asks for
that count again (i₁ pushes a record), and the inner answer jumps back as
usual. The tests check that every run ends with an empty record stack.

## How many jumps are saved

An **answer journey** in an ordinary run runs from the step that produces
an answer to the answer's arrival at the port where its question was asked.
While a journey is under way, its answer may re-enter iterators, and those
ask for their counts again. These inner questions and answers lie inside
the outer journey, and the jump machine skips the outer journey as a whole.
So only outermost journeys count. `Machine.answerJourneys` follows an
ordinary run with the same records and returns its steps, its outermost
journeys and the steps spent on them. For every program:

> jumps of the jump run = jumps of the ordinary run − steps on answer journeys + answer journeys

and the jump run takes exactly one answer jump per journey. `linsyst run
--jump` prints both sides, and the tests check the identity on every
example and on 5,000 random programs (1000 under each of five
configurations).

## The C implementation (`-DJUMP`)

The point of the record is that it is cheap: it holds the m, i and s **as
they were**, without copying them. So m, i and s become persistent linked
stacks.

- **Cells.** m: 16 bytes (`next`, the bit). i and s: 24 bytes (`a`, `b`,
  `next`); `b = NOPAIR` marks a bare count, as before. The tops of the s
  stacks are a block `sheads` of `NTAGS` pointers. d stays an array.
- **A snapshot is a pointer.** A record holds one pointer each for m, i and
  the `sheads` block. It also holds the resume address, the count of S
  nodes (`ns`), the entry counts of m and i, and each arena's top. That
  is 8 × (8 + 3 + NTAGS) bytes: 96 for Ackermann (1 t node), 152 for
  `two4` (8).
- **One arena per stack.** There is an arena for m, one for i, one for the
  `sheads` blocks and one for each t node's s stack. Each reserves
  `-DARENA` bytes of address space (default 1 GB) with one `mmap(…,
  MAP_NORESERVE)` at the start. Pages are committed only when touched.
- **Copy on write.** A cell, or the `sheads` block, is changed in place
  only if it was allocated after the latest record, that is at or above its
  arena's mark. Below the mark a record may share it, so it is copied first
  (`IOWN`, `SOWN`). The counters c and c′ change the top of i in place, so
  they copy it the first time after each question.
- **No garbage.** Within one arena, cells are pushed and popped in stack
  order. So a popped cell above the mark is always the arena's top, and it
  is given back at once (`JFREE`). A popped cell below the mark stays,
  because a record holds it. Popping a record restores m, i and s from it
  and cuts every arena back to its top at the time of the question. What
  was allocated since is unreachable from the restored token and from every
  older record. With a single shared arena, garbage built up between
  records; `two4` overflowed 256 MB before the arenas were split.
- **The jump** is GCC/Clang's computed goto: `ASK(label)` stores `&&label`
  and `ANSWER()` ends with `goto *r->resume`. Each answer jump is one
  `TICK()`, the same as an ordinary edge.
- **Statistics.** `-DCOUNT` adds `answer jumps N  max records R`.
  `-DMEMSTATS` adds `jumpstats peak_records=… record_bytes=…
  peak_arena_bytes=…`, sampled at every jump like the token. The token's own
  figures (`peak_token_bytes` and so on) are measured exactly as without
  `-DJUMP`. `-DWRITESTATS` adds `jumpwrites arena_write_bytes=…
  record_write_bytes=…`: every byte allocated in an arena (pushes and
  copies), and every record pushed. `-DSTACKSPLIT` is not supported with
  `-DJUMP`.
- **Sizes.** `-DRMAX` (records, default 2¹⁷, like `DMAX`: the peak number
  of records equals the peak height of d in every run here). Overflow of
  either stops the run with a message naming the flag.
- Without `-DJUMP`, the generated code compiles to **byte-identical
  assembly** as before this change. This was checked with `cc -O2 -S` on
  `ack 3 2`, `two4` and `church16`, plain, with `-DSHARE_SUCC`, and with
  `-DCOUNT -DMEMSTATS -DSTACKSPLIT -DWRITESTATS`, with and without
  `--known-base`. The node blocks now say `ITA`, `ITB`, `IOWN()` and
  `IDROP()` instead of `ia[ip-1]`, `ib[ip-1]` and `ip--`; without `-DJUMP`
  these expand to the same expressions.

**Tests** (`cabal test`):

- `runJump` gives the evaluator's result on every example and on 5,000
  random programs.
- On the same programs, the jump count satisfies the identity above, with
  one answer jump per journey.
- The C with `-DJUMP -DCOUNT -DMEMSTATS` is checked against `runJump` on
  every example, under four network options, with and without
  `-DSHARE_SUCC`. Result, jumps (the C counts the first jump from the root
  as well, so it reports one more), answer jumps, peak records, peak m,
  peak d and the peak token all agree.

## Results

Apple M-series Mac, `cc -O2`, `--tpaper` networks (which for these
programs are the same as `--tfree`). These figures were taken before
known-base became the default (December 2026), so the plain rows are
`--no-known-base` networks; the Ackermann networks are the same either way.
docs/known-base-default.md compares the two for every bench program. "Reversible" is the ordinary
machine. Jumps are those of the C (`-DCOUNT`). The peak token is
`peak_token_bytes`: m at one bit an entry, plus 8 bytes a word of i, s and
d, the same measure in both machines. The jump machine also keeps records
(peak records × record size) and arenas. Its arenas hold m, i and s as
16- and 24-byte cells, plus the cells the records keep alive.

`church16` is `two two two two (λx.Sx) 0`, the same program as `two4`, so
its figures are identical. `church20` is shown as well.

### With the shared question at S (`-DSHARE_SUCC`), the configuration of the paper's §5 table

| program | paper jumps | reversible jumps | jump jumps | reversible ÷ jump | answer jumps | peak token, both (bytes) | jump: records × size | jump: peak arena (bytes) |
|---|---|---|---|---|---|---|---|---|
| ack 2 3 = 9 | | 3,026 | 484 | 6.3 | 7 | 81 | 5 × 96 | 304 |
| ack 3 2 = 29 | 2.4M | 3,500,790 | 5,076 | 690 | 28 | 177 | 15 × 96 | 888 |
| ack 3 3 = 61 | 4.7M | 227,640,265,974 | 21,692 | 10,494,000 | 59 | 305 | 31 × 96 | 1,784 |
| ack 2 24 = 51 | 537M | 7,113,537,790 | 11,740 | 606,000 | 28 | 249 | 26 × 96 | 1,480 |
| two4 = church16 = 2¹⁶, `--no-known-base` | 92M | 112,215,438 | 56,107,720 | 2.000 | 559,497 | 524,625 | 2 × 152 | 1,573,504 |
| two4, known-base (now the default) | 92M | 112,215,438 | 56,107,720 | 2.000 | 559,497 | 377 | 2 × 152 | 760 |
| church20 = 2²⁰, `--no-known-base` | | 591,021,494 | 295,510,748 | 2.000 | 3,049,865 | 8,388,945 | 2 × 200 | 25,166,560 |

### With the §3 rules for S (no `-DSHARE_SUCC`)

| program | reversible jumps | jump jumps | answer jumps | peak token, both (bytes) | jump: records × size | jump: peak arena (bytes) |
|---|---|---|---|---|---|---|
| ack 2 3 | 3,026 | 509 | 32 | 121 | 9 × 96 | 552 |
| ack 3 2 | 3,500,790 | 5,360 | 312 | 297 | 29 × 96 | 1,696 |
| ack 3 3 | 227,640,265,974 | 22,937 | 1,304 | 553 | 61 × 96 | 3,488 |
| ack 2 24 | 7,113,537,790 | 12,416 | 704 | 457 (jump run) | 51 × 96 | 2,904 |
| two4 = church16, `--no-known-base` | 112,215,438 | 56,173,256 | 625,033 | 1,048,913 | 65,538 × 152 | 15,839,912 |

The reversible `ack 3 3` and `ack 2 24` were not rerun without
`-DSHARE_SUCC`: the shared question changes d, not the path, so the jumps
are the same (README). The reversible token for `ack 2 24` without it was
not measured.

### What this shows

- **Ackermann collapses.** Almost all of an Ackermann run is answers
  walking back. They re-enter the nested iterators on the way, and each
  re-entry asks for its count again. With the jump, `ack 3 3` takes 21,692
  jumps instead of 227,640 million, and `ack 2 24` takes 11,740 instead of
  7,114 million. The count now grows roughly with the size of the
  computation, not exponentially in it.
- **Church towers halve, exactly.** For `two4` and `church20` the jump run
  takes half as many jumps, to within one. The answer only
  walks back up the chain of successors, which is the half of the path the
  1995 paper says is saved.
- **Neither matches the paper's §5 table.** The paper's 92M for `two4`
  lies between our reversible 112M and jump 56M. Its 2.4M, 537M and 4.7M
  for Ackermann lie far above the jump machine's thousands and far below
  the reversible machine's millions to hundreds of billions. So the table
  was not produced by either machine as defined here. Its `ack 3 3` /
  `ack 3 2` ratio of about 2 is in fact close to the jump machine's (4.3)
  and nothing like the reversible machine's (65,000). One possibility is
  that the 2017 implementation jumped only at some nodes.
- **The live token is the same size.** The jump machine passes through the
  same m, i, s and d. What it adds is records and the cells they keep
  alive.
  - With the shared question there are at most 2 records on the towers, and
    on Ackermann as many as the peak height of d.
  - Without it, every S asks, so there is one record per pending S. For
    `two4` that means 65,538 records (10 MB) and 15.8 MB of arenas,
    against a 1 MB token. This is the space-for-time trade the 1995 paper
    describes.
  - With known-base (now the default) and the shared question, `two4` needs 377 bytes
    of token, 304 bytes of records and 760 bytes of arena, and half the
    jumps.
