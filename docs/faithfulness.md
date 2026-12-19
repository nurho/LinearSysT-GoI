# How faithful is the implementation to Mackie (2017)?

This audit goes through every part of the machine. For each part it gives
the paper's definition (section, page and figure), the code that implements
it, and a status:

- **exact**: the code does what the paper says.
- **choice**: the paper is silent or ambiguous, and the code makes a
  documented choice.
- **deviation**: the code does something other than what the paper says.

Page numbers are those printed on the 2017 paper (pp. 1–12).

## Sources

| reference | what it is | where it was found |
|---|---|---|
| **2017** | I. Mackie, *A Geometry of Interaction Machine for Gödel's System T*, WoLLIC 2017, LNCS 10388, pp. 229–241 | the user's Zotero library: `~/Zotero/storage/S8R7M5MG/Mackie - 2017 - A Geometry of Interaction Machine for Gödel's System T.pdf`. There is a second copy in `~/Zotero/storage/WPKLERVV/`; the two text extracts differ by 13 bytes, which is a difference in extraction, not in content. |
| **1995** | I. Mackie, *The Geometry of Interaction Machine*, POPL '95, pp. 198–208 | `~/Zotero/storage/FKX2Q76Y/` |
| **1994** | I. Mackie, *The Geometry of Implementation*, PhD thesis, Imperial College, 1994; chapter 6, "A Sequential Data Flow Machine", pp. 163–194 | `~/Zotero/storage/PU4NQQUG/`. The text cache stops at p. 98, so chapter 6 was read from the page images. |
| **2010** | S. Alves, M. Fernández, M. Florido, I. Mackie, *Gödel's System T revisited*, TCS 411 (2010) | `~/Zotero/storage/XE6REU9G/` (System L; the 2017 paper's reference [2]) |

Sections 1–8 are the audit as first written, against commit 9794b73.
Section 9 lists what was changed afterwards, and the summary table (§8)
gives the status after those changes. Code references in §1–8 are to the
audit commit, and their line links open that commit on GitHub, so they
still show the lines meant. The files are
[src/Machine.hs](../src/Machine.hs) (the Haskell machine),
[src/CGen.hs](../src/CGen.hs) (the C backend) and [src/Net.hs](../src/Net.hs)
(the translation T(·)). Where §1–8 describe something that has changed
since, a note in italics points to the item of §9 that changed it.

## 1. The language and its reduction rules

**Paper** (§2, p. 2 and Fig. 1, p. 3). The grammar is
`t ::= x | λx.t | tu | ⟨t,u⟩ | let ⟨x,y⟩ = t in u | n | St | iter t u v`,
typed linearly. The Rec rule has three separate contexts Γ, Θ and ∆, so the
step function u may have free variables. Definition 1 (p. 3) gives the
reductions; Rec1 and Rec2 carry the condition fv(v) = ∅ on the step
function.

**Code.** [src/Syntax.hs](../src/Syntax.hs), [src/Check.hs](../src/Check.hs)
and [src/Eval.hs](../src/Eval.hs).

**Status: exact.** The checker accepts a step function with free variables
(Θ), as the Rec rule allows. The evaluator reduces `iter` only once the step
is closed, which is Definition 1's side condition; 2010 states the same rule
for System L ("if fv(v) = ∅"). README decision 5 explains this.

## 2. The token (Definition 2, pp. 4–5)

> "A token (m, i, s, d) … m is a stack that contains the elements l and r
> … i is a stack which keeps information about the iterator. It can contain
> elements that are either numbers or pairs of numbers … s is an array of
> stacks which keeps temporary information about the different iterators.
> The size of the array is known at compile time, as it depends on the
> number of iterators … d is the data stack that contains numbers and an
> additional element ∗." (pp. 4–5)

