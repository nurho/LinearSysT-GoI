# Codebase review (Phase B)

A map of the repository and an assessment, written on 19 Dec 2026 against
`main` at 4b4d08c. No code was changed for it. Words: a **jump** is one
move of the token along an edge; a **leap** is the answer-to-question
shortcut; **the reversible machine** is Mackie 2017's machine and **the
leaping machine** is the one with leaps (`--jump`, `runJump`, `-DJUMP` in
the code).

Section 5 is the list of proposed refactors to choose from. Section 4 is a
decision that comes before Phase C.

---

## 1. Map of the repository

### 1.1 The pipeline

```
examples/*.lst
   │  Parser.parseProgram   (megaparsec; inlines the closed definitions)
   ▼
 Term (Syntax)
   │  Check.checkProgram    (linearity, then type inference; must be N)
   ├──────────────► Eval.evalNat          reference evaluator, the oracle
   ├──────────────► CNaive.emitNaive      term → C the ordinary way (baseline)
   │  Net.compileOpts       (Options: t-node placement, per-iterator, known-base)
   ▼
 Net  (nodes + symmetric wire map; node 0 is the root)
   ├─► Machine.runNatWith / runBackwardWith / traceRunWith   the reversible machine
   ├─► Machine.runJump                                       the leaping machine
   ├─► Machine.answerJourneys     the reversible run, counting what leaps would skip
   └─► CGen.emitC                 one C block per (node, arrival port), joined by goto;
                                  -D flags choose S rules, leaps, counters, statistics
```

`app/Main.hs` wires these to the `linsyst` commands. `test/Spec.hs` checks
each arrow against the others. The C goes into `bench/`, where it is
compiled and measured on the Mac and the Pi.

### 1.2 Haskell modules (`src/`, 1,960 lines)

| module | lines | role | paper | main types and functions | used by |
|---|---|---|---|---|---|
| `Syntax` | 83 | terms, free variables, closed substitution, pretty printer | Mackie 2017 §2 | `Term`, `freeVars`, `occurrences`, `substClosed`, `pretty` | everything |
| `Parser` | 179 | concrete syntax; a program is closed definitions plus a main term, and the definitions are copied in | (none) | `parseProgram`, `parseTerm` (unused) | Main, tests |
| `Check` | 167 | linearity (each bound variable used exactly once) and type inference by unification (N, ⊸, ⊗) | Fig. 1 | `checkLinear`, `inferType`, `checkProgram`, `Type` | Main, tests |
| `Eval` | 57 | call-by-value evaluator from the reduction rules: the test oracle | Def. 1 | `evalNat`, `eval` | Main, tests |
| `Net` | 277 | networks and the translation T(·); t-node placement; known-base `KTagK` | §3 pp. 7–9 (recursor p. 8), §5 p. 11 (known base) | `Kind`, `Net`, `Options`, `Placement`, `compileOpts`, `target`, `prettyNet` | Machine, CGen, Main, tests |
| `Machine` | 396 | the token (m, i, s, d); the node rules; forward, backward and traced runs; statistics; the leaping machine and its journey accounting | Def. 2 pp. 4–5, nodes pp. 5–7, §5 (shared question); Mackie 1995 §5 and the 1994 thesis §6.4.3 (leaps) | `Token`, `step`, `measure`, `Stats`, `runNatWith`, `runBackwardWith`, `traceRunWith`, `runJump`, `JStats`, `answerJourneys` | Main, tests |
| `CGen` | 537 | network → C: blocks per (node, port) (90 lines) and a C runtime held as a Haskell list of strings (330 lines: stacks, macros, `-DJUMP` arenas and records, statistics, `main`) | §5 p. 10 | `emitC` | Main, tests |
| `CNaive` | 264 | the "ordinary compiler" baseline: flat closures, C calls, recursive `iter`, bump allocator | (none) | `emitNaive`, `emitNaiveBatch` | Main, tests |

### 1.3 The command line (`app/Main.hs`, 155 lines)

