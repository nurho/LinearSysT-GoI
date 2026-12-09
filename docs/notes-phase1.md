# Phase 1 notes: open points

Things the paper leaves open, or that could not be settled here. The
decisions taken are in `docs/faithfulness.md` and the README.

- **What the paper's i column counts.** "The maximum height of the
  iterator stacks" could be i alone, one stack of s, or all of them. Our
  i alone is 1–2. The fullest single s stack matches the paper in all four
  rows: for `two4` only with the §5 known-base optimisation, which
  suggests the table was measured with it.
- **The jump counts in the §5 table** (92M, 2.4M, 537M, 4.7M) cannot be
  reproduced: ours are 112M, 3.5M, 7,114M and 227,640M. Ask the author
  whether the table came from a jumping implementation or an optimised
  network. The jump machine (`docs/jump.md`) does not reproduce them
  either: it gives 56M, 5,076, 11,740 and 21,692. The paper's figures lie
  between the two machines; perhaps its implementation jumped at some
  nodes only.
- **The jump in C uses computed goto** (`&&label`, a GCC/Clang extension).
  Both compilers used here (Apple clang, Debian gcc) have it.
- **The C `-DJUMP` test covers the example list** under four network
  options with and without `-DSHARE_SUCC`, not random programs. The
  Haskell jump machine is tested on random programs, and the C is checked
  against it.
- **Per-iterator stacks.** The paper's s has one stack per iterator. That
  works on all of its examples only together with the known-base
  optimisation, and fails on a computed count (`two (λf x. iter (S 0) f
  x) (λy. S y) 0`). Ask whether the paper intends a different discipline.
- **t on a bare count.** Not defined in the paper; needed inside the base.
- **c′'s port labels.** The figure does not label them. Our port 1 is the
  step result and port 2 the base, so for c′ our ports 1 and 2 are the
  paper's l3 and l2.
- **Theorem 2** (each reduction leaves the initial and final token
  unchanged) is not tested directly.
- **No test catches the C's old final-token gap.** Every correct network
  leaves s empty, so catching it would take a deliberately broken
  network. The check is now there anyway.
