# Visualiser: design proposal (Phase 0)

The visualiser is an interactive view of the GoI token machine running a
linear System T program. It shows:

- the network as a diagram;
- the token moving along its edges;
- the token's state (m, i, s, d) at every step;
- forward and backward stepping;
- the reversible machine and the jump machine side by side.

It is meant for teaching, debugging and talks. Its first use is a 10-minute
talk on 12 January 2027.

**Accuracy rule.** The GUI never decides what the machine does. Every
token, rule, port and jump comes from the Haskell machine (`src/Net.hs`,
`src/Machine.hs`). The GUI only lays out, draws and replays what
`linsyst` exports.

## 1. What we are drawing

These facts come from the current code. They set the scale of the problem.

| program | nodes | reversible steps | jump steps (`--share`) |
|---|---|---|---|
| `(λx.Sx) 3` (§3, first trace) | 5 | 11 | 6 |
| `iter 2 (λx.Sx) 3` (§3, second trace) | 9 | 39 | 20 |
| `two two (λx.Sx) 0` | 25 | 493 | 247 |
| `ack 2 3` | 23 | 3,025 | 483 |
| `ack 3 2` | 23 | 3,500,789 | 5,075 |
| `two4` | 45 | 112,215,437 | 56,107,719 |

- **Networks are small:** tens of nodes. Layout quality matters more than
  layout speed, and SVG can draw every node and edge with no performance
  concern.
- **Traces range from 11 steps to 10⁸ steps.** A reversible run that is
  workable to watch needs at most a few hundred thousand steps. The jump
  machine stays small for longer, for example `ack 3 2` at 5,075 steps.
  So traces must be capped, and loaded so that jumping to any step is
  cheap.
- **Every step changes only the tops of the stacks,** except an answer
  jump, which restores m, i and s from a record. This makes a
  "pop these, push those" delta exact and reversible. Stepping backwards
  then needs no machine at all, only the delta read in reverse.
- **Four of the things the GUI needs are not exported, or not exported in
  usable form, today:**
  - which subterm each node came from (`Net` keeps only kinds and wires);
  - the name of the rule a step fires (`step` returns only the port and
    the token);
  - a step-by-step trace of the jump machine (`runJump` returns only the
    result and statistics);
  - JSON output of any kind.

  Phase 1 adds these on the Haskell side, as described in §5.

## 2. Options

### (a) Web front end reading JSON exported by `linsyst` (recommended)

TypeScript, drawing with SVG, laid out by ELK.js. `linsyst` exports the net
and the traces as JSON. For typing programs live, a small local server runs
`linsyst` on demand.

- **Port-level layout: good.**
  - ELK's layered algorithm supports fixed port sides and fixed port order
    (`portConstraints: FIXED_ORDER`).
  - Every port can be placed where its role says: the parent edge on top,
    the principal port where the paper puts it, and so on. Edges are
    routed orthogonally into the right port.
  - The iterator's loop (c → apply → c′ → c) is a cycle. ELK handles
    cycles by reversing back edges, but the result can look tangled, so
    hand-tuned layouts can be saved per example (§4.4).
  - ELK.js runs in the browser with no native install.
- **Smooth animation: good.**
  - `requestAnimationFrame` moves the token along the SVG path of each edge
    (`getPointAtLength`).
  - Only the current step's token, the fading trail of recent edges and
    the stack panels change between frames, so the cost does not depend
    on trace length.
- **Running on the Mac and offline in a browser: very good.**
  - The build can be a single self-contained HTML file with the examples'
    exports embedded (Vite with `vite-plugin-singlefile`).
  - That file opens from disk (`file://`) in Safari, Chrome or Firefox,
    offline, on any laptop, with nothing installed. For the talk, this is
    the safest option.
  - Live mode is `python3 vis/serve.py`. It uses only the Python standard
    library (3.9 is on this Mac) and calls `linsyst` to compile typed
    programs.
- **Maintainability alongside Haskell: good.**
  - The front end is about 2,000 lines of TypeScript with no machine logic,
    in its own folder, `vis/`.
  - The contract between the two sides is two versioned JSON formats (§5).
    Both are tested from the Haskell side and from the TypeScript side.
  - A change to the machine needs no GUI change, unless it adds a node kind.
- **Effort: moderate.** The one new language is TypeScript. Node 22 and npm
  are already on the Mac. npm is needed only to build, not to run the
  built file.
