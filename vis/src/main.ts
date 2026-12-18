// The page: pick a program, show one machine or both, and play, step and
// scrub through the run. A "jump" is a move of the token along an edge; a
// "leap" is the leaping machine's shortcut back to the node that asked a
// question, and counts as one jump.

import './style.css';
import { EXAMPLES, type Example } from './examples';
import { layoutNet, type Layout } from './layout';
import { Pane } from './pane';
import { Links, parseNet, parseTrace, Replay } from './trace';
import type { Net } from './types';

type Mode = 'rev' | 'leap' | 'side';

interface Loaded {
  ex: Example;
  net: Net;
  layouts: Layout[]; // top to bottom, and left to right
  rev: Replay;
  leap: Replay;
  links: Links;
}

const $ = <T extends HTMLElement>(id: string) => document.getElementById(id) as T;

const app = {
  loaded: null as Loaded | null,
  mode: 'side' as Mode,
  x: 0, // position, in jumps of the driving machine (the reversible one when linked)
  playing: false,
  speed: 4,
  tween: null as null | { from: number; to: number; t0: number; dur: number },
  panes: [] as Pane[],
  breakpoints: new Set<number>(),
  lastFrame: 0,
  drawn: '',
};

// loading --------------------------------------------------------------------

async function load(ex: Example) {
  const net = parseNet(ex.net);
  const rev = new Replay(parseTrace(ex.rev));
  const leap = new Replay(parseTrace(ex.leap));
  for (const r of [rev, leap]) if (r.trace.header.net !== net.digest) throw new Error(`${ex.id}: a trace was made from another network`);
  const layouts = await Promise.all([layoutNet(net, 'DOWN'), layoutNet(net, 'RIGHT')]);
  app.loaded = { ex, net, layouts, rev, leap, links: new Links(leap, rev) };
  app.breakpoints.clear();
  $('example-note').textContent = ex.note;
  buildPanes();
}

function driver(): Replay {
  const L = app.loaded!;
  return app.mode === 'leap' ? L.leap : L.rev;
}

function buildPanes() {
  const L = app.loaded!;
  const host = $('panes');
  host.replaceChildren();
  host.className = app.mode === 'side' ? 'side' : 'single';
  app.panes = [];
  // the direction that draws the network larger in the space a pane has
  const rows = app.mode === 'side' ? 2 : 1;
  const w = host.clientWidth - 20 - (document.body.classList.contains('large') ? 400 : 330);
  const h = (host.clientHeight - 10 * (rows + 1)) / rows - 40;
  const scale = (l: Layout) => Math.min(w / l.width, h / l.height);
  const layout = L.layouts.reduce((a, b) => (scale(b) > scale(a) * 1.05 ? b : a));
  if (app.mode !== 'leap') app.panes.push(new Pane(host, 'The reversible machine', L.net, layout, L.rev));
  if (app.mode !== 'rev') app.panes.push(new Pane(host, 'The leaping machine', L.net, layout, L.leap));
  for (const p of app.panes) {
    p.onNodeClick = (id) => {
      if (app.breakpoints.has(id)) app.breakpoints.delete(id);
      else app.breakpoints.add(id);
      app.panes.forEach((q) => q.setBreakpoints(app.breakpoints));
    };
    p.setPortNames(($('portnames') as HTMLInputElement).checked);
    p.setBreakpoints(app.breakpoints);
  }
  const scrub = $('scrub') as HTMLInputElement;
  scrub.max = String(driver().last);
  ($('goto') as HTMLInputElement).max = String(driver().last);
  document.querySelectorAll<HTMLButtonElement>('#modes button').forEach((b) => b.classList.toggle('on', b.dataset.mode === app.mode));
  app.drawn = '';
  draw();
}

function setMode(m: Mode) {
  const L = app.loaded!;
  const at = Math.round(app.x);
  // keep the same point of the computation
  if (app.mode === 'leap' && m !== 'leap') app.x = L.links.toRev[at] ?? 0;
  else if (app.mode !== 'leap' && m === 'leap') app.x = L.links.toLeap[at] ?? 0;
  app.mode = m;
  app.tween = null;
  buildPanes();
}

// drawing --------------------------------------------------------------------

