// The JSON formats written by linsyst (docs/visualiser-design.md, §5).

export type Port = [number, number];
export type IElem = number | [number, number];
export type DElem = '*' | number;
export type Dir = 'L' | 'R';

export interface Token {
  m: Dir[];
  i: IElem[];
  s: Record<string, IElem[]>;
  d: DElem[];
}

export interface StackChange<T> {
  pop: T[];
  push: T[];
}

export interface Delta {
  m?: StackChange<Dir>;
  i?: StackChange<IElem>;
  s?: Record<string, StackChange<IElem>>;
  d?: StackChange<DElem>;
}

/** A return record of the leaping machine. */
export interface LeapRecord {
  resume: Port;
  m: Dir[];
  i: IElem[];
  s: Record<string, IElem[]>;
  succ: number;
}

export interface Step {
  k: number;
  node?: number;
  in?: number;
  out?: number;
  rule?: string;
  ev?: string[];
  edge: number | null;
  from: Port;
  to: Port;
  delta?: Delta;
  token?: Token;
  records?: LeapRecord[];
  record?: { push: LeapRecord };
  count?: boolean;
  /** In the JSON a leap is called "jump" (linsyst --jump). */
  jump?: { to: Port; record: LeapRecord; add: number };
  rev?: number | null;
}

export interface TraceHeader {
  format: string;
  machine: 'reversible' | 'jump';
  share: boolean;
  net: string;
  snapshotEvery: number;
  maxSteps: number;
  rules: Record<string, string>;
  linkBudget?: number;
}

export interface Footer {
  end: 'root' | 'stuck' | 'fuel' | 'truncated';
  steps: number;
  result?: number;
  token: Token;
  message?: string;
}

export interface Trace {
  header: TraceHeader;
  steps: Step[];
  footer: Footer;
}

export interface PortJ {
  p: number;
  role: string;
  name?: string;
  principal?: boolean;
}

export interface NodeJ {
  id: number;
  kind: 'root' | 'num' | 'succ' | 'mux' | 'iter' | 'cnt' | 'cnt2' | 'tag' | 'tagk';
  label: string;
  term: string;
  path: string;
  ports: PortJ[];
  iterator?: number;
  side?: string;
  var?: string;
  n?: number;
  tag?: number;
  binder?: string;
  binders?: string[];
}

export interface EdgeJ {
  id: number;
  a: Port;
  b: Port;
}

export interface Net {
  format: string;
  options: { placement: string; perIterator: boolean; knownBase: boolean };
  source: { file: string; text: string; main: string; spans: Record<string, [number, number]> };
  nodes: NodeJ[];
  edges: EdgeJ[];
  iterators: { index: number; I: number; c: number; "c'": number; apply: number; tags: number[]; count: number | null }[];
  tags: number;
  digest: string;
}
