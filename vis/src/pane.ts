// One machine on one network: the diagram with the token, the recent
// path, and the token's state. Everything shown is read from the replay.

import { along, type Layout, type Pt, sideOf } from './layout';
import { Replay, type State } from './trace';
import type { DElem, Dir, IElem, LeapRecord, Net, NodeJ, Step } from './types';

const SVG = 'http://www.w3.org/2000/svg';
const TRAIL = 28;

function el<K extends keyof SVGElementTagNameMap>(tag: K, attrs: Record<string, string | number> = {}, parent?: Element): SVGElementTagNameMap[K] {
  const e = document.createElementNS(SVG, tag);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, String(v));
  parent?.appendChild(e);
  return e;
}

function h<K extends keyof HTMLElementTagNameMap>(tag: K, cls = '', text = '', parent?: Element): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag);
  if (cls) e.className = cls;
  if (text) e.textContent = text;
  parent?.appendChild(e);
  return e;
}

const pts = (p: Pt[]) => p.map((q) => `${q.x.toFixed(1)},${q.y.toFixed(1)}`).join(' ');

export const fmtDir = (d: Dir) => d;
export const fmtI = (e: IElem) => (Array.isArray(e) ? `(${e[0]},${e[1]})` : String(e));
export const fmtD = (e: DElem) => (e === '*' ? '∗' : String(e));
const sub = (j: number) => String(j).replace(/\d/g, (c) => '₀₁₂₃₄₅₆₇₈₉'[+c]);

/** Styles inside the SVG itself, so an exported SVG looks the same. */
export const SVG_STYLE = `
  .edge { fill: none; stroke: #9aa3ad; stroke-width: 1.6; }
  .trail { fill: none; stroke-width: 4.5; stroke-linecap: round; stroke-linejoin: round; }
  .trail.q { stroke: #2563eb; } .trail.a { stroke: #ea580c; }
  .node-shape { fill: #ffffff; stroke: #334155; stroke-width: 1.6; }
  .node.active .node-shape { fill: #fde68a; stroke: #b45309; stroke-width: 2.4; }
  .node.kind-num .node-shape { fill: #f1f5f9; }
  .node.kind-iter .node-shape, .node.kind-cnt .node-shape, .node.kind-cnt2 .node-shape { fill: #ecfdf5; }
  .node.kind-tag .node-shape, .node.kind-tagk .node-shape { fill: #fdf4ff; stroke: #a21caf; }
  .node.kind-root .node-shape { fill: #e2e8f0; }
  .node.active.kind-tag .node-shape, .node.active.kind-tagk .node-shape { fill: #f5d0fe; }
  .node-label { font: 600 17px system-ui, sans-serif; fill: #0f172a; text-anchor: middle; dominant-baseline: central; pointer-events: none; }
  .node-sub { font: 12px system-ui, sans-serif; fill: #64748b; text-anchor: middle; pointer-events: none; }
  .port { fill: #334155; }
  .port-name { font: 11px system-ui, sans-serif; fill: #64748b; pointer-events: none; }
  .token { stroke: #ffffff; stroke-width: 2; }
  .token.q { fill: #2563eb; } .token.a { fill: #ea580c; }
  .leap-arc { fill: none; stroke: #9333ea; stroke-width: 2.5; stroke-dasharray: 7 5; }
  .node.breakpoint .node-shape { stroke: #dc2626; stroke-width: 3; }
`;

export interface Note {
  kind: 'leap' | 'erased' | 'walking' | 'info';
  text: string;
}

export class Pane {
  readonly el: HTMLElement;
  readonly svg: SVGSVGElement;
  readonly replay: Replay;
  readonly net: Net;
  readonly layout: Layout;
  private nodesById = new Map<number, NodeJ>();
  private nodeEls = new Map<number, SVGGElement>();
  private gTrail: SVGGElement;
  private gLeap: SVGGElement;
  private token: SVGCircleElement;
  private counter: HTMLElement;
  private ruleEl: HTMLElement;
  private evEl: HTMLElement;
  private noteEl: HTMLElement;
  private stacksEl: HTMLElement;
  private k = 0;
  private p = 1;
  private state: State;
  private stickyNote: Note | null = null;
  private extraNote: Note | null = null;
  private view = { x: 0, y: 0, w: 1, h: 1 };
  onNodeClick: (id: number) => void = () => {};
  showPortNames = true;