- **Still images and recordings: good.** The SVG can be saved directly, or
  rendered to PNG through a canvas. MP4 can be recorded in the browser
  with WebCodecs and the small `mp4-muxer` library, which works in Chrome
  and in recent Safari. A PNG frame sequence is the fallback.

**Graphviz/dot instead of ELK.** Graphviz also supports ports, through
record or HTML labels and compass points. But it is not installed (it
would be `brew install graphviz`), and in the browser it needs the
1.4 MB `@viz-js/viz` WebAssembly build. It gives less control over port
order than ELK, and routes splines rather than orthogonal edges. So the
proposal is ELK, with dot as a fallback if ELK's results are poor.

### (b) Haskell-native GUI

- **threepenny-gui** drives a browser page from a Haskell process over a
  websocket.
  - One language, and it can call `Machine` directly.
  - No port-aware layout exists in Haskell. The `graphviz` package only
    calls the `dot` binary, so we would write a layout engine or install
    Graphviz.
  - Animation either makes a server round trip per frame or needs
    hand-written JavaScript anyway.
  - The Haskell process must be running, so there is no single file to
    open offline. A talk depends on a working GHC build on the presenting
    machine.
- **monomer** is a native desktop GUI.
  - Animation is smooth, but it needs SDL2 and GLEW (Homebrew), and it
    offers no layout of graphs.
  - It does not run in a browser at all, which fails the talk requirement.
- **Judgement:** no better on accuracy than (a), because (a) also uses the
  Haskell machine for every step. Worse on layout, worse for running
  offline in a browser, and more effort.

### (c) Other approaches

- **Haskell compiled to WebAssembly, with the front end of (a).**
  - GHC's wasm backend (GHC 9.10 and later, through `ghc-wasm-meta`) could
    compile `Parser`, `Check`, `Net`, `Machine` and `Export` to WebAssembly.
    Their dependencies (megaparsec, containers, mtl, aeson) are pure
    Haskell.
  - The browser would then compile typed programs with the real Haskell
    machine, offline, with no server.
  - It needs a second GHC toolchain beside 9.4.8, and the build is new
    ground. So this is a later upgrade to (a), not a starting point. The
    JSON formats below would not change.
- **manim (Python).** Beautiful rendered animations for slides, but not
  interactive, and a separate drawing code path. Not needed if (a) can
  record MP4.
- **Observable or Jupyter notebooks.** Quick to start, but awkward to run
  offline for a talk, and a poor long-term home for the code.

### Comparison

| | (a) Web + JSON | (b) threepenny | (b) monomer | (c) wasm + (a) |
|---|---|---|---|---|
| Port-level layout | ELK, good | none built in | none built in | as (a) |
| Smooth animation | yes | needs JavaScript | yes | as (a) |
| Mac and offline browser | single HTML file | needs Haskell process | no browser | single file, live compile |
| Live typing of programs | local Python server | built in | built in | in browser |
| Maintainability | JSON contract, no logic | one language | one language | two GHC toolchains |
| Effort | moderate | high | high | (a) plus 2–4 days of risk |

## 3. Recommendation

Choose **(a)**: TypeScript, SVG and ELK.js, with no UI framework (§3.1),
built by Vite into one offline HTML file. Add live compilation through a
standard-library Python server that calls `linsyst`. Keep (c) as a
possible later upgrade.

### Work order, to have something solid for 12 January

1. **Phase 1, Haskell export and tests:** about 2 days.
2. **Phase 2, the GUI.** The diagram, the token, the stack panels, stepping
   and scrubbing, and the examples come first, then side-by-side mode.
   About 4–5 days.
3. **Phase 2 extras,** about 2 days:
   - breakpoints;
   - typing programs live;
   - recording;
   - hand-tuned layouts.
4. **Phase 3, checks and docs:** about 1 day.

If time is short before the talk, the single-file build with embedded
examples is a complete talk tool on its own. Live typing and recording can
follow.

### 3.1 Front-end stack

- **TypeScript, plain DOM and SVG, no UI framework.** The UI is six panels
  driven by one state object (the current step). A framework would add
  more concepts than it saves at this size.
- **elkjs** for layout.
- **Vite** to build. `vite-plugin-singlefile` produces the offline file.
- **vitest** for the front end's own tests, which replay deltas (§6).
- **mp4-muxer** for recording, added later in Phase 2.

