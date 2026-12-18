// Reading and replaying exported traces. Nothing here works out what the
// machine does: a state is the exported start token changed by the
// exported deltas, or a token the trace carries (snapshots, leaps).

import type { Delta, DElem, Footer, LeapRecord, Net, StackChange, Step, Token, Trace, TraceHeader } from './types';

export function parseNet(text: string): Net {
  const net = JSON.parse(text) as Net;
  if (net.format !== 'linsyst-net/1') throw new Error('not a linsyst-net/1 file');
  return net;
}

export function parseTrace(text: string): Trace {
  const lines = text.split('\n').filter((l) => l.trim() !== '');
  if (lines.length < 3) throw new Error('a trace needs a header, steps and a footer');
  const header = JSON.parse(lines[0]) as TraceHeader;
  if (header.format !== 'linsyst-trace/1') throw new Error('not a linsyst-trace/1 file');
  const steps = lines.slice(1, -1).map((l) => JSON.parse(l) as Step);
  const footer = JSON.parse(lines[lines.length - 1]) as Footer;
  steps.forEach((s, i) => {
    if (s.k !== i) throw new Error(`step ${i} is numbered ${s.k}`);
  });
  return { header, steps, footer };
}

/** The state of the machine after a step. */
export interface State {
  token: Token;
  records: LeapRecord[]; // the leaping machine's records (empty for the reversible one)
}

const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);

function change<T>(stack: T[], ch: StackChange<T>, backwards: boolean, what: string): T[] {
  const off = backwards ? ch.push : ch.pop;
  const on = backwards ? ch.pop : ch.push;
  if (!same(stack.slice(0, off.length), off)) {
    throw new Error(`replay: ${what} does not have ${JSON.stringify(off)} on top`);
  }
  return [...on, ...stack.slice(off.length)];
}

/** Apply a delta (or undo it, backwards). Empty s stacks are dropped. */
export function applyDelta(t: Token, d: Delta, backwards: boolean): Token {
  const s: Record<string, typeof t.s[string]> = { ...t.s };
  for (const [j, ch] of Object.entries(d.s ?? {})) {
    const st = change(s[j] ?? [], ch, backwards, `s[${j}]`);
    if (st.length) s[j] = st;
    else delete s[j];
  }
  return {
    m: d.m ? change(t.m, d.m, backwards, 'm') : t.m,
    i: d.i ? change(t.i, d.i, backwards, 'i') : t.i,
    s,
    d: d.d ? change<DElem>(t.d, d.d, backwards, 'd') : t.d,
  };
}

export function normToken(t: Token): Token {
  const s: Token['s'] = {};
  for (const j of Object.keys(t.s).sort((a, b) => +a - +b)) if (t.s[j].length) s[j] = t.s[j];
  return { m: t.m, i: t.i, s, d: t.d };
}

export const sameToken = (a: Token, b: Token) => same(normToken(a), normToken(b));

/** What stepping back across a step needed. */
export interface Back {
  state: State;
  /** Set when the step was a leap: the state before it was rebuilt by
   *  replaying forwards from the snapshot at this jump. */
  replayedFrom?: number;
}

export class Replay {
  readonly trace: Trace;
  readonly leaping: boolean;
  readonly steps: Step[];
  /** for each step: does the token carry a question (q) or an answer (a)
   *  on the edge after it */
  readonly carries: ('q' | 'a')[] = [];
  private snapshots: number[] = [];

  constructor(trace: Trace) {
    this.trace = trace;
    this.steps = trace.steps;
    this.leaping = trace.header.machine === 'jump';
    // steps from which a state can be read whole
    this.steps.forEach((s, k) => {
      if (s.token && (!this.leaping || s.records)) this.snapshots.push(k);
    });
    // replay everything once: checks every pop and every snapshot, and
    // that the run ends with the footer's token
    let st = this.initial();
    this.carries.push(carry(st.token));
    for (let k = 1; k < this.steps.length; k++) {
      st = this.forward(st, k);
      const s = this.steps[k];
      if (s.token && !sameToken(s.token, st.token)) throw new Error(`replay: the snapshot at jump ${k} differs`);
      this.carries.push(carry(st.token));
    }
    if (!sameToken(st.token, trace.footer.token)) throw new Error('replay: the last token is not the footer token');
  }

  get last(): number {
    return this.steps.length - 1;
  }

  initial(): State {
    const s0 = this.steps[0];
    return { token: normToken(s0.token!), records: s0.records ?? [] };
  }

  /** The state after step k, from the state after step k−1. */
  forward(prev: State, k: number): State {
    const s = this.steps[k];
    if (s.jump) {
      const rs = prev.records;
      if (!rs.length || !same(rs[0], s.jump.record)) throw new Error(`replay: the leap at jump ${k} pops a different record`);
      return { token: normToken(s.token!), records: rs.slice(1) };
    }
    let records = prev.records;
    if (s.record) records = [s.record.push, ...records];
    if (s.count) records = [{ ...records[0], succ: records[0].succ + 1 }, ...records.slice(1)];
    return { token: applyDelta(prev.token, s.delta!, false), records };
  }

  /** The state after step k−1, from the state after step k. */
  back(cur: State, k: number): Back {
    const s = this.steps[k];
    if (s.jump) {
      // the leap overwrote m, i and s: rebuild from the nearest snapshot
      const j = this.snapshotAtOrBefore(k - 1);
      return { state: this.stateAt(k - 1), replayedFrom: j };
    }
    let records = cur.records;
    if (s.count) records = [{ ...records[0], succ: records[0].succ - 1 }, ...records.slice(1)];
    if (s.record) records = records.slice(1);
    return { state: { token: applyDelta(cur.token, s.delta!, true), records } };
  }

  snapshotAtOrBefore(k: number): number {
    let lo = 0;
    for (const j of this.snapshots) if (j <= k) lo = j;
    return lo;
  }

  /** The state after step k: the nearest snapshot, replayed forwards. */
  stateAt(k: number): State {
    const j = this.snapshotAtOrBefore(k);
    const s = this.steps[j];
    let st: State = { token: normToken(s.token!), records: s.records ?? [] };
    for (let i = j + 1; i <= k; i++) st = this.forward(st, i);
    return st;
  }

  /** The next step after k with the event, or −1. */
  next(k: number, ev: string): number {
    for (let i = k + 1; i < this.steps.length; i++) if (this.steps[i].ev?.includes(ev)) return i;
    return -1;
  }

  prev(k: number, ev: string): number {
    for (let i = k - 1; i >= 1; i--) if (this.steps[i].ev?.includes(ev)) return i;
    return -1;
  }
}

function carry(t: Token): 'q' | 'a' {
  return t.d[0] === '*' ? 'q' : 'a';
}

/** The reversible machine's step for each leaping step ('rev' links), and
 *  for each reversible step the first leaping step at or after it. */
export class Links {
  readonly toRev: (number | null)[];
  readonly toLeap: number[];
  constructor(leap: Replay, rev: Replay) {
    this.toRev = leap.steps.map((s) => (s.rev === undefined ? null : s.rev));
    this.toLeap = [];
    let k = 0;
    for (let r = 0; r <= rev.last; r++) {
      while (k < leap.last && (this.toRev[k] ?? Infinity) < r) k++;
      this.toLeap.push(k);
    }
  }
  /** Is every leaping step linked? */
  get complete(): boolean {
    return this.toRev.every((r) => r !== null);
  }
}