  constructor(host: HTMLElement, title: string, net: Net, layout: Layout, replay: Replay) {
    this.net = net;
    this.layout = layout;
    this.replay = replay;
    this.state = replay.initial();
    net.nodes.forEach((n) => this.nodesById.set(n.id, n));

    this.el = h('section', 'pane', '', host);
    const head = h('div', 'pane-head', '', this.el);
    h('span', 'pane-title', title, head);
    this.counter = h('span', 'counter', '', head);
    this.ruleEl = h('span', 'rule', '', head);
    this.evEl = h('span', 'events', '', head);
    const tools = h('span', 'pane-tools', '', head);
    const bSvg = h('button', 'small', 'SVG', tools);
    bSvg.title = 'Save this diagram as an SVG image';
    bSvg.onclick = () => this.download('svg');
    const bPng = h('button', 'small', 'PNG', tools);
    bPng.title = 'Save this diagram as a PNG image (twice the screen size)';
    bPng.onclick = () => this.download('png');

    const stage = h('div', 'stage', '', this.el);
    this.svg = el('svg', { class: 'diagram' }, stage);
    el('style', {}, this.svg).textContent = SVG_STYLE;
    const gEdges = el('g', {}, this.svg);
    this.gTrail = el('g', {}, this.svg);
    this.gLeap = el('g', {}, this.svg);
    const gNodes = el('g', {}, this.svg);
    this.token = el('circle', { r: 9, class: 'token q' }, this.svg);
    this.noteEl = h('div', 'note hidden', '', stage);
    this.stacksEl = h('div', 'stacks', '', this.el);

    for (const e of net.edges) {
      const r = layout.edges.get(e.id);
      if (r) el('polyline', { class: 'edge', points: pts(r) }, gEdges);
    }
    for (const n of net.nodes) this.drawNode(n, gNodes);
    this.fit();
    this.enableZoom(stage);
    this.render();
  }

  // drawing the network ------------------------------------------------------

  private drawNode(n: NodeJ, parent: SVGGElement) {
    const b = this.layout.nodes.get(n.id);
    if (!b) return;
    const g = el('g', { class: `node kind-${n.kind}` }, parent);
    const cx = b.x + b.w / 2;
    const cy = b.y + b.h / 2;
    const title = el('title', {}, g);
    title.textContent = describeNode(n);
    switch (n.kind) {
      case 'num':
      case 'succ':
        el('circle', { class: 'node-shape', cx, cy, r: b.w / 2 }, g);
        break;
      case 'mux': {
        // the point of the triangle is the principal port
        const x0 = b.x, x1 = b.x + b.w, y0 = b.y, y1 = b.y + b.h;
        const t = {
          N: [{ x: cx, y: y0 }, { x: x1, y: y1 }, { x: x0, y: y1 }],
          S: [{ x: x0, y: y0 }, { x: x1, y: y0 }, { x: cx, y: y1 }],
          W: [{ x: x0, y: cy }, { x: x1, y: y0 }, { x: x1, y: y1 }],
          E: [{ x: x0, y: y0 }, { x: x1, y: cy }, { x: x0, y: y1 }],
        }[sideOf(n, 0, this.layout.dir)];
        el('polygon', { class: 'node-shape', points: pts(t) }, g);
        break;
      }
      case 'cnt':
      case 'cnt2':
        el('polygon', { class: 'node-shape', points: pts([{ x: cx, y: b.y }, { x: b.x + b.w, y: cy }, { x: cx, y: b.y + b.h }, { x: b.x, y: cy }]) }, g);
        break;
      case 'root':
        el('rect', { class: 'node-shape', x: b.x, y: b.y, width: b.w, height: b.h, rx: 12 }, g);
        break;
      default:
        el('rect', { class: 'node-shape', x: b.x, y: b.y, width: b.w, height: b.h, rx: n.kind === 'iter' ? 3 : 6 }, g);
    }
    const ps = sideOf(n, 0, this.layout.dir);
    const lx = n.kind === 'mux' ? (ps === 'W' ? cx + 6 : ps === 'E' ? cx - 6 : cx) : cx;
    const ly = n.kind === 'mux' ? (ps === 'N' ? cy + 7 : ps === 'S' ? cy - 6 : cy) : cy;
    el('text', { class: 'node-label', x: lx, y: ly }, g).textContent = n.label;
    if (n.kind === 'tagk') el('text', { class: 'node-sub', x: cx, y: b.y + b.h + 11 }, g).textContent = `n = ${n.n}`;
    if (n.kind === 'mux' && n.binder) el('text', { class: 'node-sub', x: b.x + b.w + 4, y: cy + 3, 'text-anchor': 'start' }, g).textContent = n.binder;
    n.ports.forEach((pt, i) => {
      const q = b.ports[i];
      if (!q) return;
      el('circle', { class: 'port', cx: q.x, cy: q.y, r: 2.5 }, g);
      if (pt.name && n.kind !== 'root') {
        const sd = sideOf(n, i, this.layout.dir);
        const off = { N: [4, -5], S: [4, 13], W: [-11, -5], E: [5, -5] }[sd];
        const t = el('text', { class: 'port-name', x: q.x + off[0], y: q.y + off[1] }, g);
        t.textContent = pt.name;
      }
    });
    g.addEventListener('click', () => this.onNodeClick(n.id));
    this.nodeEls.set(n.id, g);
  }