`check`, `eval`, `run`, `run --jump`, `back`, `trace`, `net`, `c`, `cnaive`.
Network options (`--tpaper` default, `--troot`, `--tfree`, `--per-iterator`,
`--no-known-base`, and `--known-base`, which is accepted and does nothing)
affect every command that builds a network. `--share` affects
`run`/`back`/`trace`. `--jump` affects only `run`. Fuel is fixed at 2×10⁸
jumps.

### 1.4 Tests (`test/Spec.hs`, 756 lines; `cabal test`, about 3 min with `nice -j2`)

| section | what it checks |
|---|---|
| 1 | the two traces of Mackie 2017 §3, step by step |
| 2 | 11 example programs: checker, evaluator, reversible machine and backward run, under 5 configurations (default, `--troot`, `--tfree`, `--no-known-base`, `--share`) |
| 2c | the leaping machine on the same programs and configurations: its result, and that its jumps = reversible jumps − journey jumps + journeys |
| 2b | the paper's networks have the t nodes the paper draws; per-iterator stacks get stuck where expected |
| 3 | programs the checker must reject |
| 5 | C `-DMEMSTATS` peaks = Haskell peaks (default network only) |
| 5b | C `-DWRITESTATS -DSTACKSPLIT` write counts, and C `-DSHARE_SUCC -DCOUNT` jumps/max m/max d = Haskell (first 4 configurations) |
| 5c | C `-DJUMP` = Haskell `runJump`: result, jumps, leaps, peak records, m, d, token (first 4 configurations × with and without `-DSHARE_SUCC`) |
| 6 | the naive C agrees with the evaluator on `examples/`, the example list and about 600 random programs |
| QuickCheck | 16 properties × 1,000 cases: the generator is well typed; for each of the 5 configurations, machine = evaluator, every run reverses, and the leaping machine agrees |

### 1.5 Other folders

- `examples/`: 27 programs. The Church towers (`church16` … `church24`,
  `churcheta16` … `22`) and `ack3-3` are too big for the Haskell machine on
  the Mac. Only their C is generated there.
- `docs/`: `faithfulness.md` (the audit against Mackie 2017), `jump.md` (the
  leaping machine), `known-base-default.md` (old against new default),
  `methodology.md` (how bench/lang measures), `notes-phase1.md` (open
  questions), `handover.md`, and this file.
- **Visualiser export:** not on `main`. `src/Export.hs`,
  `linsyst export-net`, `linsyst trace --json`, `test/ExportSpec.hs` and
  `vis/` are on the paused `visualiser` branch (see section 4).

### 1.6 `bench/`: what is current and what is historical

