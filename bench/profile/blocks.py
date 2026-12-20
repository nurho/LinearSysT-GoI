# A block-counting copy of generated C (profiling only): a counter after
# every label of run_once, written at exit to the file named by $BLOCKS as
# "index count" lines; OUT.c.labels maps an index to its label and line.
# The counts sum to the jumps.
# usage: python3 blocks.py IN.c OUT.c; cc ... OUT.c; BLOCKS=FILE ./a.out
import re, sys
src = open(sys.argv[1]).read().split('\n')
out, labels = [], []
lab = re.compile(r'^(n\d+_\d+|done):')
inrun = False
for ln, line in enumerate(src, 1):
    if line.startswith('static long long run_once'):
        inrun = True
        out.append('static unsigned long long __c[4096];')
    m = lab.match(line) if inrun else None
    if m:
        k = len(labels); labels.append((m.group(1), ln, line))
        line = line[:m.end()] + ' __c[%d]++;' % k + line[m.end():]
    out.append(line)
    if line.startswith('int main(void) {'):
        pass
text = '\n'.join(out)
# dump the counters at exit
dump = ('static void __dump(void) { FILE *f = fopen(getenv("BLOCKS"), "w"); for (int k = 0; k < %d; k++) fprintf(f, "%%d %%llu\\n", k, __c[k]); fclose(f); }\n' % len(labels))
text = text.replace('int main(void) {', dump + 'int main(void) {\n  atexit(__dump);', 1)
open(sys.argv[2], 'w').write(text)
with open(sys.argv[2] + '.labels', 'w') as f:
    for k, (name, ln, line) in enumerate(labels):
        f.write('%d\t%s\t%d\t%s\n' % (k, name, ln, line.strip()))