| component | paper | Haskell ([Machine.hs:36-52](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L36-L52)) | C ([CGen.hs:192-195](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L192-L195)) | status |
|---|---|---|---|---|
| m | stack of l, r | `[Dir]` | `unsigned char ms[MMAX]` | exact |
| i | stack of numbers or pairs | `[IElem]`, `INum n` or `IPair c1 c2` | `ia[]`, `ib[]`; `ib = NOPAIR` (−1) marks a bare number | exact |
| s | array of stacks, one per **iterator** | `IntMap [IElem]`, one stack per **t node** | `sa[NTAGS][SMAX]`, `sb[NTAGS][SMAX]` | **deviation** (§5.2 below) |
| d | stack of numbers and ∗ | `[DElem]`, `Q` or `A n` | `long long ds[DMAX]`, with ∗ as −1 | exact |
| initial token | (ε, ε, ε, ∗ : ε) (p. 5) | `initialToken` ([Machine.hs:68-69](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L68-L69)) | `reset(); DPUSH(Q);` | exact |
| final token | (ε, ε, ε, n : ε) (p. 5) | `runNat` requires `Token [] [] s [A n]` with every s stack empty ([Machine.hs:182-187](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L182-L187)) | `done:` checks `dp == 1`, `mp == 0`, `ip == 0` and that the top is not ∗, **but not that s is empty** ([CGen.hs:58-60](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L58-L60)) | Haskell exact; C **deviation** (it accepts a final token with something left in s). *Since changed: the C checks s too (§9 item 5).* |
| backward run | from (ε, ε, ε, n : ε) the run ends at (ε, ε, ε, ∗ : ε) (p. 5, Lemma 1 p. 10) | `runBackward` ([Machine.hs:178-179](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L178-L179)); tested on every example and in QuickCheck | not generated | exact |

§5 (pp. 10–11) says how the implementation stores the token: d "can be
separated out as a number stack and a question stack", and the question
stack can be a register of bits. Both our machines keep one d stack whose
entries are a number or ∗. That is a **choice** of representation. It
changes neither the rules nor the heights, and the paper's d column counts
entries, as ours does.

## 3. The nodes (§3, pp. 5–7)

The paper names the ports of a node l1 … ln, with l1 the principal port (•).
Our port numbers count from 0 with port 0 = •. So for every node, port k is
the paper's l(k+1), with one exception, c′, noted below. The rules are in
[Machine.hs `step`](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L73-L144) (Haskell) and
[CGen.hs `block`](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L66-L124) (C).

### 3.1 Number n (p. 5)

> "if the token is a question it collects the value n, otherwise, the token
> is an answer, and it drops off the value n … n(m, i, s, ∗ : d) =
> (m, i, s, n : d)"

Haskell: [Machine.hs:76-79](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L76-L79). C:
[CGen.hs:69-72](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L69-L72). Both rules, n and its inverse n*,
which requires the top of d to be n. **Exact.**

### 3.2 Successor S (p. 6)

> "If the token is a question and arrives at l2, then we … push ∗ onto the
> data stack and the token travels along the edge to l̂1 … s1(m, i, s, ∗ :
> d) = (m, i, s, ∗ : ∗ : d) and s2(m, i, s, n : ∗ : d) = (m, i, n+1 : d)."