| path | status | what it is |
|---|---|---|
| `bench/lang/` | **current** | the cross-language harness used for FPR2 and every Pi run since 12 Dec: `run.py` (1,623 lines; experiments A/B, memory, steady, sweep), `check.py`/`check.sh`, `versions.py` (how each version is built and run), `summarise.py` (statistics and `RESULTS.md` from `RESULTS-TEMPLATE.md`), `blockrun.c`, `setup-pi.sh`, `fpr.sh` (the Pi stages), `calibration.json`, sources in `c/ haskell/ java/ python/ rust/` |
| `bench/lang/goi/`, `goi-nokb/` | **current**, generated | GoI C from `goi/gen.sh`, default network and `--no-known-base`; spot checks match today's `linsyst` byte for byte |
| `bench/lang/NOTES-phase2.md`, `NOTES-phase3.md` | current | decision records for the harness spec; not linked from anywhere |
| `bench/lang/fpr-*.log` | historical | 9 logs of `fpr.sh` stages from 12–17 Dec. They sit at the top of `bench/lang/` because `fpr.sh` writes `LOG=bench/lang/fpr-…log` and its push step runs `git add bench/lang/fpr-*.log` |
| `bench/lang/__pycache__/run.cpython-310.pyc` | **junk** | tracked by accident (committed with the Pi results); no `.gitignore` rule covers it |
| `bench/pi-memory/rails.py` | **current dependency** | `run.py` imports it (`sys.path.insert(… "pi-memory")`) to read the power rails |
| `bench/pi-memory/` (everything else) | historical | the 29–30 Nov store-vs-recompute and conventional-Ackermann experiments → `results-2026-11-29/30-pi-memory` |
| `bench/mac/` | historical | the 29 Nov Mac study (stack split, writes) → `bench/mac/RESULTS.md`. The C in `goi/` and `goi-root/` is a snapshot from the generator of that time (it has no `-DJUMP`): running `stack-split.sh` or `writes.sh` again would overwrite these tracked files with today's output |
| `bench/run-all.sh`, `energy.py`, `memory.sh`, `perf.sh`, `gen.sh`, `lib.sh`, `workloads/` | historical | the first harness (24 Nov) → `results-2026-11-24-*`, and the README's "Memory" section |
| `bench/goi/` | historical, but current output | `gen.sh` output with `--tfree`. All 18 files match today's `linsyst --tfree c` byte for byte, so they were regenerated after `-DJUMP` was added. With the default `--tpaper` the 7 `churcheta` files would differ |
| `bench/naive/` | historical snapshot | older than `-DALLOCSTATS`: today's `cnaive` differs |
| `bench/conventional/` | partly current | `ack.c` is `#include`d by `pi-memory/ackstack.c`; `twoN.c`/`memstats.h` serve the first harness |
| `bench/haskell/Church.hs` | historical | the GHC baseline of the first harness |
| `bench/results-2026-11-*` | historical | from the first harness and pi-memory; includes the 34 Pi binaries kept on purpose |
| `bench/results-2026-12-*` | current | from bench/lang. The 18–19 Dec runs (`c-big`, `probe`, `goi17`) were started with `run.py` directly; the `fpr.sh` stages `expc2`, `expc3` and `kbrerun` have no results folder committed |

---

## 2. Assessment

### 2.1 Dead code and unused options

- **Unused exports:** `Parser.parseTerm`, `Net.compileWith`,
  `Machine.run`, `runWith`, `runBackward` (only their `…With` forms and
  `runNat`/`traceRun` are used), `Eval.eval` (used only inside `Eval`).
  They cost little; check the `visualiser` branch before removing any.
- **`emptyStats`** starts `stJumps` at −1 so that sampling the first token
  brings it to 0. It works, but it is a trick nobody would guess.
- **`--known-base`** is accepted and does nothing (kept for old command
  lines). **`--tpaper`** is the default, so it is never needed.
- **Every C `-D` flag is used** by some script or test. `-DREPEAT` and
  `-DSCAP_WORDS` are used only by the historical harness; `-DCOUNT` only
  by tests and `bench/mac`.
- **Junk:** `bench/lang/__pycache__/run.cpython-310.pyc`.

### 2.2 Duplicated logic

- **The node rules live in three places:** `Machine.step` (the
  reference), `CGen.block` (the C, written separately), and
  `Spec.stepWrites` (the write accounting, which repeats the rules' case
  analysis). The leaping machine's question and answer points live in
  `Machine.asks`/`produces`/`arrives` and again in where `CGen` puts
  `ASK`/`ANSWER`.
- **Four run loops in `Machine`:** `runFrom`, `traceRunWith`, `runJump`
  and `answerJourneys` each walk the network with their own fuel counting,
  root test and error handling. The `visualiser` branch has already
  replaced them with one stream of steps (`walk`) and folds over it
  (section 4).
- **The token-size formula** (m bits + 64 × words, a pair 2 words) is
  written in `measure`, in `runJump`'s `sample`, in `Spec`, and twice in
  the C runtime (`mem_sample` for each machine).
- **`app/Main.hs`:** `go` and `goJump` both parse, check and compile.
  `go` also runs `checkLinear` and `inferType` and then, through
  `needNat`, `checkProgram`, which runs both again.
