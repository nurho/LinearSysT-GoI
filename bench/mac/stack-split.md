# Step 1: iterator state, split by stack

`bench/mac/stack-split.sh` → `stack-split.csv`. GoI C, `-O2 -DSHARE_SUCC -DMEMSTATS -DSTACKSPLIT -DCOUNT`,
one run each; every figure is a peak over the run (per column, so they need not occur at the same moment).
"free" = t nodes on the free-variable edges of step and base (the default); "root" = on their root edges (`linsyst --troot`).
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