  setPortNames(on: boolean) {
    this.showPortNames = on;
    this.svg.querySelectorAll<SVGTextElement>('.port-name').forEach((t) => (t.style.display = on ? '' : 'none'));
  }

  setBreakpoints(ids: Set<number>) {
    this.nodeEls.forEach((g, id) => g.classList.toggle('breakpoint', ids.has(id)));
  }

  // zoom and pan ---------------------------------------------------------------

  fit() {
    this.view = { x: 0, y: 0, w: this.layout.width, h: this.layout.height };
    this.applyView();
  }

  private applyView() {
    const v = this.view;
    this.svg.setAttribute('viewBox', `${v.x} ${v.y} ${v.w} ${v.h}`);
  }

  private enableZoom(stage: HTMLElement) {
    stage.addEventListener('wheel', (ev) => {
      ev.preventDefault();
      const r = this.svg.getBoundingClientRect();
      const f = Math.exp(ev.deltaY * 0.0015);
      const scale = Math.max(this.view.w / r.width, this.view.h / r.height);
      const ox = (r.width * scale - this.view.w) / 2;
      const oy = (r.height * scale - this.view.h) / 2;
      const mx = this.view.x - ox + (ev.clientX - r.left) * scale;
      const my = this.view.y - oy + (ev.clientY - r.top) * scale;
      this.view = { x: mx - (mx - this.view.x) * f, y: my - (my - this.view.y) * f, w: this.view.w * f, h: this.view.h * f };
      this.applyView();
    }, { passive: false });
    let drag: { x: number; y: number; vx: number; vy: number } | null = null;
    stage.addEventListener('pointerdown', (ev) => {
      if ((ev.target as Element).closest('.node')) return;
      drag = { x: ev.clientX, y: ev.clientY, vx: this.view.x, vy: this.view.y };
      stage.setPointerCapture(ev.pointerId);
    });
    stage.addEventListener('pointermove', (ev) => {
      if (!drag) return;
      const r = this.svg.getBoundingClientRect();
      const scale = Math.max(this.view.w / r.width, this.view.h / r.height);
      this.view.x = drag.vx - (ev.clientX - drag.x) * scale;
      this.view.y = drag.vy - (ev.clientY - drag.y) * scale;
      this.applyView();
    });
    stage.addEventListener('pointerup', () => (drag = null));
    stage.addEventListener('dblclick', () => this.fit());
  }

  // the token --------------------------------------------------------------------

  get step(): number {
    return this.k;
  }

  get current(): State {
    return this.state;
  }

  get node(): NodeJ | undefined {
    const n = this.replay.steps[this.k].node;
    return n === undefined ? undefined : this.nodesById.get(n);
  }

