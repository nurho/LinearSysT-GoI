# A counting copy of generated -DJUMP C (profiling only): arena cells
# allocated per stack, copy-on-write copies of i and of the s heads, cells
# given back at once by JFREE (or not), pops of m and i below the top
# record's saved height, and asks and answers. Printed on stderr at exit.
# usage: python3 events.py PROG.c OUT.c; cc -O2 -DSHARE_SUCC -DJUMP OUT.c
import sys
p, out = sys.argv[1], sys.argv[2]
s = open(p).read()
def rep(old, new):
    global s
    assert s.count(old) == 1, old[:60]
    s = s.replace(old, new)
rep('static inline void *jalloc(int x, long n) {', 'static unsigned long long c_alloc[64], c_iown, c_sown, c_free, c_nofree, c_mbelow, c_ibelow, c_ask, c_ans;\nstatic inline void *jalloc(int x, long n) {\n  c_alloc[x < 3 ? x : 3]++;')
rep('#define JFREE(x, c, n) do { if ((char *)(c) >= mk[x] && (char *)(c) + (n) == ap[x]) ap[x] = (char *)(c); } while (0)',
    '#define JFREE(x, c, n) do { if ((char *)(c) >= mk[x] && (char *)(c) + (n) == ap[x]) { ap[x] = (char *)(c); c_free++; } else c_nofree++; } while (0)')
rep('long v = c->v; mtop = c->next; mp--;', 'long v = c->v; if (rp && mp <= recs[rp-1].mp) c_mbelow++; mtop = c->next; mp--;')
rep('#define IOWN() do { if ((char *)itop < mk[AI]) {', '#define IOWN() do { if ((char *)itop < mk[AI]) { c_iown++;')
rep('#define SOWN() do { if ((char *)stop < mk[AH]) {', '#define SOWN() do { if ((char *)stop < mk[AH]) { c_sown++;')
rep('#define IDROP() do { icell *c_ = itop;', '#define IDROP() do { if (rp && ip <= recs[rp-1].ip) c_ibelow++; icell *c_ = itop;')
rep('jrec *r_ = &recs[rp++];', 'jrec *r_ = &recs[rp++]; c_ask++;')
rep('#define ANSWER() do { jrec *r_ = &recs[--rp];', '#define ANSWER() do { c_ans++; jrec *r_ = &recs[--rp];')
rep('  printf("%lld\\n", result);', '  printf("%lld\\n", result);\n  fprintf(stderr, "cow alloc m=%llu i=%llu sheads=%llu scells=%llu iown_copies=%llu sown_copies=%llu freed=%llu not_freed=%llu m_pops_below_record=%llu i_pops_below_record=%llu asks=%llu answers=%llu\\n", c_alloc[0], c_alloc[1], c_alloc[2], c_alloc[3], c_iown, c_sown, c_free, c_nofree, c_mbelow, c_ibelow, c_ask, c_ans);')
open(out, 'w').write(s)
