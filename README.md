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
cabal test                  # paper traces, examples, 3000 QuickCheck cases
cabal run linsyst -- run examples/ack3-2.lst
```

## Usage

```
linsyst check FILE        linearity + type check, print the type
linsyst eval  FILE        reference evaluator (the test oracle)
linsyst run   FILE        token machine: result, jumps, stack heights, and
                          a check against the reference evaluator
linsyst back  FILE        run backwards from the answer to the first question
linsyst trace FILE        print every step of the token
linsyst net   FILE        print the network
linsyst c     FILE [OUT]  compile to C
```

Options when compiling the generated C:

| flag | effect |
|---|---|
| `-DCOUNT` | count jumps and maximum stack heights (leave off for energy runs) |
| `-DSHARE_SUCC` | S reuses its result's question for its argument (Mackie §5); keeps d small |
| `-DREPEAT=n` | repeat the computation n times (to measure short programs) |
| `-DMEMSTATS` | report the peak size of the token and the peak RSS (see [Memory](#memory)) |
| `-DMMAX` `-DIMAX` `-DSMAX` `-DDMAX` | stack sizes in entries: m and i 4096, s 2¹⁶ per t node, d 2¹⁷; an overflow names the flag to raise |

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
| `Machine` | the token (m, i, s, d), node rules, forward and backward runs | Def. 2, §3 |
| `CGen` | network → C with one labelled block per (node, port) | §5 |
| `test/Spec.hs` | the tests | |
| `bench/` | Raspberry Pi energy harness and conventional C baselines | |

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
2. **t nodes go on the free-variable edges** of the step function and the
   base, the edges where the token leaves the iterator's scope.
3. **Each t node has its own stack in s.** The paper indexes s by iterator.
   With one stack per iterator, `two two (λx.Sx) 0` breaks: the token
   leaves through the base, comes back in through the step function and
   restores the wrong state. One stack per t node fixes this, and every test
   passes. This should be checked with Ian, since it isn't proved here.

   The paper's diagram can also be read as putting the t nodes on the *root*
   edges of the step and base. That was tried too. With one stack per
   iterator it breaks `two two` in the same way. With one stack per t node
   it passes the tests and takes about 20% more jumps (e.g. 4.29M for
   `ack 3 2`).
4. **t moves whatever is on top of i,** which is a bare number inside the
   base. The paper only defines it on pairs.
5. **The step function may have free variables** (Θ in the Rec rule).
   Ackermann needs this. Closedness is only a condition on when the
   reduction rules fire, which the evaluator respects.

## Against the paper's table (§5)

With `-DSHARE_SUCC`:

| program | result | max d (paper) | max d (here) | jumps (paper) | jumps (here) |
|---|---|---|---|---|---|
| two two two two (λx.Sx) 0 | 65536 | 2 | 2 | 92M | 112M |
| ack 3 2 | 29 | 15 | 15 | 2.4M | 3.5M |
| ack 2 24 | 51 | 26 | 26 | 537M | 7,114M |
| ack 3 3 | 61 | 31 | 31 | 4.7M | 227,640M |

- **d matches exactly** in every row. For `ack 3 3` it was measured with
  `-DMEMSTATS` (see [Memory](#memory)); its jump count is from a run
  without `-DSHARE_SUCC`.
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
    and then 65,000. Worth asking Ian.
- **The i heights aren't comparable**, because state saved by t nodes lives
  in s here.

## Testing

- The two traces in §3, compared step by step.
- Example programs through four checks: type checker, evaluator, machine,
  and a backward run that must end at the initial question.
- Programs the type system must reject.
- The generated C, compiled with `-DMEMSTATS`, reports the same peaks as the
  Haskell machine for every example (skipped if there is no `cc`).
- QuickCheck on random closed, linear, well-typed programs:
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

See `bench/`. `bench/energy.py` samples `vcgencmd pmic_read_adc` on a Pi 5,
integrates power over the run and subtracts idle power, giving joules used by
the program. `bench/run-all.sh` builds the GoI and conventional versions of
each workload, calibrates `REPEAT` so each run lasts a few seconds, and
measures them.

## Memory

`bench/memory.sh` builds each workload with `-DMEMSTATS`, runs it once and
writes `bench/out/memory.csv`. `ACK33=1` adds `ack 3 3`, which takes a
while: sampling the token at every jump makes the GoI C about 5–10× slower.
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