  /** Show the token on step k's edge, a fraction p of the way along it. */
  show(k: number, p: number) {
    k = Math.max(0, Math.min(this.replay.last, k));
    if (k !== this.k) {
      if (k === this.k + 1) {
        this.state = this.replay.forward(this.state, k);
        this.stickyNote = this.replay.steps[k].jump
          ? { kind: 'leap', text: `Leap: the answer goes straight back to the node that asked (node ${this.replay.steps[k].jump!.to[0]}) instead of retracing its path. One jump.` }
          : null;
      } else if (k === this.k - 1) {
        const b = this.replay.back(this.state, this.k);
        this.state = b.state;
        this.stickyNote = b.replayedFrom !== undefined
          ? { kind: 'erased', text: `Stepped back across a leap. When it leapt, the leaping machine overwrote m, i and s with the saved record and kept no trace of the path it skipped, so the state before the leap cannot be worked out from the state after it. The viewer rebuilt it by replaying from the snapshot at jump ${b.replayedFrom}.` }
          : null;
      } else {
        const crossed = this.k > k && this.replay.steps.slice(k + 1, this.k + 1).some((s) => s.jump);
        this.state = this.replay.stateAt(k);
        this.stickyNote = crossed
          ? { kind: 'erased', text: `Moved back across a leap: the state here was rebuilt by replaying from the snapshot at jump ${this.replay.snapshotAtOrBefore(k)}, because a leap erases the path it skips.` }
          : null;
      }
      this.k = k;
    }
    this.p = p;
    this.render();
  }

  /** A note set from outside (the linked view). */
  setNote(n: Note | null) {
    this.extraNote = n;
    this.renderNote();
  }

  private route(s: Step): Pt[] | null {
    if (s.edge === null || s.edge === undefined) return null;
    const r = this.layout.edges.get(s.edge);
    if (!r) return null;
    const e = this.net.edges[s.edge];
    const fromA = e.a[0] === s.from[0] && e.a[1] === s.from[1];
    return fromA ? r : [...r].reverse();
  }

  private leapArc(s: Step): Pt[] {
    const a = this.layout.nodes.get(s.from[0])?.ports[s.from[1]] ?? { x: 0, y: 0 };
    const b = this.layout.nodes.get(s.to[0])?.ports[s.to[1]] ?? { x: 0, y: 0 };
    const mx = (a.x + b.x) / 2 + (b.y - a.y) * 0.35;
    const my = (a.y + b.y) / 2 - Math.abs(b.x - a.x) * 0.2 - 30;
    const out: Pt[] = [];
    for (let i = 0; i <= 24; i++) {
      const t = i / 24;
      out.push({ x: (1 - t) * (1 - t) * a.x + 2 * (1 - t) * t * mx + t * t * b.x, y: (1 - t) * (1 - t) * a.y + 2 * (1 - t) * t * my + t * t * b.y });
    }
    return out;
  }

  private render() {
    const steps = this.replay.steps;
    const s = steps[this.k];
    // the recent path, fading
    this.gTrail.replaceChildren();
    for (let j = Math.max(0, this.k - TRAIL + 1); j <= this.k; j++) {
      const sj = steps[j];
      const r = sj.jump ? null : this.route(sj);
      if (!r) continue;
      const age = this.k - j;
      const part = j === this.k ? cut(r, this.p) : r;
      el('polyline', { class: `trail ${this.replay.carries[j]}`, points: pts(part), opacity: (0.75 * (1 - age / TRAIL)).toFixed(2) }, this.gTrail);
    }
    // the leap, if this step is one
    this.gLeap.replaceChildren();
    let pos: Pt;
    if (s.jump) {
      const arc = this.leapArc(s);
      el('polyline', { class: 'leap-arc', points: pts(arc) }, this.gLeap);
      pos = along(arc, this.p);
    } else {
      const r = this.route(s);
      pos = r ? along(r, this.p) : { x: 0, y: 0 };
    }
    this.token.setAttribute('cx', pos.x.toFixed(1));
    this.token.setAttribute('cy', pos.y.toFixed(1));
    this.token.setAttribute('class', `token ${this.replay.carries[this.k]}`);
    // the node that fired
    this.nodeEls.forEach((g, id) => g.classList.toggle('active', id === s.node));
    // the header
    this.counter.textContent = `jump ${this.k.toLocaleString()} / ${this.replay.last.toLocaleString()}`;
    if (s.rule) {
      const n = this.nodesById.get(s.node!);
      this.ruleEl.textContent = `${s.rule} at ${n ? n.label : '?'} (node ${s.node})`;
      this.ruleEl.title = `${s.rule}: ${this.replay.trace.header.rules[s.rule] ?? ''}`;
    } else {
      this.ruleEl.textContent = 'start: a question at the root';
      this.ruleEl.title = 'The token starts at the root as the question ∗';
    }
    this.evEl.replaceChildren();
    for (const e of s.ev ?? []) {
      const chip = h('span', `chip ev-${e}`, e === 'ask' ? 'question asked' : e === 'answer' ? 'answer' : 'answer arrives', this.evEl);
      chip.title = e === 'ask' ? 'A question that the leaping machine keeps a record for'
        : e === 'answer' ? 'An answer is produced' : 'The answer is back where its question was asked';
    }
    if (s.jump) h('span', 'chip ev-leap', 'leap', this.evEl).title = 'The token leaps straight back to the node that asked the question; this counts as one jump';
    this.renderStacks(s);
    this.renderNote();
  }