const kOf = (x: number) => (x <= 1e-9 ? 0 : Math.ceil(x - 1e-9));
const pOf = (x: number, k: number) => (k === 0 ? 1 : Math.min(1, Math.max(0, x - (k - 1))));

function draw() {
  const L = app.loaded;
  if (!L) return;
  // above 60 jumps a second the token is drawn at the end of each edge
  const x = app.playing && app.speed > 60 && !app.tween ? Math.floor(app.x) : app.x;
  const key = `${app.mode}:${x.toFixed(3)}`;
  if (key === app.drawn) return;
  app.drawn = key;
  const k = kOf(x);
  const p = pOf(x, k);
  if (app.mode === 'rev' || app.mode === 'leap') {
    app.panes[0].show(k, p);
  } else {
    const [rp, lp] = app.panes;
    rp.show(k, p);
    const kl = L.links.toLeap[k] ?? 0;
    const from = kl === 0 ? 0 : (L.links.toRev[kl - 1] ?? 0);
    const pl = kl === 0 ? 1 : Math.min(1, Math.max(0, x - from));
    lp.show(kl, pl);
    const until = L.links.toRev[kl];
    if (until !== null && until !== undefined && until > k && L.leap.steps[kl].jump && x - from >= 1) {
      const togo = until - k;
      lp.setNote({ kind: 'walking', text: `Leapt back in one jump. The reversible machine is still walking the answer back: ${togo.toLocaleString()} jump${togo === 1 ? '' : 's'} to go.` });
    } else if (until === null || until === undefined) {
      lp.setNote({ kind: 'info', text: 'Not linked to the reversible machine beyond this jump (the reversible run is too long to search).' });
    } else lp.setNote(null);
  }
  const last = driver().last;
  ($('scrub') as HTMLInputElement).value = String(Math.round(app.x));
  const gotoEl = $('goto') as HTMLInputElement;
  if (document.activeElement !== gotoEl) gotoEl.value = String(Math.round(app.x));
  const ft = driver().trace.footer;
  $('pos').textContent = app.mode === 'side'
    ? `jumps: reversible ${k.toLocaleString()} · leaping ${(L.links.toLeap[k] ?? 0).toLocaleString()}`
    : `${Math.round(app.x).toLocaleString()} of ${last.toLocaleString()} jumps` + (ft.end === 'truncated' ? ' (trace cut off)' : '');
  ($('play') as HTMLButtonElement).textContent = app.playing ? '❚❚' : '▶';
  drawSource();
}

function drawSource() {
  const L = app.loaded!;
  const src = L.net.source;
  const box = $('source');
  const node = app.panes[0].node;
  const span = node ? src.spans[node.path] : undefined;
  box.replaceChildren();
  const head = document.createElement('div');
  head.className = 'source-head';
  const ft = driver().trace.footer;
  head.textContent = `${src.file} · result ${ft.result ?? '–'} · ${ft.end === 'truncated' ? 'trace cut off at ' + driver().last.toLocaleString() + ' jumps' : ''}`;
  head.textContent = head.textContent.replace(/ · $/, '');
  box.appendChild(head);
  const code = document.createElement('code');
  code.title = 'The program as compiled (definitions inlined); the subterm of the node that just fired is highlighted';
  if (span) {
    code.append(src.main.slice(0, span[0]));
    const m = document.createElement('mark');
    m.textContent = src.main.slice(span[0], span[1]);
    code.append(m, src.main.slice(span[1]));
  } else code.textContent = src.main;
  box.appendChild(code);
}

// playing ------------------------------------------------------------------------

function frame(t: number) {
  const dt = app.lastFrame ? (t - app.lastFrame) / 1000 : 0;
  app.lastFrame = t;
  const last = app.loaded ? driver().last : 0;
  if (app.tween) {
    const f = Math.min(1, (t - app.tween.t0) / app.tween.dur);
    app.x = app.tween.from + (app.tween.to - app.tween.from) * f;
    if (f >= 1) app.tween = null;
  } else if (app.playing && app.loaded) {
    const before = app.x;
    app.x = Math.min(last, app.x + dt * app.speed);
    // stop at a breakpoint: a jump whose node is marked
    if (app.breakpoints.size) {
      const steps = driver().steps;
      for (let k = Math.floor(before) + 1; k <= Math.floor(app.x); k++) {
        const s = steps[k];
        if (s.node !== undefined && app.breakpoints.has(s.node)) {
          app.x = k;
          app.playing = false;
          break;
        }
      }
    }
    if (app.x >= last) app.playing = false;
  }
  draw();
  requestAnimationFrame(frame);
}

