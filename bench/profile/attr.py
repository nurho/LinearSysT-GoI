# Per-block cost of a traced run: which C block every executed instruction
# of run_once belongs to, from the PC histogram written by trace.py.
#
# A PC belongs to the block whose label (n<node>_<port>:) is the nearest one
# above its C line, taken from atos's inline frame for run_once (main's
# frames are skipped where run_once is inlined into it). A block's
# executions are the largest count of any of its PCs, so its cost per
# execution is its instructions over that. "line0" collects code that the
# compiler merged from several places and gave no line: it is real work
# but cannot be attributed, so the per-block figures are lower bounds.
#
# usage: python3 attr.py BIN PROG.c PCS
#   BIN as for mix.py: built with -g, its object kept, dsymutil run on it.
import re, sys, subprocess, collections

binp, csrc, pcsf = sys.argv[1:4]
start = int(open(pcsf).readline().split()[2], 16)
hist = {int(a): int(b) for a, b in (l.split() for l in open(pcsf) if not l.startswith('#'))}

# the labels of run_once: (line, name, comment)
src = open(csrc).read().split('\n')
lab = re.compile(r'^(n\d+_\d+|done):(.*)')
labels, inrun = [], False
for i, l in enumerate(src, 1):
    if l.startswith('static long long run_once'):
        inrun = True
        labels.append((i, 'entry', ''))
    m = lab.match(l) if inrun else None
    if m:
        labels.append((i, m.group(1), m.group(2).strip()[:70]))
    if inrun and l.startswith('}'):
        labels.append((i, 'after', ''))
        inrun = False

addrs = ['0x%x' % (start + o) for o in sorted(hist)]
out = subprocess.run(['atos', '-o', binp, '-arch', 'arm64', '-l', '0x100000000', '-i'] + addrs,
                     capture_output=True, text=True).stdout
groups = [g.strip().split('\n') for g in out.strip().split('\n\n')]
assert len(groups) == len(addrs), (len(groups), len(addrs))

def line_of(g):
    fr = [x for x in g if x.startswith('run_once ')] or [g[-1]]
    m = re.match(r'^.* \(.*:(\d+)\)', fr[-1])
    return int(m.group(1)) if m else -1

def block_of(ln):
    if ln <= 0:
        return ('line0', '')
    b = ('outside', '')
    for i, name, c in labels:
        if i <= ln:
            b = (name, c)
    return b

total, most, comment = collections.Counter(), collections.Counter(), {}
for o, g in zip(sorted(hist), groups):
    name, c = block_of(line_of(g))
    total[name] += hist[o]
    most[name] = max(most[name], hist[o])
    comment[name] = c
print('%s: %d instructions' % (binp, sum(hist.values())))
print('block    instructions  executions  per execution')
for b, v in total.most_common():
    print('%-8s %12d  %10d  %13.2f  %s' % (b, v, most[b], v / max(1, most[b]), comment[b]))