  private renderNote() {
    const n = this.extraNote ?? this.stickyNote;
    this.noteEl.className = n ? `note ${n.kind}` : 'note hidden';
    this.noteEl.textContent = n ? (n.kind === 'erased' ? '⟲ ' : n.kind === 'leap' ? '↷ ' : '') + n.text : '';
  }

  private renderStacks(s: Step) {
    const t = this.state.token;
    const box = this.stacksEl;
    box.replaceChildren();
    const fresh = (name: string): number => {
      if (s.jump) return -1;
      const d = s.delta;
      if (!d) return 0;
      if (name === 'm') return d.m?.push.length ?? 0;
      if (name === 'i') return d.i?.push.length ?? 0;
      if (name === 'd') return d.d?.push.length ?? 0;
      return d.s?.[name]?.push.length ?? 0;
    };
    const row = (label: string, tip: string, items: string[], nNew: number) => {
      const r = h('div', 'stack', '', box);
      const l = h('span', 'stack-label', label, r);
      l.title = tip;
      const cells = h('span', 'cells', '', r);
      if (!items.length) h('span', 'empty', 'ε', cells);
      items.forEach((x, i) => {
        const c = h('span', 'cell' + (nNew < 0 ? ' restored' : i < nNew ? ' new' : ''), x, cells);
        if (i === 0) c.classList.add('top');
      });
    };
    row('m', 'm: the multiplexer stack (which side each multiplexer was entered from); top on the left', t.m.map(fmtDir), fresh('m'));
    row('i', 'i: the iterator stack (counts and counter pairs); top on the left', t.i.map(fmtI), fresh('i'));
    for (let j = 0; j < this.net.tags; j++) {
      row(`s${sub(j)}`, `s[${j}]: the stack of t node ${j}, which saves the iterator state when the token leaves the iterator; top on the left`, (t.s[String(j)] ?? []).map(fmtI), fresh(String(j)));
    }
    row('d', 'd: the data stack (∗ is a question, a number an answer); top on the left', t.d.map(fmtD), fresh('d'));
    if (this.replay.leaping) {
      const r = h('div', 'stack records', '', box);
      const l = h('span', 'stack-label', 'records', r);
      l.title = 'The leaping machine\'s return records, top on the left: where each pending question was asked, and the m, i and s to restore when its answer leaps back';
      const cells = h('span', 'cells', '', r);
      this.state.records.forEach((rec, i) => {
        const c = h('span', 'cell record' + (i === 0 ? ' top' : '') + (i === 0 && s.record ? ' new' : ''), recLabel(rec, this.nodesById), cells);
        c.title = `answer leaps back to node ${rec.resume[0]} port ${rec.resume[1]}; restores m = [${rec.m.join(' ')}], i = [${rec.i.map(fmtI).join(' ')}]` + (rec.succ ? `; adds ${rec.succ} for the S nodes passed (shared question)` : '');
      });
      if (!this.state.records.length) h('span', 'empty', 'ε', cells);
    }
  }