- **`test/Spec.hs`:** four copies of "write C, compile, run, parse stderr,
  delete" (`cMemStats`, `cWriteStats`, `cJump`, `runNaiveBatchWith`), and
  `cMemStats` has its own copy of `haveCC`.

### 2.3 Stale documentation

- **README "Build and test":** "3000 QuickCheck cases". There are now 16
  properties of 1,000 cases each.
- **README options table and `linsyst` usage:** "`--per-iterator` …
  breaks `two two`". With known-base on by default it no longer does. It
  breaks without known-base, or when a count is computed (section 2b of
  the tests checks both).
- **README "Memory" section:** its tables and conclusions were measured on
  the networks of late November (before known-base was the default). The
  `two4` and Church rows (65,577 s-words; 1–64 MB tokens) and the
  conclusion "the GoI token is the largest thing here" describe
  `--no-known-base`. With today's default the token is 377 bytes
  (`docs/known-base-default.md`). The Ackermann rows still hold.
- **README "Structure":** does not mention the leaping machine or list the
  `docs/` files. The "older harness" paragraph does not say it is
  historical.
- **`docs/faithfulness.md`:** §4.1 still says in the present tense that
  `compile` uses `TFree` and that root placement is not the default; §6.5
  says "on the default (`TFree`) networks". §8 and §9 do give the current
  state. All 28 line-number links (`Machine.hs#L82-L89` and so on) point
  at the wrong lines now: the rules of `step` are at lines 104–191.
- **`bench/mac/RESULTS.md`:** "free … which is the default". That was true
  on 29 Nov.
- **Terminology:** `docs/jump.md`, the comments in `Machine`, `CGen` and
  `Main`, and the CLI output say "jump" both for a move along an edge and
  for the leap ("answer jumps", "the jump machine"). Phase C fixes the
  comments and docs. The CLI output and code names stay as they are.

### 2.4 Long modules, mixed concerns, unclear names

- **`Machine` (396 lines)** holds four things: the token and its rules,
  the run drivers and statistics, the trace, and the leaping machine with
  its journey accounting. The rules are the part a reader needs first, and
  they are buried in the middle.
- **`CGen` (537 lines)** is mostly a C file written as a Haskell list of
  strings, with escaped quotes and a large `#ifdef` matrix (`JUMP` ×
  `SHARE_SUCC` × `COUNT` × `MEMSTATS` × `STACKSPLIT` × `WRITESTATS` ×
  `STEADY`). It is hard to read, and hard to edit without changing a byte
  by accident.
- **`test/Spec.hs` (756 lines)** mixes a small test framework, the
  examples, the program generator and the C harnesses.
- **`bench/lang/run.py` (1,623 lines)** is long, but it is the measuring
  instrument behind published results. Leave it alone except for comments.
- **Unclear names:**
  - Haskell: `KTagK` (a t node with a known base), `KIterI`, `KCnt`/`KCnt'`
    (c and c′), `B`/`bNext`/`bNet` (the builder state), `Config` (which S
    rules) against `Options` (which network); in `answerJourneys`: `rs`,
    `t`, `nj`, `sj`, `tp`.
  - C: `ITA`/`ITB` (the two counters on top of i), `IOWN`/`SOWN`
    (copy-on-write before an in-place update), `JFREE`, `mk`, `ap`, `AH`,
    `NAR`, `WIU`/`WDU`.
  - Renaming a `Kind` constructor changes what `linsyst net` and
    `linsyst trace` print, because they `show` the kind. Renaming a C macro
    changes the generated C. Neither is a semantic change, but both break
    the byte-identity checks.

### 2.5 Where the Haskell machine and the C could drift apart

The C is a second, independent implementation of the rules. The tests
compare the two only on the 11 programs of the example list.

