# The visualiser

An interactive view of the GoI token machine running a linear System T
program. It shows the network, the token moving along its edges, and the
token's state (m, i, s, d) at every jump, for the reversible machine and the
leaping machine. The design is in `docs/visualiser-design.md`.

**The page decides nothing about the machine.** Every token, rule, port and
leap comes from `linsyst export-net` and `linsyst trace --json`, which read
the Haskell machine. The page only lays out, draws and replays what they
export, and it checks every snapshot as it goes.

## Words used on the page

- **Jump:** one move of the token along an edge (Mackie's term). The step
  counters count jumps.
- **Leap:** the leaping machine's shortcut. An answer leaps straight back to
  the node that asked its question, instead of retracing its path. Each leap
  counts as one jump.
- **The reversible machine** and **the leaping machine.** The leaping
  machine is `linsyst --jump` and `runJump` in the code.

The leaping machine cannot run backwards. Stepping back across a leap says
so on the page: the state before the leap is rebuilt by replaying from a
snapshot.

## Opening it

Open `dist/linsyst-vis.html` in any browser. It is one self-contained file
with the talk examples built in, and it works offline, straight from disk.

URL parameters set the starting state:
- `example`: succ3, iter2, twotwo, mult23 or ack23;
- `mode`: rev, leap or side;
- `at`: a jump number;
- `speed`: jumps per second;
- `large=1`: larger type.

For example, `linsyst-vis.html?example=ack23&mode=side&at=1100`.

Keys:
- space: play or pause;
- ← and →: step one jump;
- shift with ← or →: previous or next question or answer;
- Home and End: first or last jump;
- T: larger type;
- F: full screen.

Click a node to set a breakpoint. Drag to pan, scroll to zoom, and
double-click to fit the diagram to the pane.

## Building it

This needs Node 18 or later. GHC is needed only to regenerate the
examples' data.

```
cd vis
npm install
./gen-examples.sh        # examples/*.lst → data/ (net, reversible and leaping traces)
npm test                 # replay checks, and the paper's two §3 traces
npm run build            # → dist/linsyst-vis.html
npm run screenshots      # → screenshots/ (uses the installed Google Chrome)
npm run dev              # a live-reloading page while editing
```

`data/`, `dist/linsyst-vis.html` and `screenshots/` are committed, so the
talk copy is versioned. Rebuild and commit them together.
