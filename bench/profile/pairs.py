# A copy of generated C (profiling only) that counts how often each block
# is followed by each other block. At exit it writes "from to count" lines
# to the file named by $PAIRS; OUT.c.labels lists the blocks by index (the
# first line of each). Then "python3 pairs.py --top PAIRS OUT.c.labels N"
# prints the N most frequent pairs with their share of all jumps.
# At most 255 blocks.
# usage: python3 pairs.py IN.c OUT.c; cc ... OUT.c; PAIRS=FILE ./a.out
import re, sys

if sys.argv[1] == '--top':
    labels = open(sys.argv[3]).read().split('\n')
    rows = [tuple(int(x) for x in l.split()) for l in open(sys.argv[2])]
    tot = sum(c for _, _, c in rows)
    for a, b, c in sorted(rows, key=lambda r: -r[2])[:int(sys.argv[4])]:
        print('%5.1f%%  %s\n        -> %s' % (100.0 * c / tot, labels[a] if a < len(labels) else '(start)', labels[b]))
    sys.exit(0)

src = open(sys.argv[1]).read().split('\n')
out, labels, inrun = [], [], False
lab = re.compile(r'^(n\d+_\d+|done):')
for line in src:
    if line.startswith('static long long run_once'):
        inrun = True
        out.append('static unsigned long long __p[256 * 256]; static int __prev = 255;')
    m = lab.match(line) if inrun else None
    if m:
        k = len(labels)
        assert k < 255, 'too many blocks'
        labels.append(line.strip()[:110])
        line = line[:m.end()] + ' __p[__prev * 256 + %d]++; __prev = %d;' % (k, k) + line[m.end():]
    out.append(line)
text = '\n'.join(out)
dump = ('static void __dump(void) { FILE *f = fopen(getenv("PAIRS"), "w"); '
        'for (int k = 0; k < 256 * 256; k++) if (__p[k]) fprintf(f, "%d %d %llu\\n", k / 256, k % 256, __p[k]); fclose(f); }\n')
text = text.replace('int main(void) {', dump + 'int main(void) {\n  atexit(__dump);', 1)
open(sys.argv[2], 'w').write(text)
open(sys.argv[2] + '.labels', 'w').write('\n'.join(labels))