function goTo(x: number, animate = false) {
  const last = driver().last;
  x = Math.max(0, Math.min(last, x));
  if (animate) app.tween = { from: app.x, to: x, t0: performance.now(), dur: Math.min(380, 900 / Math.max(1, app.speed)) };
  else {
    app.tween = null;
    app.x = x;
  }
}

function stepBy(d: number) {
  app.playing = false;
  const base = app.tween ? app.tween.to : app.x;
  const target = d > 0 ? Math.floor(base + 1e-9) + d : Math.ceil(base - 1e-9) + d;
  goTo(target, true);
}

function nextEvent(dir: 1 | -1) {
  app.playing = false;
  const r = driver();
  const k = Math.round(app.x);
  const cands = (['ask', 'answer'] as const).map((e) => (dir > 0 ? r.next(k, e) : r.prev(k, e))).filter((i) => i >= 0);
  if (!cands.length) return;
  goTo(dir > 0 ? Math.min(...cands) : Math.max(...cands));
}

// the page ---------------------------------------------------------------------------

function legend() {
  const box = $('legend');
  box.innerHTML = `
    <h3>Legend</h3>
    <div class="lg"><svg viewBox="0 0 30 24"><circle cx="15" cy="12" r="10" class="lg-shape"/><text x="15" y="16">3</text></svg> number n: answers a question with n</div>
    <div class="lg"><svg viewBox="0 0 30 24"><circle cx="15" cy="12" r="10" class="lg-shape"/><text x="15" y="16">S</text></svg> successor S</div>
    <div class="lg"><svg viewBox="0 0 30 24"><polygon points="15,2 28,22 2,22" class="lg-shape"/><text x="15" y="19">λ</text></svg> multiplexer (λ, @ application, ⟨,⟩ pair, let); the point is its principal port •, l and r its other ports</div>
    <div class="lg"><svg viewBox="0 0 30 24"><rect x="5" y="2" width="20" height="20" rx="2" class="lg-shape it"/><text x="15" y="16">I</text></svg> iterator I</div>
    <div class="lg"><svg viewBox="0 0 30 24"><polygon points="15,1 27,12 15,23 3,12" class="lg-shape it"/><text x="15" y="16">c</text></svg> counters c and c′ of an iterator (ports K, A, S and K, R, B)</div>
    <div class="lg"><svg viewBox="0 0 30 24"><rect x="2" y="5" width="26" height="14" rx="4" class="lg-shape t"/><text x="15" y="16">t₀</text></svg> t node: saves the iterator state in its stack s when the token leaves the iterator, restores it on return</div>
    <div class="lg"><svg viewBox="0 0 30 24"><circle cx="15" cy="12" r="7" fill="#2563eb"/></svg> the token carrying a question (∗ on top of d)</div>
    <div class="lg"><svg viewBox="0 0 30 24"><circle cx="15" cy="12" r="7" fill="#ea580c"/></svg> the token carrying an answer (a number on top of d)</div>
    <div class="lg"><svg viewBox="0 0 30 24"><path d="M2 20 Q15 -6 28 20" fill="none" stroke="#9333ea" stroke-width="2.5" stroke-dasharray="5 4"/></svg> a leap</div>
    <p><b>jump</b>: one move of the token along an edge (Mackie's term); the counters count jumps.
    <b>leap</b>: the leaping machine's shortcut: an answer leaps straight back to the node that asked its question, instead of retracing the path; each leap counts as one jump.</p>
    <p><b>The reversible machine</b> runs every rule backwards as well as forwards. <b>The leaping machine</b> keeps a record for each question and leaps; it cannot run backwards, so stepping back across a leap replays from a snapshot.</p>
    <p>Stacks are shown top first (on the left). The highlighted cells are what the last jump pushed. Click a node to set a breakpoint; drag to pan, scroll to zoom, double-click to fit.</p>
    <p>Keys: space play/pause · ← → step · shift ← → previous/next question or answer · Home End · T large type · F full screen</p>`;
}