  // export -------------------------------------------------------------------------

  /** The diagram as a standalone SVG document. */
  svgText(): string {
    const c = this.svg.cloneNode(true) as SVGSVGElement;
    c.setAttribute('xmlns', SVG);
    const v = this.view;
    c.setAttribute('width', String(Math.round(v.w)));
    c.setAttribute('height', String(Math.round(v.h)));
    const bg = document.createElementNS(SVG, 'rect');
    for (const [k, val] of Object.entries({ x: v.x, y: v.y, width: v.w, height: v.h, fill: '#ffffff' })) bg.setAttribute(k, String(val));
    c.insertBefore(bg, c.firstChild!.nextSibling);
    return new XMLSerializer().serializeToString(c);
  }

  private download(kind: 'svg' | 'png') {
    const name = `linsyst-${this.replay.leaping ? 'leaping' : 'reversible'}-jump-${this.k}`;
    const text = this.svgText();
    if (kind === 'svg') return save(new Blob([text], { type: 'image/svg+xml' }), `${name}.svg`);
    const img = new Image();
    img.onload = () => {
      const cv = document.createElement('canvas');
      cv.width = img.width * 2;
      cv.height = img.height * 2;
      const ctx = cv.getContext('2d')!;
      ctx.scale(2, 2);
      ctx.drawImage(img, 0, 0);
      cv.toBlob((b) => b && save(b, `${name}.png`), 'image/png');
    };
    img.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(text);
  }
}

function save(b: Blob, name: string) {
  const a = document.createElement('a');
  a.href = URL.createObjectURL(b);
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

/** The first fraction f of a polyline. */
function cut(r: Pt[], f: number): Pt[] {
  if (f >= 1) return r;
  const end = along(r, f);
  let total = 0;
  const lens: number[] = [];
  for (let i = 1; i < r.length; i++) {
    const l = Math.hypot(r[i].x - r[i - 1].x, r[i].y - r[i - 1].y);
    lens.push(l);
    total += l;
  }
  let d = f * total;
  const out = [r[0]];
  for (let i = 0; i < lens.length; i++) {
    if (d <= lens[i]) break;
    out.push(r[i + 1]);
    d -= lens[i];
  }
  out.push(end);
  return out;
}

function recLabel(r: LeapRecord, nodes: Map<number, NodeJ>): string {
  const n = nodes.get(r.resume[0]);
  if (r.resume[0] === 0) return 'root';
  return `${n ? n.label : '?'} (node ${r.resume[0]})` + (r.succ ? ` +${r.succ}` : '');
}

export function describeNode(n: NodeJ): string {
  const what: Record<string, string> = {
    root: 'the root: the token starts and ends here',
    num: `number ${n.n}: answers a question with ${n.n}`,
    succ: 'S, the successor: adds one to the answer from its argument',
    iter: 'I, the iterator: asks for the count, then runs the step that many times on the base',
    cnt: 'c, a counter of the iterator: counts the steps on the way in',
    cnt2: 'c′, a counter of the iterator: counts the steps on the way out, and chooses step or base',
    tag: `t node ${n.tag}: saves the iterator state in s[${n.tag}] when the token leaves the iterator (${n.side ?? ''}${n.var ? ', variable ' + n.var : ''}), and restores it when it comes back`,
    tagk: `t node ${n.tag} with a known base count ${n.n} (§5): drops the count when the token leaves and puts it back when it returns; saves nothing`,
  };
  const mux: Record<string, string> = {
    lam: `λ${n.binder ?? ''}: a multiplexer for an abstraction`,
    app: '@: a multiplexer for an application',
    pair: '⟨,⟩: a multiplexer for a pair',
    let: 'let: a multiplexer splitting a pair',
    apply: '@: the iterator applying its step function',
  };
  const ports = n.ports.map((p) => `${p.p}${p.name ? ' (' + p.name + ')' : ''}: ${p.role}`).join('; ');
  return `node ${n.id} — ${n.kind === 'mux' ? mux[n.term] ?? 'multiplexer' : what[n.kind]}\nports: ${ports}`;
}
