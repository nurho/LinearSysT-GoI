# Known-base as the default: old against new

Since December 2026 the known-base optimisation (Mackie 2017 §5, p. 11;
`KTagK` in `src/Net.hs`) is on by default. In the Haskell machine and in the
generated C, a t node on the base side of an iterator with a literal count
now drops that count on the way out and puts it back on the way in. Before,
it pushed the count on an s stack. `--no-known-base` gives the old network.
Every other default is unchanged: `--tpaper`, and one s stack per t node.

The FPR2 report used the old default (tag `fpr2-2026`). This page compares
the old default with the new one for every program in bench.

## In short

- **Ackermann does not change.** None of its networks has an iterator with
  a literal count on the base side, so known-base never applies. For every
  Ackermann input below (ack 2 3, 3 2, 3 3, 2 24 and 3 12 to 3 17),
  `linsyst c` writes byte-identical C with and without `--no-known-base`.
  Jumps, tokens, stacks, records and arenas are therefore identical too.
  Where both were run they agree exactly (ack 2 3, 3 2, 3 3, 2 24).
- **Church towers (two4, church16–22) take the same jumps, but much less
  space.** Their jump counts are the same, and so are their answer jumps
  and record counts. The peak token falls from up to 32 MB to under 400
  bytes. The largest s stack falls from up to 4.1 million entries to 16.
  The jump machine's arena falls from up to 100 MB to under 1 KB. Peak d
  is 2 words in both configurations.

## How it was measured

- The networks are written by `linsyst c` with the `--tpaper` placement,
  once with known-base (new) and once with `--no-known-base` (old).
- The C is built with `cc -O2 -DSHARE_SUCC -DCOUNT -DMEMSTATS`, plus
  `-DSTACKSPLIT` for the reversible machine or `-DJUMP` for the jump
  machine. These are the flags of the paper's §5 table and of
  docs/jump.md.
- The machine is an Apple M-series Mac. Every run printed the right
  result.
- Definitions:
  - **Jumps** are the C's `-DCOUNT` count.
  - **Peak token** is `peak_token_bytes`: m at one bit an entry, plus 8
    bytes a word of i, s and d. It is the same in both machines.
  - **Largest s stack** is the most entries any one t node's stack held
    (the largest `sN_entries`).
  - **Peak d** is in words.
  - **Records** are the peak records of the jump machine × the size of one
    record. **Arena** is the jump machine's peak arena bytes.

## Church towers: these change

In each "old → new" cell the first figure is without known-base (the old
default) and the second is with it (the new default). Where a column has
one figure, it is the same in both.

| program | reversible jumps | jump jumps | peak token (bytes) | largest s stack | peak d | jump: records | jump: peak arena (bytes) |
|---|---|---|---|---|---|---|---|
| two4 = 2¹⁶ | 112,215,438 | 56,107,720 | 524,625 → 377 | 65,535 → 16 | 2 | 2 × 152 | 1,573,504 → 760 |
| church16 = 2¹⁶ | 112,215,438 | 56,107,720 | 524,625 → 377 | 65,535 → 16 | 2 | 2 × 152 | 1,573,504 → 760 |
| church17 = 2¹⁷ | 123,618,742 | 61,809,372 | 1,048,913 → 377 | 65,536 → 16 | 2 | 2 × 168 | 3,146,400 → 792 |
| church18 = 2¹⁸ | 155,862,454 | 77,931,228 | 2,097,489 → 377 | 196,608 → 16 | 2 | 2 × 184 | 6,292,160 → 824 |
| church19 = 2¹⁹ | 203,572,662 | 101,786,332 | 4,194,641 → 377 | 458,752 → 16 | 2 | 2 × 184 | 12,583,616 → 824 |
| church20 = 2²⁰ | 591,021,494 | 295,510,748 | 8,388,945 → 377 | 983,040 → 16 | 2 | 2 × 200 | 25,166,560 → 856 |
| church21 = 2²¹ | 818,038,198 | 409,019,100 | 16,777,553 → 377 | 1,048,576 → 16 | 2 | 2 × 216 | 50,332,416 → 888 |
| church22 = 2²² | 1,157,776,822 | 578,888,412 | 33,554,777 → 393 | 4,128,768 → 16 | 2 | 2 × 200 | 100,664,032 → 856 |

- **Same path.** Known-base changes what a t node keeps, not where the
  token goes. So the reversible and jump counts are the same in both
  configurations, and so are the answer jumps (559,497 for church16;
  6,130,057 for church22) and the record counts. The jump machine still
  takes half the reversible jumps, to within one.
- **Same peak d.** Peak d is 2 words in both: the change is all in s.
- **What the old network kept.** Without known-base, the t nodes under an
  iterator with a literal count pushed the count on every pass. Their
  stacks grew with the result: 65,535 entries for 2¹⁶, and 4,128,768 for
  2²². The token, and the jump machine's arena that copies it, grew with
  them.