function init() {
  const sel = $('example') as HTMLSelectElement;
  for (const ex of EXAMPLES) {
    const o = document.createElement('option');
    o.value = ex.id;
    o.textContent = ex.title;
    sel.appendChild(o);
  }
  const params = new URLSearchParams(location.search);
  const start = EXAMPLES.find((e) => e.id === params.get('example')) ?? EXAMPLES[0];
  sel.value = start.id;
  const m = params.get('mode');
  if (m === 'rev' || m === 'leap' || m === 'side') app.mode = m;
  const speedEl = $('speed') as HTMLInputElement;
  const setSpeed = () => {
    app.speed = 0.5 * Math.pow(10, (+speedEl.value / 100) * 3);
    $('speed-val').textContent = `${app.speed < 10 ? app.speed.toFixed(1) : Math.round(app.speed)} jumps/s`;
  };
  if (params.get('speed')) speedEl.value = String(Math.round((Math.log10(+params.get('speed')! / 0.5) / 3) * 100));
  setSpeed();
  speedEl.oninput = setSpeed;
  if (params.get('large')) ($('large') as HTMLInputElement).checked = true;
  document.body.classList.toggle('large', ($('large') as HTMLInputElement).checked);

  sel.onchange = async () => {
    app.playing = false;
    app.x = 0;
    await load(EXAMPLES.find((e) => e.id === sel.value)!);
  };
  document.querySelectorAll<HTMLButtonElement>('#modes button').forEach((b) => (b.onclick = () => setMode(b.dataset.mode as Mode)));
  $('first').onclick = () => { app.playing = false; goTo(0); };
  $('last').onclick = () => { app.playing = false; goTo(driver().last); };
  $('back').onclick = () => stepBy(-1);
  $('fwd').onclick = () => stepBy(1);
  $('play').onclick = () => togglePlay();
  $('next-ev').onclick = () => nextEvent(1);
  $('prev-ev').onclick = () => nextEvent(-1);
  const scrub = $('scrub') as HTMLInputElement;
  scrub.oninput = () => { app.playing = false; goTo(+scrub.value); };
  const gotoEl = $('goto') as HTMLInputElement;
  gotoEl.onchange = () => { app.playing = false; goTo(+gotoEl.value); };
  ($('portnames') as HTMLInputElement).onchange = (e) => app.panes.forEach((p) => p.setPortNames((e.target as HTMLInputElement).checked));
  ($('large') as HTMLInputElement).onchange = (e) => document.body.classList.toggle('large', (e.target as HTMLInputElement).checked);
  $('legend-btn').onclick = () => $('legend').classList.toggle('hidden');
  legend();
  document.addEventListener('keydown', (e) => {
    if ((e.target as HTMLElement).tagName === 'INPUT' && (e.target as HTMLInputElement).type === 'number') return;
    if (e.key === ' ') { e.preventDefault(); togglePlay(); }
    else if (e.key === 'ArrowRight') { e.preventDefault(); e.shiftKey ? nextEvent(1) : stepBy(1); }
    else if (e.key === 'ArrowLeft') { e.preventDefault(); e.shiftKey ? nextEvent(-1) : stepBy(-1); }
    else if (e.key === 'Home') { app.playing = false; goTo(0); }
    else if (e.key === 'End') { app.playing = false; goTo(driver().last); }
    else if (e.key === 't' || e.key === 'T') { const c = $('large') as HTMLInputElement; c.checked = !c.checked; document.body.classList.toggle('large', c.checked); }
    else if (e.key === 'f' || e.key === 'F') { document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen(); }
  });
  load(start).then(() => {
    const at = params.get('at');
    if (at) goTo(+at);
    if (params.get('back')) {
      // step back one jump once the position is drawn (for demonstrations)
      draw();
      goTo(Math.round(app.x) - 1);
      draw();
    }
    document.body.dataset.ready = '1';
  }).catch((e) => {
    $('panes').textContent = String(e);
    document.body.dataset.ready = 'error';
  });
  requestAnimationFrame(frame);
}

function togglePlay() {
  if (!app.loaded) return;
  if (!app.playing && app.x >= driver().last) app.x = 0;
  app.playing = !app.playing;
  app.tween = null;
}

init();