1. **The C checks fewer preconditions.** On a correct network these cannot
   fail (Lemma 1, determinism), so results agree. But a bug in a network
   or a rule would make the Haskell machine stop while the C runs on.
   - S, argument side: s₂ and s₁* do not check that the entry under the
     top of d is ∗. s₂* does not check n > 0, in either set of S rules.
   - I from the counter, c's z, c′'s z′ and the known-base t node do not
     check that the top of i is a bare count. The known-base t node does
     not check that the count is its literal.
   - `DPOP`, `DTOP` and `IDROP` have no underflow check.
   `docs/faithfulness.md` §3.2 records this as a choice.
2. **Numbers:** Haskell uses `Integer`, the C `long long`, with −1 as the
   sentinel both for ∗ (`Q`) and for "bare count" (`NOPAIR`). Overflow
   past 2⁶³ is not detected. This is not reachable with today's inputs.
3. **The statistics mean different things under the same names.** The C's
   `-DCOUNT` jump count includes the first edge from the root (Haskell + 1,
   as the tests allow for). The C's `max i` is the height of i alone, but
   the Haskell `stMaxI` ("max i" in `linsyst run`) is i plus every s stack
   (`-DSTACKSPLIT`'s `peak_is_entries` is the C twin).
4. **The root is node 0.** `CGen.label (0, _) = "done"` assumes this.
   `Machine` instead tests whether the kind is `KRoot`. `Net.compileOpts`
   happens to satisfy both.
5. **The leap's records:** Haskell records hold the lists themselves
   (shared by the runtime). The C holds pointers into persistent stacks in
   arenas, with copy-on-write marks. Counts are compared by the tests
   (jumps, leaps, records, m, d, token). Arena bytes have no Haskell twin,
   and `-DJUMP -DWRITESTATS` (`jumpwrites`) is not tested.
6. **Comments inside the emitted strings are part of the C.** In Phase C,
   comments about the C blocks must be Haskell comments next to
   `CGen.block`, not text in the strings, or the generated C changes.

### 2.6 Test coverage gaps

- **No fixed numbers.** Nothing pins today's jump counts, final tokens or
  traces. If a refactor changed a rule in both machines the same way (or
  changed only the step counting), the results would still agree with the
  evaluator and with each other, and every test would pass. Only the
  manual semantic check in `handover.md` would catch it, and it is not
  scripted.
- **The GoI C is tested on 11 programs only**: not on `examples/*.lst`,
  and not on random programs (the naive C is tested on about 600).
- **Configurations not covered in C:** `--per-iterator` is not tested
  anywhere in C. `cMemStats` uses only the default network.
  `-DSHARE_SUCC` is tested only together with `-DCOUNT`.
- **C flags never tested:** `-DSTEADY`, `-DREPEAT`, `-DSCAP_WORDS`, the
  overflow messages (`-DMMAX` … `-DRMAX`, `-DARENA`), and
  `-DJUMP -DWRITESTATS`.
- **Committed generated C:** nothing checks that `bench/lang/goi/`,
  `goi-nokb/` and `bench/goi/` are what today's `linsyst` writes (it is
  part of the manual check).
- **Parser:** no `pretty` → `parse` round trip (the generator builds terms
  directly), and no tests of precedence (`S x y`, the atoms of `iter`),
  block comments, or the Unicode forms `λ ⟨ ⟩`.
- **CLI:** untested. Two small bugs found while reading (section 5, R15):
  `linsyst c FILE --typo` writes the C to a file called `--typo`, and
  options a command ignores (`--jump` on `trace`, `--troot` together with
  `--tfree`) are dropped without a word.
- **`trace`** stops without a message when the token gets stuck
  (`traceRunWith` returns the trace so far).
- **Theorem 2** (a reduction leaves the initial and final tokens
  unchanged) is not tested directly (already in `notes-phase1.md`).

---

## 3. Making the bench harness's status clear

Recommendation: **label the folders; don't move them.**

- Moving the historical harness (to, say, `bench/legacy/`) would break the
  relative paths in its scripts (`cd "$(dirname "$0")"`, `../examples`),
  the paths quoted in committed results and in the FPR2 report (tag
  `fpr2-2026`), and `run.py`'s import of `pi-memory/rails.py`.