- **What the new network keeps.** With known-base, the largest stack holds
  16 entries at every size, and the token stays between 377 and 393 bytes.
- **two4 and church16 are the same program**, `two two two two (λx.Sx) 0`,
  and their figures are identical.

## Ackermann: this does not change

The C is byte-identical in the two configurations, so each figure below
holds for both the old default and the new.

| program | reversible jumps | jump jumps | peak token (bytes) | largest s stack | peak d (words) | jump: records | jump: peak arena (bytes) |
|---|---|---|---|---|---|---|---|
| ack 2 3 = 9 | 3,026 | 484 | 81 | 2 | 5 | 5 × 96 | 304 |
| ack 3 2 = 29 | 3,500,790 | 5,076 | 177 | 3 | 15 | 15 × 96 | 888 |
| ack 3 3 = 61 | 227,640,265,974 ᵃ | 21,692 | 305 | 3 ᵇ | 31 | 31 × 96 | 1,784 |
| ack 2 24 = 51 | 7,113,537,790 | 11,740 | 249 | 2 | 26 | 26 × 96 | 1,480 |
| ack 3 12 = 32,765 | not run ᶜ | 6,083,717,956 | 131,121 | 3 ᵇ | 16,383 | 16,383 × 96 | 917,496 |
| ack 3 13 = 65,533 | not run ᶜ | 24,336,509,772 | 262,193 | 3 ᵇ | 32,767 | 32,767 × 96 | 1,835,000 |
| ack 3 14 = 131,069 | not run ᶜ | 97,349,315,412 | 524,337 | 3 ᵇ | 65,535 | 65,535 × 96 | 3,670,008 |
| ack 3 15 = 262,141 | not run ᶜ | 389,403,814,748 | 1,048,625 | 3 ᵇ | 131,071 | 131,071 × 96 | 7,340,024 |
| ack 3 16 = 524,285 | not run ᶜ | ≈ 1.56 × 10¹² ᵈ | 2,097,201 ᵈ | 3 ᵇ | 262,143 ᵈ | 262,143 × 96 ᵈ | 14,680,056 ᵈ |
| ack 3 17 = 1,048,573 | not run ᶜ | ≈ 6.23 × 10¹² ᵈ | 4,194,353 ᵈ | 3 ᵇ | 524,287 ᵈ | 524,287 × 96 ᵈ | 29,360,120 ᵈ |

ᵃ From docs/jump.md: an earlier run of the same network.

ᵇ From the jump runs. The jump machine does not report per-stack entries.
Its peak s is 6 words, which is 3 entries, the same as the reversible
ack 3 2.

ᶜ Not feasible. The reversible machine already takes 2.3 × 10¹¹ jumps for
ack 3 3, and its count grows exponentially in the result.

ᵈ Extrapolated from ack 3 12–15, not run. Those four runs follow these
rules exactly:
- peak d = 2ⁿ⁺² − 1;
- records = peak d;
- token = 8 × peak d + 57 bytes;
- arena = 56 × peak d + 48 bytes.

The jump count grows by a factor of 4.00 per step in n. The ack 3 15 jump
run alone took 19 minutes here, so ack 3 16 would take about 1¼ hours and
ack 3 17 about 5.

### Which Ackermann runs were done in both configurations

- **ack 2 3 and ack 3 2:** both machines, both configurations.
- **ack 3 3 and ack 2 24:** the jump machine in both configurations.
- **ack 2 24, reversible:** known-base only.
- **ack 3 12–15:** the jump machine with known-base only.

Every pair that was run agrees in every column. The rows that were run in
only one configuration hold for the other because the C is byte-identical:
this was checked with `cmp` for every input in the table, ack 3 16 and 3 17
included. The C is also identical under `--tfree` and `--troot` (checked
for ack 2 3, 3 2, 3 3, 2 24 and 3 15), the placements bench/mac used.

## What this means for earlier results

- **Ackermann results** in the FPR2 report and in bench/results-* (bench/mac,
  bench/pi-memory and bench/lang) hold unchanged under the new default:
  - Experiments B and C;
  - the same-n and same-input runs;
  - the memory figures.
- **Church results** in those folders, including Experiment A on church16,
  were measured on the old network. Their jump counts and times per jump
  stay valid. Their memory figures are now the `--no-known-base` figures.
  The `kbrerun` stage of bench/lang/fpr.sh measures church16 again on the
  Pi with both networks in the same session (`goi-rev`, `goi-jump`,
  `goi-rev-nokb`, `goi-jump-nokb`, and C).
- **The bench/mac scripts** that reproduce the older Mac results
  (`stack-split.sh`, `writes.sh`) now pass `--no-known-base` explicitly.
