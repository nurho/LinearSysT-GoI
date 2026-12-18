// The viewer replays exactly what linsyst exported: forwards to the
// footer's token, backwards to the start, the links join equal tokens,
// and the paper's two Section 3 traces come out step by step.
import { describe, expect, it } from 'vitest';
import { EXAMPLES } from '../src/examples';
import { Links, normToken, parseNet, parseTrace, Replay, sameToken, type State } from '../src/trace';
import type { Token } from '../src/types';

const load = (id: string) => {
  const ex = EXAMPLES.find((e) => e.id === id)!;
  return { net: parseNet(ex.net), rev: new Replay(parseTrace(ex.rev)), leap: new Replay(parseTrace(ex.leap)) };
};

function forwardAll(r: Replay): State[] {
  const out = [r.initial()];
  for (let k = 1; k <= r.last; k++) out.push(r.forward(out[k - 1], k));
  return out;
}

describe.each(EXAMPLES.map((e) => e.id))('%s', (id) => {
  const { net, rev, leap } = load(id);

  it('both traces belong to the network', () => {
    expect(rev.trace.header.net).toBe(net.digest);
    expect(leap.trace.header.net).toBe(net.digest);
  });

  for (const [name, r] of [['reversible', rev], ['leaping', leap]] as const) {
    it(`${name}: replays forwards to the footer, with as many jumps`, () => {
      const states = forwardAll(r);
      expect(r.trace.footer.end).toBe('root');
      expect(r.last).toBe(r.trace.footer.steps);
      expect(sameToken(states[r.last].token, r.trace.footer.token)).toBe(true);
      expect(states[r.last].records).toEqual([]);
    });

    it(`${name}: steps back to the start, through the same states`, () => {
      const states = forwardAll(r);
      let st = states[r.last];
      let leapsUndone = 0;
      for (let k = r.last; k >= 1; k--) {
        const b = r.back(st, k);
        if (b.replayedFrom !== undefined) leapsUndone++;
        st = b.state;
        expect(normToken(st.token)).toEqual(normToken(states[k - 1].token));
        expect(st.records).toEqual(states[k - 1].records);
      }
      // only the leaping machine needs a snapshot to go back, at each leap
      expect(leapsUndone).toBe(r.steps.filter((s) => s.jump).length);
      if (!r.leaping) expect(leapsUndone).toBe(0);
    });

    it(`${name}: any jump can be reached from the snapshots`, () => {
      const states = forwardAll(r);
      for (const k of [0, 1, Math.floor(r.last / 3), Math.floor(r.last / 2), r.last]) {
        expect(normToken(r.stateAt(k).token)).toEqual(normToken(states[k].token));
      }
    });
  }

  it('each leaping jump is linked to a reversible jump with the same token', () => {
    const links = new Links(leap, rev);
    expect(links.complete).toBe(true);
    const rs = forwardAll(rev);
    const ls = forwardAll(leap);
    links.toRev.forEach((r, k) => expect(sameToken(ls[k].token, rs[r!].token)).toBe(true));
    // and the leaping machine never takes more jumps
    expect(leap.last).toBeLessThanOrEqual(rev.last);
  });
});

// The paper's lists (test/Spec.hs, trace1 and trace2).
type T1 = [string[], (string | number)[]];
const Q = '*';
const trace1: T1[] = [
  [[], [Q]], [['L'], [Q]], [[], [Q]], [[], [Q, Q]], [['R'], [Q, Q]], [[], [Q, Q]],
  [[], [3, Q]], [['R'], [3, Q]], [[], [3, Q]], [[], [4]], [['L'], [4]], [[], [4]],
];
type I = number | [number, number];
const trace2: [I[], (string | number)[]][] = [
  [[], [Q]], [[], [Q, Q]], [[], [2, Q]], [[2], [Q]],
  [[[0, 2]], [Q]], [[[0, 1]], [Q]], [[[0, 1]], [Q, Q]], [[[1, 1]], [Q, Q]],
  [[[1, 0]], [Q, Q]], [[[1, 0]], [Q, Q, Q]], [[[2, 0]], [Q, Q, Q]],
  [[2], [Q, Q, Q]], [[2], [3, Q, Q]], [[[2, 0]], [3, Q, Q]],
  [[[1, 0]], [3, Q, Q]], [[[1, 0]], [4, Q]], [[[1, 1]], [4, Q]],
  [[[0, 1]], [4, Q]], [[[0, 1]], [5]], [[[0, 2]], [5]], [[2], [5]],
  [[], [2, 5]], [[], [Q, 5]], [[], [5]],
];

describe("the paper's Section 3 traces", () => {
  it('(λx.Sx) 3: m and d on every edge, as the paper lists them', () => {
    const { rev } = load('succ3');
    const got = forwardAll(rev).map((s) => [s.token.m, s.token.d]);
    expect(got).toEqual(trace1);
  });

  it('iter 2 (λx.Sx) 3: i and d at every node but the multiplexers', () => {
    const { net, rev } = load('iter2');
    const kind = new Map(net.nodes.map((n) => [n.id, n.kind]));
    const states = forwardAll(rev);
    const got = rev.steps
      .map((s, k) => [kind.get(s.to[0]), states[k].token] as const)
      .filter(([kd]) => kd !== 'mux')
      .map(([, t]: readonly [unknown, Token]) => [t.i, t.d]);
    expect(got).toEqual(trace2);
  });
});