Code lives in `vis/` (`package.json`, `src/`, `test/`). The example exports
are generated by `vis/gen-examples.sh` from `linsyst`.

### 3.2 Haskell side

- **A new library module, `Export`,** turns nets and traces into JSON
  using `aeson`.
  - aeson is the standard library for this, and the tests also need to
    decode the JSON.
  - The alternative is a hand-written encoder (about 100 lines) with no
    new dependency, but then the tests could not parse the output with a
    real parser.
- **`Net.compileInfo :: Options -> Term -> (Net, NodeInfo)`** gives each
  node's source path, constructor, iterator and port roles.
  - `build` records these as it goes.
  - The `Net` type is unchanged, so `CGen` and the tests are untouched.
- **`Machine.stepRule`** returns the rule's name with the step, for
  example `s₁`, `i₂*`, `z′` or `t_j*`.
  - `step` becomes `stepRule` without the name, so there is still exactly
    one copy of the rules.
- **`Machine.traceJump`** is the step-by-step form of `runJump`, built from
  the same `asks` and `produces`.
  - It also emits each record push and pop, and each answer jump.
  - `runJump` is then defined from `traceJump`, so the trace and the
    machine cannot drift apart.
- **Two new CLI commands.** `linsyst export-net` and `linsyst trace --json`
  accept the same `--tpaper`, `--troot`, `--tfree`, `--per-iterator`,
  `--no-known-base` and `--share` options as every other command.

## 4. Screens

### 4.1 Main view (one machine)

```
┌───────────────────────────────────────────────────────────────────────────┐
│ [ack 2 3        ▼] [Edit…]  --tpaper ▼  ☑ known-base  ☐ share            │
│ Machine: (●) reversible  ( ) jump  ( ) side by side   [SVG] [PNG] [● Rec] │
├──────────────────────────────────────────────┬────────────────────────────┤
│                                              │ step 1,204 / 3,025         │
│            ┌─root─┐                          │ rule  s′   at c′ (node 8)  │
│               │                              │ ──────────────────────     │
│              (@)       network diagram       │ m   │ L │ R │              │
│             ╱   ╲      zoom: wheel/pinch     │ i   │(0,2)│ 3 │          │
│          (@)    (3)    pan: drag             │ s₀  │ (1,0) │            │
│          ╱ ╲                                 │ d   │ ∗ │ 3 │ ∗ │        │
│       (λ)  (2)    ●→ token (blue = question, │ ──────────────────────     │
│        │           orange = answer)          │ records (jump machine)     │
│       [I]──[c]──[c′]   recent path fades     │  #2 → I.0  m=L i=…         │
│                                              │  #1 → root                 │
├──────────────────────────────────────────────┴────────────────────────────┤
│ source:  ack = \m n. (iter m (\g u. iter (S u) g 1) (\x. S x)) n;          │
│          ack 2 3        ← the current node's subterm is highlighted       │
├───────────────────────────────────────────────────────────────────────────┤
│ |◀  ◀  ▶❚❚  ▶  ▶|   speed ━━●━━ 30 steps/s   [next Q] [next A] [go to 1204] │
│ ══════════════════●═════════════════════  (ticks: answer jumps, breakpoints)│
└───────────────────────────────────────────────────────────────────────────┘
```

- **Legend.** A collapsible panel shows the node shapes:
  - root;
  - number *n*: a circle with *n*;
  - S: a small circle;
  - multiplexers: triangles labelled λ, @, ⟨,⟩ or let, from their source
    constructor;
  - I: a square;
  - c and c′: diamonds;
  - t_j: a small square with *j*, or *j*:*n* for a known-base node.

  Port labels follow the conventions in the `Net.hs` header, for example
  •, l and r on a multiplexer, and K, A and S on c. They can be hidden.
- **Breakpoints.** Click a node to toggle a breakpoint. Play then stops on
  arrival there.
- **Keys** for the talk:
  - space: play or pause;
  - ← and →: step;
  - shift with ← or →: next question or answer;
  - Home and End: first or last step;
  - `f`: full screen.

  A presentation theme gives large type and high contrast.

### 4.2 Side by side

```
┌──────────── reversible ─────────────┬────────────── jump ────────────────┐
│ diagram (same layout)               │ diagram (same layout)              │
│ step 1,204 / 3,025                  │ step 233 / 483                     │
│ m i s d panels                      │ m i s d panels + records           │
└─────────────────────────────────────┴────────────────────────────────────┘
  [linked ☑]  one scrub bar, shared controls
```

