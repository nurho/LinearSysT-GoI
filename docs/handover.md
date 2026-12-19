# Handover: state of the repository on 19 Dec 2026

For a new Claude Code session starting in `~/src/LinearSysT-GoI`. The
previous sessions worked in a copy inside OneDrive, which has now been
replaced by this fresh clone. The OneDrive copy is left for the owner to
delete; don't use it.

## Ground rules (from the owner; apply to all work)

- **Keep the Mac cool.** The Mac froze on 18 Dec under sustained load.
  - No long-running programs: use small examples and capped runs, nothing
    over a few minutes.
  - Run builds and tests with `nice`, and with `-j2` for cabal.
  - Kill every background process you start before you stop.
  - Large inputs (ack 3 12 and above, church17 and above) are for the Pi,
    not the Mac.
- **The faithful machine is the reference, and its semantics must not
  change.** At the end of every phase that touches code, check from
  scratch that:
  - `cabal test` passes;
  - results, final tokens, jump counts (reversible and `--jump`) and
    full-trace hashes are identical for all small examples under every
    configuration;
  - the generated C is byte-identical for every example and bench program,
    unless a phase says otherwise.

  See "How the semantic checks were done" below.
- **Small commits with clear messages.** End commit messages with
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- **Never force-push `main`.**
- **Stop at the end of each phase** with a summary, and wait for approval.
- **Leave alone** the tag `fpr2-2026` (the FPR2 report's release) and the
  committed results folders (`bench/results-*`).

## Branches

- **`main`** (d54f20b): the language, the machines, the C backends, the
  bench harness and its results. The latest commits are Pi results
  (goi17, ack 3 17) and `.gitignore: .DS_Store`. Known-base is the default
  (`docs/known-base-default.md`).
- **`visualiser`** (95b5e67): paused, everything committed and pushed.
  - It holds the interactive GUI for the token machine (`vis/`), the JSON
    export in Haskell (`src/Export.hs`, `linsyst export-net`,
    `linsyst trace --json`), and its tests.
  - It is based on an older main (d5f52d2) and has not been merged; don't
    merge it.
  - `vis/dist/linsyst-vis.html` is the single-file page for a talk on
    12 Jan 2027, and is committed on purpose.
  - See `docs/visualiser-design.md` and `vis/README.md` on that branch.
  - The extras (breakpoints polish, live typing, recording) and its
    Phase 3 (a README section on running it, and a step-by-step check
    against the paper's §3 traces) are still to do. Don't start them
    without approval.
- **Tags:** `fpr2-2026` only. There are no stashes.

## What Phase A (git cleanup) did and found

- **The cause of "couldn't set refs/remotes/origin/main".** The repo lived
  in OneDrive, and two things combined:
  - OneDrive's "free up space" turned files into cloud-only placeholders
    ("dataless"): 21 inside `.git` (reflogs, a pack's `.rev` file, hooks)
    and 971 in the working tree. It did it again to a reflog minutes after
    git rewrote it.
  - The VS Code user settings have `"git.autofetch": true`, so the editor
    fetched in the background alongside manual fetches. The reflog showed
    the same update written twice, 3 seconds apart.
  - Git updates a ref by renaming a `.lock` file into place, and that
    rename fails while OneDrive is syncing the file or another fetch holds
    the lock.
- **The fix.**
  - The repo was cloned fresh from GitHub to `~/src/LinearSysT-GoI`, with
    all branches and the tag.
  - Auto-fetch is off for this folder: `.vscode/settings.json` has
    `"git.autofetch": false`. The file is not committed; it is excluded
    locally in `.git/info/exclude`, together with `vis/node_modules/` and
    `vis/dist/index.html` and `vis/dist/assets/`, so they don't show as
    untracked on `main`, which has no `vis/.gitignore`.
- **Branch cleanup.** `known-base-default`, fully merged, was deleted
  locally and on GitHub. Local `main` was fast-forwarded to origin/main.
- **Ignored data copied from the old copy** (the builds were left behind):
  - `bench/results-2026-11-29-pi-memory-quick/`: 19 files, the whole
    folder;
  - text outputs only from `bench/out/` (memory.csv, memory-run.log,
    hs/s.txt) and from `bench/mac/out/` (41 `.err` and `.txt` files).
- **Checked in the new clone:**
  - `cabal build` works, and `cabal test` passes on `main` (2 min 46 s
    with `nice -j2`).
  - On `visualiser`: `npm ci`, `npm test` (42 of 42) and `npm run build`
    work. The rebuilt page is byte-identical to the committed one, and
    `vis/gen-examples.sh` reproduces the committed data exactly.
  - `cabal test` was not re-run on `visualiser`; it passed there before
    the move.
- **Tracked files.**
  - 34 compiled Pi binaries (2.4 MB) in the results folders of 24–30 Nov
    are kept on purpose, as the exact programs measured.
  - 9 run logs `bench/lang/fpr-*.log` sit at the top of `bench/lang/`.
    Where they should live is a question for Phase B.

## The phases still to do

The owner's spec, in short. Stop after each phase.

- **Phase B: codebase assessment (report only, no changes).** Write
  `docs/codebase-review.md`.
  - A map of the repository: what each module, script and folder is for,
    and how they fit together (parser, type and linearity checks, network
    compilation, machines, C backends, bench harness, visualiser export).
  - An assessment:
    - dead code, duplicated logic, unused options or scripts, stale docs;
    - modules that are too long or mix concerns, and unclear names;
    - where the Haskell machine and the C backend could drift apart;
    - test coverage gaps;
    - the bench harness: what is still used and what is historical
      (bench/mac, bench/pi-memory, old results), and how to make that
      clear.
  - A prioritised list of proposed refactors, each marked "no semantic
    change" or "changes behaviour", with effort and risk.
  - Then stop; the owner chooses what to do.
- **Phase C: readability pass (no semantic change),** only for the modules
  the owner approves from Phase B.
  - A header comment per module: its role, the paper section it
    implements (Mackie 2017 section and page; Mackie 1995/1994 for the
    leap), and its main types and functions.
  - A comment on every node rule saying which rule of the paper it is and
    what it does to (m, i, s, d), in plain words.
  - Clearer names where they are cryptic. Keep the exported CLI options
    and JSON fields stable.
  - Explanations of the non-obvious parts:
    - t-node placement (`--tpaper`, `--tfree`, `--troot`);
    - per-t-node stacks against `--per-iterator`;
    - known-base (KTagK);
    - the shared question at S;
    - the leap's records and arena;
    - the C backend's block layout.
  - A short "how to read this codebase" section in the README, with a
    reading order.
  - Only refactors marked "no semantic change" and approved. Re-run the
    semantic checks from scratch.
- **Phase D: performance options.** The default machine and its C must
  stay exactly as they are.
  1. **Profile first.** Use the current C backend and the leaping machine
     (`-DJUMP`), with short runs on the Mac: ack 3 10 or 3 11, church16;
     the owner named ack 3 12 for the build. Use Instruments/`xctrace`.
     Break down the instructions per jump: stack loads and stores,
     branches and gotos, m bit operations, bounds checks, and the leap's
     record and arena work. Write `docs/performance.md`, then stop and
     report.
  2. **After approval, add opt-in code-generation options** (for example
     `linsyst c --opt=regs,fuse`), each tested to give the same results
     and jump counts as the default:
     - keep stack tops (top of d, m bits, current i entry) in locals or
       registers;
     - fuse runs of jumps whose next block is fixed into superblocks, and
       report jumps (for comparison with Mackie) separately from executed
       blocks;
     - cheaper leap bookkeeping (saving stack heights where the question
       path only pushes, instead of persistent stacks and copy-on-write),
       if results are unchanged;
     - lay out the stacks for locality.

     For each option, measure instructions per jump, run time and peak
     memory on ack 3 10–12 and church16 against the default, with short
     runs. Add bench/lang versions for the best combination (for example
     goi-jump-opt) so the Pi can measure energy later. Don't run Pi-sized
     inputs on the Mac.
  3. **Network-level `--simplify`**, off by default: compile-time
     β-reduction (Mackie 2017 Fig. 2), and removing identity wires or
     redundant multiplexer pairs. Report jump counts before and after,
     separately, since they change.
  4. **Do NOT implement answer caching** (call-by-need, Dynamic GoI
     Machine). The owner wants to discuss that design first.

  Stop with a summary.

## How the semantic checks were done

This is how it was done on 18 Dec, when the visualiser's refactor of
`Machine.step` had to change nothing:

1. Make a baseline: `git worktree add` the commit before the change (in
   the scratchpad, not in the repo), and build `linsyst` there.
2. For each small program (all `examples/`, ack 2 3, ack 3 2, ack 3 3,
   ack 2 24 with `--jump`, two4 and church16 with `--share`), and for
   every option set (default, `--share`, `--tpaper`, `--tfree`, `--troot`,
   `--per-iterator`, `--no-known-base`), compare the old and new output
   of:
   - `run` (result and jump count);
   - `--jump`;
   - the answer journeys;
   - a hash of the full trace;
   - the backward run.
3. Compare the generated C (`linsyst c`, with each option set) byte for
   byte for every example and bench program, including ack 3 12–17 and
   church17–22. Don't run those big programs; only generate their C.
4. Regenerate `bench/lang/goi/gen.sh` and check `git diff` is empty.
5. Run `cabal test`.
6. Remove the worktree afterwards.

The option names above are those `app/Main.hs` accepts on main (19 Dec);
`--known-base` is now the default.

## Where things are

- `README.md`: build, usage, the language, structure, decisions where the
  paper is incomplete, the comparison with the paper's table (§5),
  testing, and energy and memory.
- `docs/faithfulness.md`: how the implementation follows Mackie 2017.
- `docs/jump.md`: the leaping machine (`--jump`, Mackie 1995/1994).
- `docs/known-base-default.md`: known-base as the default, with old
  against new results.
- `docs/methodology.md`: the measurement method (Pi, energy).
- `docs/notes-phase1.md`: notes from early work.
- On `visualiser` only: `docs/visualiser-design.md` and `vis/README.md`.
- `bench/`:
  - `lang/` is the current cross-language harness (C, Haskell, Java, GoI);
  - `mac/` and `pi-memory/` are earlier harnesses;
  - `results-*` holds committed results, dated.

## Words

- **Jump:** one move of the token along an edge (Mackie's term); the step
  counter counts jumps.
- **Leap:** the answer-to-question shortcut of the leaping machine. Each
  leap counts as one jump.
- **The reversible machine** and **the leaping machine.** The code keeps
  `--jump` and `runJump`.
