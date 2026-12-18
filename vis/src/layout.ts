// Layout of a network with ELK (layered, top to bottom). Each port is
// placed on the side its role says: towards the parent on top, towards
// subterms below, as the paper draws its networks.

import ELK from 'elkjs/lib/elk.bundled.js';
import type { ElkExtendedEdge, ElkNode, ElkPort } from 'elkjs/lib/elk-api';
import type { Net, NodeJ } from './types';

export interface Pt {
  x: number;
  y: number;
}

export interface NodeBox {
  x: number;
  y: number;
  w: number;
  h: number;
  ports: Pt[]; // absolute position of each port
}

export type Direction = 'DOWN' | 'RIGHT';
export type Side = 'N' | 'S' | 'W' | 'E';

export interface Layout {
  dir: Direction;
  width: number;
  height: number;
  nodes: Map<number, NodeBox>;
  /** each edge's route from its end a to its end b */
  edges: Map<number, Pt[]>;
}

export function nodeSize(n: NodeJ): { w: number; h: number } {
  switch (n.kind) {
    case 'root': return { w: 60, h: 30 };
    case 'num': return { w: 40, h: 40 };
    case 'succ': return { w: 40, h: 40 };
    case 'mux': return { w: 50, h: 42 };
    case 'iter': return { w: 44, h: 44 };
    case 'cnt': case 'cnt2': return { w: 48, h: 48 };
    default: return { w: 44, h: 30 };
  }
}

/** Which side of the node a port is drawn on. */
export function portSide(n: NodeJ, p: number): 'NORTH' | 'SOUTH' {
  const role = n.ports[p].role;
  const north: Record<string, string[]> = {
    root: [],
    num: ['parent'],
    succ: ['result'],
    iter: ['parent'],
    cnt: ['to I'],
    cnt2: ['to c'],
    tag: ['inside'],
    tagk: ['inside'],
  };
  if (n.kind === 'mux') {
    if (n.term === 'let') return role === 'pair' ? 'SOUTH' : 'NORTH';
    if (n.term === 'apply') return role === 'step' ? 'SOUTH' : 'NORTH';
    return role === 'parent' ? 'NORTH' : 'SOUTH';
  }
  return (north[n.kind] ?? []).includes(role) ? 'NORTH' : 'SOUTH';
}

/** The side of the drawn node a port is on: towards the parent first. */
export function sideOf(n: NodeJ, p: number, dir: Direction): Side {
  const up = portSide(n, p) === 'NORTH';
  return dir === 'DOWN' ? (up ? 'N' : 'S') : up ? 'W' : 'E';
}

const portId = (n: number, p: number) => `n${n}p${p}`;

export async function layoutNet(net: Net, dir: Direction = 'DOWN', saved?: Map<number, Pt>): Promise<Layout> {
  const elkSide = (n: NodeJ, p: number) => ({ N: 'NORTH', S: 'SOUTH', W: 'WEST', E: 'EAST' })[sideOf(n, p, dir)];
  const elk = new ELK();
  const children: ElkNode[] = net.nodes.map((n) => {
    const { w, h } = nodeSize(n);
    const ports: ElkPort[] = n.ports.map((pt) => ({
      id: portId(n.id, pt.p),
      width: 6,
      height: 6,
      layoutOptions: { 'elk.port.side': elkSide(n, pt.p), 'elk.port.index': String(pt.p) },
    }));
    const pos = saved?.get(n.id);
    return {
      id: `n${n.id}`,
      width: w,
      height: h,
      ports,
      ...(pos ? { x: pos.x, y: pos.y } : {}),
      layoutOptions: { 'elk.portConstraints': 'FIXED_ORDER' },
    };
  });
  const edges: ElkExtendedEdge[] = net.edges.map((e) => ({
    id: `e${e.id}`,
    sources: [portId(e.a[0], e.a[1])],
    targets: [portId(e.b[0], e.b[1])],
  }));
  const graph: ElkNode = {
    id: 'root',
    layoutOptions: {
      'elk.algorithm': 'layered',
      'elk.direction': dir,
      'elk.edgeRouting': 'ORTHOGONAL',
      'elk.layered.spacing.nodeNodeBetweenLayers': '26',
      'elk.layered.spacing.edgeNodeBetweenLayers': '12',
      'elk.spacing.nodeNode': '30',
      'elk.spacing.edgeNode': '16',
      'elk.spacing.edgeEdge': '10',
      'elk.layered.considerModelOrder.strategy': 'NODES_AND_EDGES',
      'elk.layered.crossingMinimization.semiInteractive': 'true',
      'elk.padding': '[top=24,left=24,bottom=24,right=24]',
    },
    children,
    edges,
  };
  const out = await elk.layout(graph);
  const nodes = new Map<number, NodeBox>();
  for (const c of out.children ?? []) {
    const id = Number(c.id.slice(1));
    const ports: Pt[] = [];
    for (const p of c.ports ?? []) {
      const pn = Number(p.id.split('p')[1]);
      ports[pn] = { x: c.x! + p.x! + 3, y: c.y! + p.y! + 3 };
    }
    nodes.set(id, { x: c.x!, y: c.y!, w: c.width!, h: c.height!, ports });
  }
  const routes = new Map<number, Pt[]>();
  for (const e of out.edges ?? []) {
    const id = Number(e.id.slice(1));
    const sec = e.sections?.[0];
    if (!sec) continue;
    routes.set(id, [sec.startPoint, ...(sec.bendPoints ?? []), sec.endPoint].map((p) => ({ x: p.x, y: p.y })));
  }
  // make each route start at end a, whatever ELK reversed
  for (const e of net.edges) {
    const r = routes.get(e.id);
    const a = nodes.get(e.a[0])?.ports[e.a[1]];
    if (!r || !a) continue;
    const d0 = Math.hypot(r[0].x - a.x, r[0].y - a.y);
    const d1 = Math.hypot(r[r.length - 1].x - a.x, r[r.length - 1].y - a.y);
    if (d1 < d0) r.reverse();
  }
  return { dir, width: out.width ?? 400, height: out.height ?? 300, nodes, edges: routes };
}

/** A point at a fraction along a polyline, and the polyline's length. */
export function along(pts: Pt[], f: number): Pt {
  const segs: number[] = [];
  let total = 0;
  for (let i = 1; i < pts.length; i++) {
    const l = Math.hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y);
    segs.push(l);
    total += l;
  }
  let d = Math.max(0, Math.min(1, f)) * total;
  for (let i = 0; i < segs.length; i++) {
    if (d <= segs[i] || i === segs.length - 1) {
      const t = segs[i] ? Math.min(1, d / segs[i]) : 0;
      return { x: pts[i].x + (pts[i + 1].x - pts[i].x) * t, y: pts[i].y + (pts[i + 1].y - pts[i].y) * t };
    }
    d -= segs[i];
  }
  return pts[pts.length - 1];
}
