# The instruction mix of a traced run, per jump.
#
# Reads the PC histogram written by trace.py and classifies every executed
# instruction of run_once by its opcode (load, store, conditional branch,
# a check = a conditional branch to a fail path, ...) and by the inlined
# helper it came from (jmpop = popping m, jalloc = allocating an arena
# cell; "-" = code of the blocks themselves), using the disassembly and
# atos's inline frames. With --leaps L it also estimates the cost of one
# leap from the instructions on the C lines that hold ASK( and ANSWER().
#
# usage: python3 mix.py BIN PROG.c PCS JUMPS [--leaps L]
#   BIN must be built with -g, its object kept, and dsymutil run on it.
import re, sys, subprocess, collections

binp, csrc, pcsf, jumps = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
leaps = int(sys.argv[6]) if len(sys.argv) > 6 and sys.argv[5] == '--leaps' else None

hdr = open(pcsf).readline().split()
start = int(hdr[2], 16)
hist = {int(a): int(b) for a, b in (l.split() for l in open(pcsf) if not l.startswith('#'))}

# the traced function's instructions, by offset from its start
dis = subprocess.run(['objdump', '-d', '--no-show-raw-insn', binp], capture_output=True, text=True).stdout
ins, inside = {}, False
for line in dis.split('\n'):
    m = re.match(r'^([0-9a-f]+) <.*>:$', line)
    if m:
        inside = int(m.group(1), 16) == start
        continue
    if inside:
        m = re.match(r'^\s*([0-9a-f]+):\s+(\S+)\s*(.*)$', line)
        if m:
            ins[int(m.group(1), 16) - start] = (m.group(2), m.group(3))
offs = sorted(ins)

# fail paths: code never executed that reaches a call within 8 instructions,
# or any target outside the function (clang outlines them as *.cold.*)
failpath = set()
for i, o in enumerate(offs):
    if o in hist:
        continue
    for j in range(i, min(i + 8, len(offs))):
        if offs[j] in hist:
            break
        if ins[offs[j]][0] == 'bl':
            failpath.add(o)
            break
        if ins[offs[j]][0] in ('b', 'br', 'ret'):
            break

def is_check_branch(o):
    op, a = ins[o]
    if not (op.startswith('b.') or op in ('cbz', 'cbnz', 'tbz', 'tbnz')):
        return False
    m = re.search(r'0x([0-9a-f]+)', a)
    t = int(m.group(1), 16) - start if m else None
    return t is None or t < 0 or t > offs[-1] or t in failpath

def kind(o):
    op, a = ins[o]
    if op.startswith('b.') or op in ('cbz', 'cbnz', 'tbz', 'tbnz'):
        return 'check: branch to fail' if is_check_branch(o) else 'conditional branch'
    if op == 'b': return 'goto (b)'
    if op in ('br', 'blr'): return 'computed goto (br)'
    if op.startswith('ld'): return 'load'
    if op.startswith('st'): return 'store'
    if op in ('cmp', 'cmn', 'tst', 'ccmp', 'ccmn'):
        i = offs.index(o)
        return 'check: compare' if i + 1 < len(offs) and is_check_branch(offs[i + 1]) else 'compare'
    if op in ('adrp', 'adr'): return 'address of a global (adrp)'
    if op in ('csel', 'csinc', 'cset', 'cinc', 'csetm'): return 'select'
    return 'other ALU (add, mov, ...)'

# inline frames of every executed address: innermost helper, outermost line
addrs = ['0x%x' % (start + o) for o in sorted(hist)]
out = subprocess.run(['atos', '-o', binp, '-arch', 'arm64', '-l', '0x100000000', '-i'] + addrs,
                     capture_output=True, text=True).stdout
groups = [g.strip().split('\n') for g in out.strip().split('\n\n')]
assert len(groups) == len(addrs), (len(groups), len(addrs))
def frame(s):
    m = re.match(r'^(\S+) \(in .*\) \(.*:(\d+)\)', s)
    return (m.group(1), int(m.group(2))) if m else (s, -1)
helper, line = {}, {}
traced_fn = None
for o, g in zip(sorted(hist), groups):
    fr = [frame(x) for x in g]
    traced_fn = traced_fn or fr[-1][0]
    helper[o] = fr[0][0] if len(fr) > 1 else '-'
    line[o] = fr[-1][1]

k, h = collections.Counter(), collections.Counter()
for o, c in hist.items():
    k[kind(o)] += c
    h[helper[o]] += c
tot = sum(hist.values())
print('%s: %d instructions, %d jumps, %.2f per jump' % (binp, tot, jumps, tot / jumps))
print('  by kind (per jump):')
for a, b in k.most_common(): print('    %-28s %5.2f' % (a, b / jumps))
print('  by inlined helper (per jump):')
for a, b in h.most_common(): print('    %-28s %5.2f' % (a, b / jumps))
if leaps:
    src = open(csrc).read().split('\n')
    ask = sum(c for o, c in hist.items() if line[o] > 0 and 'ASK(' in src[line[o] - 1])
    ans = sum(c for o, c in hist.items() if line[o] > 0 and 'ANSWER()' in src[line[o] - 1])
    zero = sum(c for o, c in hist.items() if line[o] == 0 and c <= 2 * leaps)
    print('  per leap: %.0f on ASK lines, %.0f on ANSWER lines, %.0f in merged code without a line run at most twice per leap'
          % (ask / leaps, ans / leaps, zero / leaps))