- Instead:
  1. add `bench/README.md`: one table like section 1.6, saying for each
     folder whether it is current or historical, which results folders it
     produced, and which docs describe them;
  2. put a two-line status banner at the top of the historical entry points
     (`bench/mac/RESULTS.md`, `bench/pi-memory/README.md`, `run-all.sh`,
     `memory.sh`, `perf.sh`, `gen.sh`): "Historical (last used 29 Nov 2026);
     superseded by bench/lang. Kept to reproduce results-2026-11-…";
  3. note in `bench/mac/` that its scripts overwrite the committed
     snapshots in `goi/` and `goi-root/`;
  4. move the `fpr-*.log` files to `bench/lang/logs/` with `git mv`, and
     change `fpr.sh` to write and `git add` there (two lines). The Pi needs
     a `git pull` before its next stage;
  5. remove the tracked `.pyc` and ignore `__pycache__/`.
- If `bench/pi-memory/` is ever moved, `rails.py` must stay reachable from
  `run.py` (for example in `bench/lang/`).

---

## 4. A decision before Phase C: the `visualiser` branch

`main` has not changed any code since `visualiser` branched off (d5f52d2).
The branch's four code commits are:

- 45d75cf: `Machine.stepRule`, the one definition of the rules, which also
  returns the **paper's name** of the rule that fired (n, s₁, s₂, l, r, i₁,
  i₂, z, s, z′, s′, t_j and their inverses; §5 ones marked) and a one-line
  description of each. `walk` and `walkJump` are the two machines as
  streams of steps, and `runFrom`/`runJump` are folds over them. Its commit
  message reports a check of 633 cases and 280 C files with nothing changed.
- b3b6b97: `Net.compileInfo` (where each node came from); `compileOpts` is
  unchanged.
- 086e580, 6465549: `Export.hs`, the JSON commands, and their tests.

This overlaps with Phase C: the rule names and descriptions are what
Phase C asks to add as comments, and `walk` removes the four run loops
(R8). Doing Phase C on `main`'s `Machine.hs` and `Net.hs` as they are would
conflict with the branch line by line.

Options:

- **A (recommended):** bring 45d75cf (and b3b6b97 if wanted) onto `main`
  first, re-checked with the semantic-check script (R1), then do Phase C on
  top. The visualiser itself (`Export`, `vis/`) stays on its branch.
- **B:** do Phase C on `main` as it is, and resolve the conflicts when the
  branch is merged.
- **C:** leave `Machine.hs` and `Net.hs` out of Phase C until the
  visualiser is resumed.

`handover.md` says not to merge `visualiser`; option A takes code from it
but does not merge it. This is your call.

---

## 5. Proposed refactors, in priority order

Effort: S (an hour or two), M (half a day), L (a day or more). "No semantic
change" means the results, final tokens, jump counts, trace hashes and
generated C stay identical. Where something stays semantically the same but
changes output text, it says so.

