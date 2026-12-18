// The talk examples, exported by gen-examples.sh and bundled into the page.

import succ3Net from '../data/succ3.net.json?raw';
import succ3Rev from '../data/succ3.rev.ndjson?raw';
import succ3Leap from '../data/succ3.leap.ndjson?raw';
import iter2Net from '../data/iter2.net.json?raw';
import iter2Rev from '../data/iter2.rev.ndjson?raw';
import iter2Leap from '../data/iter2.leap.ndjson?raw';
import twotwoNet from '../data/twotwo.net.json?raw';
import twotwoRev from '../data/twotwo.rev.ndjson?raw';
import twotwoLeap from '../data/twotwo.leap.ndjson?raw';
import mult23Net from '../data/mult23.net.json?raw';
import mult23Rev from '../data/mult23.rev.ndjson?raw';
import mult23Leap from '../data/mult23.leap.ndjson?raw';
import ack23Net from '../data/ack23.net.json?raw';
import ack23Rev from '../data/ack23.rev.ndjson?raw';
import ack23Leap from '../data/ack23.leap.ndjson?raw';

export interface Example {
  id: string;
  title: string;
  note: string;
  net: string;
  rev: string;
  leap: string;
}

export const EXAMPLES: Example[] = [
  { id: 'succ3', title: '(λx.Sx) 3', note: 'Mackie 2017, §3: the first trace (edges a b c d b e e b d c b a)', net: succ3Net, rev: succ3Rev, leap: succ3Leap },
  { id: 'iter2', title: 'iter 2 (λx.Sx) 3', note: 'Mackie 2017, §3: the second trace, through an iterator', net: iter2Net, rev: iter2Rev, leap: iter2Leap },
  { id: 'twotwo', title: 'two two (λx.Sx) 0', note: 'A Church numeral applied to a Church numeral: 2² = 4', net: twotwoNet, rev: twotwoRev, leap: twotwoLeap },
  { id: 'mult23', title: 'mult 2 3', note: 'The step (add n) has a free variable n: a t node saves the iterator state when the token leaves, and restores it when it comes back', net: mult23Net, rev: mult23Rev, leap: mult23Leap },
  { id: 'ack23', title: 'ack 2 3', note: 'Ackermann: the reversible machine walks every answer back; the leaping machine leaps', net: ack23Net, rev: ack23Rev, leap: ack23Leap },
];