(The printed s2 drops the s component; that is a typo.) The paper's l2 is
the result side and l1 the argument. Our port 0 is the result side and
port 1 the argument (see [Net.hs](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Net.hs#L8)). So our 0 is the
paper's l2 and our 1 is the paper's l1. Both have two ports, so this is a
naming difference only.

- Haskell: [Machine.hs:82-89](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L82-L89). s1, s2, s1* and
  s2* exactly; s2* also requires n > 0, which the paper's s2 implies.
  **Exact.**
- C, default: [CGen.hs:77-78, 84-85](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L73-L87). Same rules,
  but the C does not check the preconditions that the Haskell machine checks
  (that s2's second entry is ∗, and that n > 0 in s2*). On a run from the
  initial token these cannot fail (Lemma 1, determinism), and the Haskell
  machine, which does check them, never gets stuck on any test. **Choice**:
  the C trusts determinism and does not check.
- C, `-DSHARE_SUCC`: the §5 optimisation, see §6.2 below.

### 3.3 Multiplexer m (p. 6)

> "Arriving at l1 … If the top of the stack m stack is l, we apply the l*
> transformation and travel along the edge to l̂2. Otherwise … r* … l̂3.
> Arriving at l2 or l3, the token travels along the edge to l̂1, and we need
> to remember which side we came from."

Haskell: [Machine.hs:92-97](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L92-L97). C:
[CGen.hs:88-92](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L88-L92). **Exact.** §5 (p. 11) gives the
assembly code for this node (`lsl R0`, `lsr R0`, a register of bits). The
C uses an array of bytes, one per entry, which is a **choice**; the memory
statistics count one bit per entry, as §5 does.

### 3.4 Iterator I (p. 6)

> "Arriving at l1 … If the token is an answer, then the token travels along
> the edge to l̂3 and we apply an operation called i2. Otherwise, the token
> is a question, and it travels along the edge to l̂2 and we apply the i1*
> operation. Arriving at l2, the token travels along the edge to l̂1, and we
> apply the i1 operation. Finally, arriving at l3, the token travels along
> the edge to l̂1, and we apply the i2* operation … i1(m, i, s, d) =
> (m, i, s, ∗ : d) and i2(m, i, s, n : d) = (m, n : i, s, d)."

Our port 0 is l1 (•, the count term), 1 is l2 (the parent) and 2 is l3 (the
counter c). Haskell: [Machine.hs:100-107](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L100-L107). C:
[CGen.hs:93-100](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L93-L100). **Exact.** The paper's figure of
the recursor (p. 8) does not label the ports. The labelling here is the one
that makes the prose rules reproduce the paper's trace of
`iter 2 (λx.Sx) 3` (p. 9), which the test suite checks step by step
(README decision 1).

### 3.5 Counters c and c′ (p. 7)

> "Arriving at l1, if the top of the i stack is 0, we apply the z*
> transformation and travel along the edge to l̂2. Otherwise … s* … l̂3.
> Arriving at l2 or l3 the token travels along the edge to l̂1, and we apply
> the operation z or s, respectively … z(m, c : i, s, d) = (m, (0, c) : i,
> s, d), z′(m, c : i, s, d) = (m, (c, 0) : i, s, d), s(m, (c1, c2) : i,
> s, d) = (m, (c1 + 1, c2) : i, s, d), s′(m, (c1, c2) : i, s, d) =
> (m, (c1, c2 + 1) : i, s, d)"

- c: port 0 = l1 (•, to c′), 1 = l2 (to I: z), 2 = l3 (the step's
  argument: s). Haskell [Machine.hs:110-119](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L110-L119),
  C [CGen.hs:101-108](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L101-L108). **Exact**, where "the top
  of the i stack is 0" is read as c1 = 0 for c.
- c′: port 0 = l1 (•, to c), **1 = l3** (the step's result: s′), **2 = l2**
  (the base: z′). Our ports 1 and 2 are the paper's l3 and l2. The rules
  are the paper's: z′ applies on arrival from the base and s′ on arrival
  from the step. Only the numbering differs, so that ports 1 and 2 mean
  the same as on c (1 is the edge back towards the counter, 2 the edge that
  carries a step's value). Haskell
  [Machine.hs:122-131](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L122-L131), C
  [CGen.hs:109-116](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L109-L116). **Choice** (port numbering);
  the rules are exact, with "the top is 0" read as c2 = 0 for c′.
- Going towards the base, z′* turns (c1, 0) into the bare number c1. That
  is the paper's z′ read backwards. The paper's trace on p. 9 (edge g, i =
  2 : ε) confirms it.

### 3.6 t nodes (p. 7)

> "Arriving at l1, the token travels towards l̂2, and we apply the
> operation t*. Arriving at l2, the token travels along the edge to l̂1,
> and we apply the operation t … tj(m, (c1, c2) : i, s, d) = (m, i,
> push(j, s, (c1, c2)), d)"

Our port 1 is the paper's l2, the side facing the iterator's own nodes,
and port 0 is l1 (•), facing the term. Arriving at 1 moves the top of i to
s[j]; arriving at 0 moves it back. Haskell
[Machine.hs:134-139](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Machine.hs#L134-L139), C
[CGen.hs:117-121](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L117-L121), with `SPUSH` and `SPOP` at
[CGen.hs:306-310](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L306-L310).

- On pairs: **exact**.
- t_j is defined **only on pairs** (c1, c2). Inside the base the top of i
  is the bare number c1 (after z′*), and a token leaving the base through a
  t node has to save it. Ours moves whatever is on top of i, bare or pair.
  **Choice** (README decision 4). §5 (p. 11) confirms that a base value
  does pass through t nodes: it suggests not pushing it when the count is
  known (§6.3 below).

## 4. The translation T(·) (§3, pp. 7–9)

[Net.hs `build`](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Net.hs#L132-L184).

| term | paper (p. 8) | code | status |
|---|---|---|---|
| n | a number node | `Num` | exact |
| S t | an S node above T(t) | `Succ`: port 0 = parent, 1 = T(t) | exact |
| x | a wire | `Var`: the parent is wired straight to the binder's port | exact |
| λx.t | m node: • to the parent, l2 to T(t), l3 to the occurrence of x | `Lam`: 0 = parent, 1 = body, 2 = x | exact |
| t u | m node: • to T(t), l2 to the parent, l3 to T(u) | `App`: 0 = function, 1 = parent, 2 = argument | exact (the figure's orientation; pinned down by the §3 trace of `(λx.Sx) 3`, tested step by step) |
| ⟨t, u⟩ | m node: • to the parent, l2 = T(t), l3 = T(u) | `Pair` | exact |
| let ⟨x, y⟩ = t in u | m node: • to T(t), l2 to x, l3 to y; the root is u's | `Let` | exact |
| iter u v w | I, c, c′, an m node applying T(v), and t_i on the edges into T(v) and T(w) (figure p. 8) | `Iter` | see below |

### 4.1 The recursor and where its t nodes go

The figure on p. 8 shows: I with • facing T(u); c below I; c′ joined to c
by their principal ports; an m node that applies T(v) to the counter's
argument and feeds its result to c′; and **two t nodes, both labelled t_i**.
One is on the root edge of T(v), between the m node and T(v). The other is
on the root edge of T(w), between c′ and T(w). Each has its • towards the
term. The prose (p. 9) says: "The t_i nodes are used to record the state of
the iterators if the token leaves the scope of the iterator, where a new
index i is associated to each iterator."

Read literally, that gives two rules:

1. **Root placement:** one t node on the root edge of the step function and
   one on the root edge of the base.
2. **One stack per iterator:** both t nodes have the same index i, so they
   share s[i].

The code differs on both counts:

- **Placement: deviation.** `compile` (the default of every command)
  uses `TFree`, which puts one t node on **each free-variable edge** of the
  step and of the base ([Net.hs:175-184, 188-198](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Net.hs#L175-L198)).
  Root placement exists as `compileWith TRoot` (`linsyst --troot`), but it
  is not the default. The README (decision 2) describes free placement as
  the main reading. *Since changed: the default is now the paper's
  placement, `--tpaper` (§9 item 1).*

  The paper's own examples are drawn without t nodes where the step and
  base are closed. The network for `iter 2 (λx.Sx) 3` (p. 9) has none, and
  in Fig. 2 (p. 10, Ackermann) there is a single t1, on the edge of g, the
  only free step function. The text explains this: "There are a number of
  ways that a network can be simplified at compile time" (p. 9). The 1994
  thesis (§6.4.2, pp. 187–188) gives the reason: a t node whose saved
  environment is empty can be left out. A closed step or base never leaves
  through a t node. Its root t node would only save the state on the way in
  and restore it on the way out, and in between the state can just as well
  stay on i.

  Our `TRoot` puts a t node on every root edge, even when the step or base
  is closed. Our `TFree` puts none on a closed step or base, which matches
  the paper's examples. So **neither of our placements is the paper's**:
  the paper is root placement with t nodes left out where the step or base
  is closed. For Ackermann and for the Church towers, that placement gives
  exactly the same network as `TFree` (the step and base are either closed
  or a single variable). For a step such as `add n` (in `mult`) it does not.
- **Stacks: deviation.** Each t node gets its own index, so its own stack
  ([Net.hs:188-198](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Net.hs#L188-L198)). With one stack per
  iterator, `two two (λx.Sx) 0` breaks under either placement: the token
  leaves through the base, comes back in through the step function and
  restores the wrong state (README decision 3). The QuickCheck generator
  builds numeral towers to catch this.

  However, the paper's §5 optimisation for a known base value (§6.3 below)
  stops the base's t node pushing anything when the count is a literal, and
  every count in `two two` is a literal. So the paper's implementation may
  never have met this failure. This is worth asking the author.
  *Since changed: one stack per iterator is an option, `--per-iterator`
  (§9 item 2), and known-base is the default (§9 item 7). One stack per
  iterator then works on `two two`, but still gets stuck when a count is
  computed.*

### 4.2 The other parts of the recursor

The I/c/c′/m wiring is not labelled in the figure. Ours
([Net.hs:162-174](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/Net.hs#L162-L174)) is the wiring that reproduces
the p. 9 trace, and the trace test fixes it. **Exact** as far as the paper
determines it.

## 5. Runs and properties (§4, p. 10)

- **Lemma 1 (determinism).** `step` is a function, and every rule has an
  inverse. The run is checked to be reversible: on every example and in
  `prop_reversible` (1000 random programs per placement), running backwards
  from the answer must end at the initial token.
- **Theorem 1 (correctness).** `prop_machineAgrees` (1000 random programs
  per placement) checks it against the evaluator. So do the examples, and
  `linsyst run`, which compares every run with the evaluator.
- **Theorem 2** (initial and final states are the same for each reduction)
  is not tested directly.

## 6. Section 5, implementation (pp. 10–11)

### 6.1 Compiling to code

> "This is done by compiling each node as a block of code … Edges are then
> just linking information, instructing how to get to the next block of
> code." (p. 11)

[CGen.hs](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L47-L64): one C label per (node, arrival port)
and a `goto` per edge. **Exact** in structure. The paper compiles to
assembly; we compile to C and let the C compiler produce the assembly. A
**choice**.

### 6.2 The shared question at S

> "We can also reduce the size of the question stack in some cases. For
> instance, when we ask for the result of a successor applied to an
> argument, then we can use the same question for the argument as the
> result." (p. 11)

`-DSHARE_SUCC` ([CGen.hs:75-86](https://github.com/nurho/LinearSysT-GoI/blob/9794b737a8deac874a3a989392104aeda9502412/src/CGen.hs#L75-L86)): a question
passes S unchanged, and an answer on the way back is incremented.
**Exact**, as an option. The **Haskell machine does not model it**, so
counts taken with `-DSHARE_SUCC` cannot be checked against the Haskell
machine (a **gap**). *Since changed: the Haskell machine has it,
`--share`, and the C is checked against it (§9 item 4).* Our d heights equal the paper's in every row of its
table only with `-DSHARE_SUCC`, so the table was evidently produced with
it.

### 6.3 Known base value

> "if the number of times a function is being iterated is known, then we
> do not need to push the value on the stack if we leave through a t node
> when compiling the base value, as we know that this value will always be
> the same—a single stack location is all that is needed. This can be
> identified statically." (p. 11)

**Implemented, and the default** (since December 2026; `Net.KTagK`,
`optKnownBase`). At the audit it was a **gap**; it then became an option
(`--known-base`, §9 item 3), and it is now on unless `--no-known-base` is
given. The C backend follows, since it compiles the network: there is no
`-D` flag.

Going into the base, the top of i is always the bare number n, the
iteration count (z′* turns (n, 0) into n). So a t node on the base side of
an iterator whose count is a literal saves the same value every time; with
the optimisation it drops n on the way out and puts n back on the way in.

This matters for comparing with the paper's table. Without it, in `two4`
65,535 of the 65,554 entries of s at its peak are this bare count, in one
t node's stack (`s7`), and the next-largest stack holds 16 entries, the
paper's i = 16. With it (the default) the largest stack is those 16
entries. Ackermann is unaffected: none of its iterators with a literal
count has a t node on its base, and its generated C is byte-identical
either way. `docs/known-base-default.md` gives the old and new figures for
every program in `bench/`.

### 6.4 "Other little improvements"

> "There are other little improvements that can be made also, but it is
> not yet clear if any of these have a significant impact on performance."
> (p. 11)

Unspecified, so they cannot be audited. The paper's Fig. 2 also shows a
β-reduced Ackermann. We do not β-reduce: the README measured it to save
48 jumps on `ack m n`.

### 6.5 The table

> "We show the example program … together with the result, the maximum
> height of the iterator stacks, and the maximum height of the data stack.
> Since two integers are needed for each element of the iterator stack, and
> each data element just one, this means that 2i + d is the total number of
> memory space used. The table also shows the (approximate) number of jumps
> (units are millions) in the network." (p. 11)

The paper's columns:

- **i**: "the maximum height of the iterator stacks". It counts entries of
  2 words each. It is not clear whether it means the i stack, one stack of
  s, or all of them.
- **d**: the maximum height of the data stack, in entries.
- **jumps**: the number of jumps, in millions.

Our columns, measured with the C backend under `-DCOUNT -DSHARE_SUCC
-DMEMSTATS -DSTACKSPLIT`, on the default (`TFree`) networks. *Since
changed: the default is now `--tpaper` (§9 item 1), which builds the same
networks for these four programs; and with known-base, now the default
(§9 item 7), `two4`'s largest s stack is 16 (`docs/known-base-default.md`).*

- **jumps** (`-DCOUNT`): every `goto` between blocks, including the first
  one from the root. That is the number of edges the token travels.
- **max i** (`-DCOUNT`): the peak height of i alone, in entries.
- **largest s stack**: the peak height of the fullest single s stack, in
  entries (`-DSTACKSPLIT`, `sN_entries`).
- **all of s**: the peak number of entries in all the s stacks together.
- **d**: the peak height of d, in entries.

| program | paper i | paper d | paper jumps | max i | largest s stack | all of s | d | jumps |
|---|---|---|---|---|---|---|---|---|
| two two two two (λx.Sx) 0 = 65536 | 16 | 2 | 92M | 1 | 65,535 (16 without the base count) | 65,554 | 2 | 112.2M |
| ack 3 2 = 29 | 3 | 15 | 2.4M | 2 | 3 | 3 | 15 | 3.50M |
| ack 2 24 = 51 | 2 | 26 | 537M | 2 | 2 | 2 | 26 | 7,114M |
| ack 3 3 = 61 | 3 | 31 | 4.7M | 2 | 3 | 3 | 31 | 227,640M |

- **d agrees exactly** in all four rows.
- **The paper's i column agrees with our largest single s stack** for
  Ackermann (3, 2, 3). For `two4` it agrees once the bare base count is
  left out, which is what the §5 optimisation does (§6.3). So the paper's i
  is best read as the height of the fullest stack of saved iterator state,
  in pairs.
- **Jumps** are within about 1.2–1.5× for `two4` and `ack 3 2`. For
  `ack 2 24` we take 13× as many, and for `ack 3 3` about 48,000× as many.
  The README discusses this. The node rules are the paper's, and t nodes
  never choose a direction, so the counts cannot come from the rules.
  Possible causes are optimisations the paper doesn't describe, a jumping
  implementation (see the next section), or approximate figures. Measuring
  the jump machine (`docs/jump.md`) tests the second.

Under `TRoot` (t nodes on every root edge), the same programs take 112.2M,
4.29M, 8,724M and 279,181M jumps, with the same d.

## 7. What the 1994 thesis and 1995 paper add or do differently

- **The token and its stacks (1995 §4).** The 1995 machine
  is for PCF. Its token is (M, E, D), with E a tree of exponentials, and
  Prop. 4.1 bounds M by the size of the type. It has no iterator. The 2017
  machine replaces E by the i and s stacks. Nothing here to compare.
- **Constants and the path back (1995 §4).** A constant "turns the path
  back", and succ applies its function on the way back. This is the same as
  the 2017 number and S nodes. **Same.**
- **Questions and answers, the jump (1995 §5, p. 207; 1994 §6.4.3,
  pp. 189–191).** A question stack `qs ::= (M, E, l) : qs` is pushed where
  a question is asked: at the arithmetic functions and at the conditional.
  When the answer is produced at a constant, the machine pops a record,
  restores the context, and branches to the return address l instead of
  travelling back. This is "reducing the length of the path traversed by
  half", and it "trade[s] off space for time". The 1994 thesis bases it on
  Theorem 4.5.9 (paths are well balanced) and φ*φ = 1. Its footnote 4
  (p. 189) says the discipline is not limited to base type, but that using
  it at every node gives no gain and would be worse. The 2017 paper only
  hints at it ("computations can be significantly shortened by jumping in
  the network", p. 12). **Not implemented before this audit; added as
  `linsyst run --jump` and `-DJUMP`; see `docs/jump.md`.**
- **Leaving out t nodes (1994 §6.4.2, pp. 187–188).** A node that saves an
  empty environment can be omitted. See §4.1: the 2017 examples do this.
- **η-reduction of the net (1994 §6.4.2).** Not done. Our `churcheta`
  workloads η-expand on purpose.
- **Memoisation (1994 pp. 191–192).** Not implemented, and the 2017 paper
  doesn't mention it.
- **A stack implementation without garbage collection of the context
  (1994 §6.5, p. 192).** This is what the 2017 machine (and ours) does with
  i and s.

## 8. Summary

Status after the changes in §9. "Was" gives the status at the audit where
it changed.

| component | paper reference | status | notes |
|---|---|---|---|
| syntax and types | §2, Fig. 1, pp. 2–3 | exact | step may be open (Θ) |
| reduction | Def. 1, p. 3 | exact | Rec fires on closed step only |
| token m, i, d | Def. 2, pp. 4–5 | exact | |
| token s | Def. 2, p. 4; p. 9 | deviation | one stack per t node, not per iterator; needed for `two two`; `--per-iterator` gives the paper's |
| initial / final token | p. 5 | exact | was a deviation in C: the C now also checks that s is empty at the end |
| backward run | p. 5, Lemma 1 | exact | Haskell only |
| number n | p. 5 | exact | |
| S | p. 6 | exact | the C skips precondition checks (choice) |
| m | p. 6 | exact | bytes in C, not register bits (choice) |
| I | p. 6 | exact | ports fixed by the p. 9 trace |
| c | p. 7 | exact | |
| c′ | p. 7 | exact rules, renumbered ports | our 1/2 = paper's l3/l2 |
| t_j on pairs | p. 7 | exact | |
| t_j on a bare count | not defined | choice | needed inside the base |
| T(·) for x, n, S, λ, app, pair, let | p. 8 | exact | app's orientation fixed by the p. 9 trace |
| T(iter): I, c, c′, m | p. 8 | exact | wiring fixed by the p. 9 trace |
| T(iter): t placement | p. 8 figure, p. 9, Fig. 2 | exact (choice where closed) | was a deviation: the default is now root edges with none on a closed step or base (`--tpaper`); `--tfree` and `--troot` remain |
| T(iter): t index | p. 9 | deviation (option for the paper's) | `--per-iterator` gives the paper's; without known-base (`--no-known-base`) it breaks `two two`, and with known-base (the default) it breaks on a computed count |
| code generation | §5, p. 11 | exact (structure) | C instead of assembly (choice) |
| d split into numbers and question bits | §5, p. 10 | choice | one stack; heights unchanged |
| shared question at S | §5, p. 11 | exact (option) | `-DSHARE_SUCC` in C; was a gap in Haskell, now `--share`, and the two agree on jumps, m and d |
| known base value | §5, p. 11 | exact, default | was a gap, then an option; the default since December 2026 (Haskell and C), `--no-known-base` turns it off; gives `two4`'s i = 16 |
| β-reduction (Fig. 2) and "little improvements" | p. 10, p. 11 | not done | worth 48 jumps on ack |
| answer→question jump | 1995 §5; 1994 §6.4.3; 2017 p. 12 | exact (option) | was a gap; now `linsyst run --jump` and `-DJUMP`, see `docs/jump.md` |
| §5 table, d | p. 11 | matches | all four rows |
| §5 table, i | p. 11 | matches as "largest s stack" | two4 with known-base, the default (16) |
| §5 table, jumps | p. 11 | does not match | 1.2× to 48,000× |

## 9. Changes made after the audit

Each change is in the Haskell machine and the C backend, with tests that
would have caught the problem. After them, `cabal test` passes. That
includes the two §3 trace tests and QuickCheck (1000 programs for each
property under each of five configurations: the default, `--troot`,
`--tfree`, `--known-base` and `--share`; since item 7, `--no-known-base`
in place of `--known-base`).

1. **The default placement is now the paper's** (`Net.TPaper`,
   `linsyst --tpaper`). t nodes go on the root edges of the step and base,
   as in the figure on p. 8, but not on a closed step or base, as in the
   networks on p. 9 and in Fig. 2. `--tfree` (the old default) and
   `--troot` (every root edge) are still available. `bench/gen.sh` and
   `bench/mac/` pass `--tfree` explicitly, so they produce what they did
   before. For Ackermann and the Church towers, `--tpaper` and `--tfree`
   build the same network, so every figure already measured for those
   programs still holds.
   - Tests: the network of `iter 2 (λx.Sx) 3` has no t node (p. 9), that
     of `ack 2 3` has exactly one (Fig. 2), and the step of `mult` gets
     its t node on its root edge. The §3 traces are checked under the new
     default.
2. **One stack per iterator is an option** (`--per-iterator`), so the
   paper's s can be run. It stays off. Tests check that it gets stuck on
   `two two (λx.Sx) 0`; that with `--known-base` it computes `two two`; and
   that with `--known-base` it still gets stuck on
   `two (λf x. iter (S 0) f x) (λy. S y) 0`. QuickCheck found this last
   program in its general form (it found a counterexample within 228 cases).
   It is the same problem with a count that is computed, not a literal.
3. **The known-base optimisation of §5 is an option** (`--known-base`;
   `Net.KTagK`). A t node on the base side of an iterator whose count is
   the literal n drops n from i on the way out and puts n back on the way
   in, saving nothing. With it, the largest s stack of `two4` is 16
   entries, the paper's i, and the whole token's peak (C, `-DSHARE_SUCC
   -DMEMSTATS`) falls from 524,625 bytes to 377. The jumps are unchanged
   (112,215,438). It is tested on every example and under
   QuickCheck (agreement and reversibility), and the C's write counts
   match the Haskell machine's.
4. **The Haskell machine has the §5 shared question** (`--share`,
   `Machine.Config`). The C's `-DSHARE_SUCC -DCOUNT` jumps, peak m and
   peak d are now checked against it on every example, under every
   placement. (The C counts one more jump: the first one from the root.)
5. **The C checks the final token's s.** At the end of a run it fails
   unless every s stack is empty, as `runNat` already required. A forward
   run from the initial token never leaves anything in s, so no test can
   fail on this short of a broken network. It is a check, not a fix of a
   wrong answer.
6. **The answer→question jump** of 1995 §5: `linsyst run --jump` and
   `-DJUMP` (`docs/jump.md`). It does not reproduce the §5 table either.
   With the shared question, `ack 3 3` takes 21,692 jumps instead of
   227,640M, and `two4` takes 56.1M instead of 112.2M. The paper's 4.7M and
   92M lie between the two machines.
7. **Known-base is the default** (December 2026, after the FPR2 report,
   which used the tag `fpr2-2026` and the old default). `--no-known-base`
   gives the old network. The QuickCheck and example configurations are now
   the default (with known-base), `--troot`, `--tfree`, `--no-known-base`
   and `--share`. Only the Church programs change: jumps are the same, the
   peak token and the largest s stack fall (`docs/known-base-default.md`).

Not changed:

- One stack per t node remains the default (§4.1). It is the only
  configuration that passes every test.
- t still moves a bare count (§3.6).
- The C still does not check preconditions that determinism guarantees
  (§3.2).
- No β-reduction of the network, and no unspecified "little
  improvements" (§6.4).