| # | proposal | kind | effort | risk |
|---|---|---|---|---|
| **R1** | **Script the semantic check** (`scripts/semcheck.sh` and a small helper). It builds a baseline in a scratch worktree, compares `run`, `run --jump`, the answer journeys, a full-trace hash and `back` for every small example under all 7 option sets, byte-compares `linsyst c`/`cnaive` for every example and bench program (generated only, never run), regenerates `bench/lang/goi*` and `bench/goi` into a temp folder and diffs them. Runs in a few minutes on the Mac. Makes every later phase's check repeatable | no semantic change (tooling) | M | low |
| **R2** | **Golden-number tests:** pin the reversible and leaping jump counts, final tokens and a trace hash for about 10 small programs under each configuration, in `cabal test` | no semantic change (tests only) | S | low |
| R3 | The `visualiser` decision (section 4); if A, bring over 45d75cf/b3b6b97 and check with R1 | no semantic change (as checked on 18 Dec) | S–M | low–medium |
| R4 | Remove the tracked `.pyc`; ignore `__pycache__/` | no semantic change | S | none |
| R5 | `bench/README.md` and status banners (section 3, items 1–3) | no semantic change (docs) | S | none |
| R6 | `fpr-*.log` → `bench/lang/logs/`, and two path changes in `fpr.sh` | no semantic change to the machines; changes the Pi workflow | S | low |
| R7 | Fix the stale docs (section 2.3): README test count, `--per-iterator` text (README and the usage message), a "measured on the November network" note on the README's Memory section, README structure table; `faithfulness.md` §4.1 and §6.5; replace its 28 line-number links with function and rule names, which don't go out of date | no semantic change (docs; the usage message's text changes) | S–M | none |
| R8 | `Machine`: one run driver (from R3 option A, or done here), then split into `Machine` (token and rules), `Machine.Run` (drivers, statistics, trace) and `Machine.Leap` (records, `runJump`, `asks`/`produces`/`arrives`, `answerJourneys`) | no semantic change | M | low–medium (fuel and last-step edge cases; R1 catches them) |
| R9 | `CGen`: move the C runtime text, verbatim, into its own module (`CGen.Runtime`), so `CGen` itself is the 100 lines of blocks. Keeping it in Haskell avoids a new dependency (embedding a `.h` file needs Template Haskell) | no semantic change (C byte-identical) | S | low |
| R10 | One shared token-size helper (`words`, peak bits) for `measure`, `runJump` and the tests | no semantic change | S | low |
| R11 | `Main`: one parse–check–compile pipeline; options parsed into a record; drop the double check in `go`. Output byte-identical | no semantic change | S | low |
| R12 | Split `test/Spec.hs` into the generator (`test/Gen.hs`), a C harness (`test/CHarness.hs`, one compile-and-run helper, one `haveCC`) and the tests. The same tests, the same cases | no semantic change (tests) | M | low |
| R13 | Clearer internal Haskell names that are never printed (`B` → `BuildState`, the `answerJourneys` variables, the `emptyStats` trick explained or replaced). **Not** the `Kind` constructors or C macros, unless you accept changed `net`/`trace` text or changed C (then it belongs in Phase D's opt-in work, or needs a separate pretty-printer first) | no semantic change | S | low |
| R14 | Remove unused exports (`parseTerm`, `compileWith`, `run`, `runWith`, `runBackward`) after checking the `visualiser` branch | no semantic change | S | low |
| R15 | CLI: reject unknown `--` options (today `c FILE --typo` writes a file called `--typo`); warn when an option is ignored (`--jump` other than with `run`, `--share` with `c`/`net`); reject `--troot` with `--tfree`; add `--fuel N` | **changes behaviour** (CLI only; machines and C unchanged) | S | low |
| R16 | `trace` prints why it stopped when the token gets stuck | **changes behaviour** (only the output on failure) | S | low |
| R17 | `-DCHECKED` in the generated C: the preconditions the Haskell machine checks (section 2.5, item 1), off by default | **changes the generated C** (new `#ifdef` text; the default build behaves the same) | M | low |
| R18 | GoI C on random programs in the tests: about 50–100 generated programs, each compiled at `-O0`, with and without `-DJUMP`, compared with the Haskell machines; also `--per-iterator` with known-base, and `-DJUMP -DWRITESTATS`. Kept small so `cabal test` stays a few minutes | no semantic change (tests) | M | low |
| R19 | The C and Haskell statistics names (section 2.5, item 3): document them in Phase C rather than rename, since scripts parse these lines | docs only (renaming would change output) | S | none |
| R20 | The Haskell `measure` recomputes every stack's length at every jump (O(token size) per jump); make it incremental | no semantic change, but the statistics must stay identical | M | medium |

**Suggested first batch:** R1, R2, R4, R5, R7, then the section 4
decision. Then, for Phase C, R8 (or R3-A), R9, R10, R11 and R13 make the
modules easier to read before the comments go in. R12 and R18 are worth
doing when the tests are next touched. R15–R17 change behaviour and are
listed only so you can decide.