**When linked,** both panes follow one position in the computation.

- The Haskell side exports, for each jump step, the reversible step with
  the same token (§5.2, `rev`). A test checks that the tokens really are
  equal.
- While the jump machine makes an answer jump in one step, the reversible
  pane plays the walk back it skips.

This is the comparison the talk needs. Each pane shows its own step
counter.

### 4.3 Program input

- **Pick an example.** The menu includes:
  - `(λx.Sx) 3` and `iter 2 (λx.Sx) 3` (the paper's §3 traces);
  - `two two (λx.Sx) 0`;
  - `ack 2 3`;
  - `add`, `mult` and `pairs` from `examples/`.
- **Or open an editor and type a program.** This needs live mode.
  - Errors from `linsyst` are shown under the editor, kept apart by kind:
    parse errors with line and column, type errors, and linearity errors.
  - Type and linearity errors carry no position today, because `Term` has
    no source spans. The message names the variable or subterm.
- **In the offline single file,** typing is turned off with a note, and
  only the embedded examples are available.

### 4.4 Layout

- **ELK lays out each net when it loads.** Port sides come from roles
  exported by Haskell:
  - the parent port on top;
  - a λ's body and variable below;
  - an application's function (its principal port) below left and its
    argument below right;
  - and so on.
- **Nodes can be dragged.** "Save layout" writes `vis/layouts/NAME.json`,
  which is used in place of ELK's layout from then on. The edges are then
  drawn between the port anchors. This is for polishing talk figures.

### 4.5 Large traces

- `linsyst trace --json --max-steps N` stops after N steps (default
  200,000) and marks the trace `truncated`. The GUI shows a clear banner:
  "showing the first 200,000 of more steps; the machine was stopped,
  not finished".
- The trace is NDJSON: a header line, then one line per step, with a full
  snapshot every 1,000 steps. The GUI reads it in chunks and can start
  showing it before it has all arrived.
- Going to step k loads the nearest snapshot at or before k and applies at
  most 999 deltas.
- Drawing a frame does not depend on trace length.
- Searches (next question, next answer, next breakpoint) use indexes built
  once on load from the step records' `node` and `ev` fields, so they do
  not depend on trace length either.

## 5. JSON formats

Stacks are always listed top first, as in the Haskell lists.

### Token encoding

| field | contents |
|---|---|
| m | an array of `"L"` and `"R"` |
| i elements | `3` for a count, `[0, 2]` for a pair of counters |
| s | an object from stack index (as a string) to an array of i elements; empty stacks are left out |
| d elements | `"*"` for a question, a number for an answer |

### 5.1 `linsyst export-net FILE --json [network options]`

```json
{
  "format": "linsyst-net/1",
  "options": { "placement": "tpaper", "perIterator": false, "knownBase": true },
  "source": {
    "file": "examples/ack2-3.lst",
    "text": "-- Mackie 2017 …\nadd = …;\nack 2 3\n",
    "main": "(\\m n. (iter m (\\g u. iter (S u) g 1) (\\x. S x)) n) 2 3",
    "spans": { "": [0, 54], "0": [0, 50], "0.0": [1, 49], "1": [53, 54] }
  },
  "nodes": [
    { "id": 0, "kind": "root", "ports": [ { "p": 0, "role": "program" } ] },
    { "id": 1, "kind": "mux", "term": "app", "label": "@", "path": "",
      "ports": [ { "p": 0, "role": "function", "principal": true },
                 { "p": 1, "role": "parent" },
                 { "p": 2, "role": "argument" } ] },
    { "id": 6, "kind": "iter", "label": "I", "iterator": 0, "path": "0.0.1",
      "ports": [ { "p": 0, "role": "count", "principal": true },
                 { "p": 1, "role": "parent" }, { "p": 2, "role": "counter" } ] },
    { "id": 17, "kind": "tag", "label": "t₀", "tag": 0, "iterator": 1,
      "path": "0.0.1.1.0.1", "ports": [ … ] },
    { "id": 22, "kind": "num", "n": 3, "label": "3", "path": "1", "ports": [ … ] }
  ],
  "edges": [ { "id": 0, "a": [0, 0], "b": [1, 1] }, … ],
  "iterators": [ { "index": 0, "I": 6, "c": 7, "c'": 8, "apply": 9,
                   "tags": [], "knownBase": null }, … ],
  "tags": 1,
  "digest": "923ec3095e8594c0"
}
```

- **`kind`** is one of root, num, succ, mux, iter, cnt (c), cnt2 (c′), tag,
  and tagk (with `n`, for known-base).
- **`term`** says which construct a multiplexer comes from: lam, app, pair,
  let, or apply (the iterator's step application).
- **`path`** is the node's subterm, as child indices into the inlined main
  term:
  - `""` is the whole term;
  - `"0.1"` is child 1 of child 0.

  Nodes that belong to an iterator point to the `iter` subterm. t nodes
  point to the step or base they guard.
- **`source.spans`** maps each path to a character range in `source.main`.
  The Haskell pretty printer computes these ranges as it prints, so
  highlighting is exact even though definitions are inlined.
  - Highlighting inside the original file's definitions would need source
    positions from the parser. That is possible later, but not needed for
    Phase 1.
- **Edges** are listed once, with ids. Traces refer to edges by id.
- **`digest`** (FNV-1a, 64 bits, of `linsyst net`'s listing) lets the GUI
  refuse a trace that was made from a different net.
- **Ports** carry a `role` and, where the paper has one, a `name`: • for the
  principal port, l and r on a multiplexer, K, A, S on c and K, R, B on c′.
  Each node also has `term`, and a λ its `binder`.

### 5.2 `linsyst trace FILE --json [--jump] [--share] [--max-steps N] [network options]`

The output is NDJSON. The first line is the header:

```json
{ "format": "linsyst-trace/1", "machine": "reversible", "share": false,
  "net": "<digest>", "snapshotEvery": 1000, "maxSteps": 200000,
  "rules": { "i₁": "iterator I: its result is asked for; …", … } }
```

`rules` gives every rule's name and a one-line description, for the GUI's
tooltips. The names are the paper's (pp. 5–7): n, s₁, s₂, l, r, i₁, i₂, z,
s, z′, s′, t_j and their inverses, written with a star. Section 5 names
neither its shared-question rules for S nor its known-base t node; they
take the names of the rules they replace, marked "§5" (`s₁ §5`, `t₀ §5`).

Then comes one line per step. Step 0 is the start: the initial token on
the root edge. A step is one node firing one rule. After it, the token is
on the edge it left by.

These are the first lines of `iter 2 (λx.Sx) 3`:

```json
{ "k": 0, "edge": 0, "from": [0, 0], "to": [1, 1],
  "token": { "m": [], "i": [], "s": {}, "d": ["*"] } }
{ "k": 1, "node": 1, "in": 1, "out": 0, "rule": "i₁", "ev": ["ask"],
  "edge": 1, "from": [1, 0], "to": [5, 0],
  "delta": { "d": { "pop": [], "push": ["*"] } } }
{ "k": 2, "node": 5, "in": 0, "out": 0, "rule": "n", "ev": ["answer"],
  "edge": 1, "from": [5, 0], "to": [1, 0],
  "delta": { "d": { "pop": ["*"], "push": [2] } } }
{ "k": 3, "node": 1, "in": 0, "out": 2, "rule": "i₂", "ev": ["arrive"],
  "edge": 2, "from": [1, 2], "to": [2, 1],
  "delta": { "d": { "pop": [2], "push": [] }, "i": { "pop": [], "push": [2] } } }
```

- **`delta`** lists the elements each stack loses (`pop`, with their exact
  values) and gains (`push`), for m, i, `s.<j>` and d.
  - Because the popped values are included, every delta can be inverted:
    stepping back removes `push` and restores `pop`.
  - The GUI never works out a token itself.
- **Every 1,000 steps** a line also carries the full `token`. The replay
  tests check it.
- **`ev`** lists the events the controls search for, taken from
  `Machine.asks`, `produces` and `arrives` (through `stepEvents`). A step
  can have more than one: without `--share`, S's s₂ both produces an answer
  and is where that answer's question was asked.
  - `ask`: a question that the jump machine would record;
  - `answer`: an answer produced;
  - `arrive`: an answer reaching where its question was asked.
- **The last line is the footer:**

  ```json
  { "end": "root", "steps": 3025, "result": 9, "token": { … } }
  ```

  `end` is `"root"`, `"stuck"` (with the machine's message),
  `"truncated"` or `"fuel"`.
  - `steps` equals the machine's `stJumps`.
  - The C backend's `-DCOUNT` counts the first move from the root as well,
    so it reports one more (as `docs/jump.md` says).

**With `--jump`,** the header says `"machine": "jump"`, and steps can also
carry:

```json
{ "k": 41, …, "record": { "push": { "resume": [6, 0], "m": […], "i": […], "s": {…}, "succ": 0 } } }
{ "k": 57, "node": 18, "rule": "n (question → answer)", "ev": "answer",
  "jump": { "to": [12, 0], "record": { "resume": [12, 0], … }, "add": 0 },
  "token": { … }, "rev": 3012 }
```

- **An answer jump** pops a record and restores m, i and s from it. That is
  not a change at the top of the stacks, so the step carries the full token
  after the jump, the popped record, and `"edge": null`. The record does not
  hold the token from before the jump, so going back across an answer jump
  replays from the nearest snapshot (step 0, a snapshot step or an earlier
  jump), which is at most `snapshotEvery` steps away.
  - The GUI animates the jump as a dashed arc to `jump.to`.
  - `steps` counts each answer jump as one step, as `jsJumps` does.
  - `"count": true` marks S counting itself in the top record (with
    `--share`). Snapshot steps also carry `records`, the whole record stack.
- **`rev`** gives the reversible machine's step at which it has the same
  token at the same port. It is set on every jump-trace step, and is what
  links the two panes in §4.2.
  - Haskell finds it by running the reversible machine alongside and
    looking for that state. The reversible machine is deterministic and its
    run ends, so it never repeats a state, and the first match is the right
    step.
  - The search covers at most `linkBudget` reversible steps (header;
    default 2,000,000, `--link-budget N`). After that `rev` is null. For
    `ack 3 3` the reversible run is 2.3 × 10¹¹ steps, so only the start is
    linked.

**Errors** are written as `{ "error": { "kind": "parse" | "type" |
"linearity" | "not-nat", "message": "…", "line": 4, "col": 10 } }`,
with a non-zero exit status. Only parse errors have a line and column.

## 6. Tests (Phases 1 and 3)

### On the Haskell side (`cabal test`)

The trace tests run on every example and on QuickCheck programs, under the
existing network configurations, with and without `--share`. For both
machines, decoding the JSON with aeson and replaying it from step 0 must:

1. give, at every step, the same token as `traceRunWith` (reversible) or
   `traceJump` (jump);
2. end with the machine's final token and result;
3. take as many steps as `stJumps` or `jsJumps`;
4. reproduce every intermediate token in reverse order when the deltas are
   replayed backwards from the footer, back to the initial token.

These tests check the other exports:

- **The jump trace's `rev` links.** For every step, the token of the jump
  trace equals the token of the reversible trace at step `rev`.
- **The net export.** Decoding it rebuilds the same `Net`: nodes, kinds and
  wires.
- **Source spans.** Every node's `path` has a span, and each span covers
  exactly the pretty-printed subterm.

### On the front end (vitest)

The front end's replay code is tested on fixtures exported by `linsyst`.
It must reach the footer token going forward, the initial token going
back, and the snapshot at every 1,000 steps. This checks that the front
end replays exactly what Haskell exported, without adding anything.

### The paper's §3 traces (Phase 3)

The exports for `(λx.Sx) 3` and `iter 2 (λx.Sx) 3` are fixtures. A vitest
test compares the GUI's replayed (m, d) and (i, d) sequences, step by
step, with the paper's listings. These are the same lists as `trace1` and
`trace2` in `test/Spec.hs`.

Then, by hand: step through both in the GUI, check the edges against the
paper's figures, and record the result in the README.

## 7. Questions for you before Phase 1

1. **Commit the built offline HTML file?** It would be
   `vis/dist/linsyst-vis.html`, about 2 MB with ELK. Committing it means
   the talk machine needs no Node at all.
   - Alternative: build it only at a tag.
   - My suggestion: commit it at milestones.
2. **Show the paper's rule names or descriptive ones?** For example `s₁`
   and `i₂*`, or "S passes the question to its argument". I propose the
   paper's names, with the description as a tooltip.
3. **aeson as a dependency of the library,** or the hand-written encoder
   (§3.2)? I propose aeson.
4. **Any examples to add for the talk?** The current list is
   `(λx.Sx) 3`, `iter 2 (λx.Sx) 3`, `two two (λx.Sx) 0`, `ack 2 3`, `add`,
   `mult` and `pairs`. For instance, a `--no-known-base` version of two two
   would show the s stack growing.
