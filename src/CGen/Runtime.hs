-- | The C run-time system of "CGen": the token's stacks, the macros the
-- node blocks use, the @-D@ options' code (statistics, the leaping
-- machine's arenas and records, STEADY), and @main@. It is C text, kept
-- here so that "CGen" itself is the translation of the network.
--
-- Where it sits: "CGen" puts 'runtime' before the node blocks and 'mainC'
-- after them. Only the number of s stacks depends on the network. The
-- text is code: the C it produces is compared byte for byte by
-- scripts/semcheck.sh, so the comments here are Haskell comments between
-- the strings, never inside them.
--
-- = Two layouts of the token
--
-- Reversible machine (the default): m, i, d and each s stack are plain
-- arrays with a stack pointer. An entry of i or s is two words, a and b
-- (c₁ and c₂ of a pair; b = NOPAIR marks a bare count).
--
-- Leaping machine (@-DJUMP@): a return record must hold m, i and s as they
-- were when its question was asked (see "Machine.Leap"). Copying them
-- would cost time proportional to their size at every question, so m, i
-- and s are persistent linked stacks instead, and a record holds a
-- pointer to the top of m, one to the top of i, and one to a block holding
-- the top of every s stack. d is not saved in records, so it stays an
-- array.
--
-- * Each stack has its own arena, reserved with mmap (address space only,
--   no memory until used). Cells are allocated by bumping the arena's top.
-- * When a record is pushed ('ASK'), each arena's mark is set to its top:
--   cells below the mark may be shared with a record and must not change.
-- * Copy-on-write: a node that changes the top of i in place (the
--   counters) first calls IOWN, which copies the cell if it is below the
--   mark; SOWN does the same for the block of s-stack tops. m is only
--   pushed and popped, never changed in place, so it needs no copying.
-- * A popped cell above the mark is the arena's top (cells are pushed and
--   popped in stack order) and is given back at once (JFREE).
-- * When a record is popped ('ANSWER'), m, i and s are restored from it
--   and every arena is cut back to its top at the time of the 'ASK':
--   everything allocated since is unreachable from the restored stacks.
--   So no garbage is left, and no collector is needed. Then a computed
--   goto (@goto *r->resume@, a GCC/Clang extension) leaps to the label the
--   record names.
--
-- = Statistics
--
-- * @-DCOUNT@: jumps (every goto, the first one from the root included,
--   so one more than "Machine.Run"'s 'stJumps'), and the heights max m,
--   max i (i alone, unlike the Haskell's 'stMaxI', which adds the s
--   stacks) and max d. With @-DJUMP@ also the leaps (printed as "answer
--   jumps") and max records.
-- * @-DMEMSTATS@, @-DSTACKSPLIT@, @-DWRITESTATS@: see 'runtime'.
module CGen.Runtime
  ( runtime
  , mainC
  ) where

import Data.List (intercalate)

-- | The run-time system: the four stacks of the token and the macros the
-- node blocks use.
--
-- With @-DMEMSTATS@, 'TICK' (run once per jump, i.e. after every step,
-- like 'Machine.measure') also samples the current size of the token:
--
-- * m: one bit per entry (Mackie, Section 5);
-- * i and s: a pair of counters is 2 words, a bare count 1 word;
-- * d: 1 word per entry;
--
-- and keeps the peak of each and of the total (m bits + 64 × words). The
-- total's peak is the largest simultaneous sum, not the sum of the peaks.
-- Node blocks only change the top of i, push it or pop it, so the words of
-- i are kept as prefix sums @pw@ and only the top one or two are recomputed
-- per jump. The words of s are counted by 'SPUSH' and 'SPOP'.
--
-- With @-DSTACKSPLIT@ as well, the report gains a second line: the peak
-- height of i alone in entries, the peak number of entries in all the s
-- stacks together and in i and s together (the Haskell machine's
-- 'stMaxI'), and the peak entries and words of each t node's stack.
--
-- With @-DWRITESTATS@, every write to the token is counted, in the same
-- units as above (m in bits, i, s and d in 64-bit words, a bare count one
-- word and a pair two):
--
-- * pushes: 'MPUSH' (1 bit), 'DPUSH' (1 word), 'IPUSH' (a bare count, 1
--   word), 'SPUSH' (the words of i's top, written to s) and 'SPOP' (the
--   same words written back to i);
-- * in-place updates of a top entry: each counter value a node changes is
--   1 word (c's z writes both words of the new pair; dropping the second
--   word of a pair writes nothing to it, only the marker), and each change
--   of d's top is 1 word.
--
-- Pops only move a stack pointer and are not writes; stack pointers are not
-- counted. At exit it prints, per stack, the words pushed and updated, and
-- the total bytes written (m bits rounded up to bytes, 8 bytes a word).
-- Off, all the counting macros are empty and the code is unchanged.
runtime :: Int -> String
runtime ntags = intercalate "\n"
  [ "#include <stdio.h>"
  , "#include <stdlib.h>"
  , ""
    -- Sizes and constants.
  , "/* Stack sizes in entries; SMAX is the size of each t node's own stack."
  , "   Untouched pages of these arrays are not resident. */"
  , "#ifndef MMAX"
  , "#define MMAX 4096"
  , "#endif"
  , "#ifndef IMAX"
  , "#define IMAX 4096"
  , "#endif"
  , "#ifndef SMAX"
  , "#define SMAX (1 << 16)"
  , "#endif"
  , "#ifndef DMAX"
  , "#define DMAX (1 << 17)"
  , "#endif"
  , "#ifndef REPEAT"
  , "#define REPEAT 1"
  , "#endif"
  , "#define NTAGS " ++ show ntags
  , ""
  , "#define Q (-1LL)          /* the question * on the data stack */"
  , "#define NOPAIR (-1LL)     /* i-stack entry that is a bare count, not a pair */"
  , "#define L 0"
  , "#define R 1"
  , ""
    -- The token's stacks: linked cells in arenas (-DJUMP), or arrays.
  , "#ifdef JUMP"
  , "/* -DJUMP: m, i and s are persistent linked stacks, so that a return"
  , "   record can hold a snapshot of each as one pointer. Each stack has its"
  , "   own arena: m, i, the block of s-stack tops, and one per t node's s"
  , "   stack. A cell is updated in place only if it was allocated after the"
  , "   latest record (at or above that arena's mark); otherwise it is copied"
  , "   first. Within one arena cells are pushed and popped in stack order, so"
  , "   a popped cell above the mark is always the arena's top and is given"
  , "   back at once. Popping a record cuts every arena back to where it was"
  , "   when the record was pushed. So no garbage is left behind. */"
  , "#ifdef STACKSPLIT"
  , "#error \"-DSTACKSPLIT is not supported with -DJUMP\""
  , "#endif"
  , "#ifndef ARENA"
  , "#define ARENA (1L << 30)            /* bytes of address space per arena, reserved, not committed */"
  , "#endif"
  , "#ifndef RMAX"
  , "#define RMAX (1L << 17)                                   /* as DMAX: one record per pending question */"
  , "#endif"
  , "#define NAR (3 + NTAGS)                                    /* arenas: m, i, s tops, s[t] */"
  , "#define AM 0"
  , "#define AI 1"
  , "#define AH 2"
  , "#define AS(t) (3 + (t))"
  , "typedef struct mcell { struct mcell *next; long v; } mcell;         /* 16 bytes */"
  , "typedef struct icell { long long a, b; struct icell *next; } icell; /* 24 bytes; b = NOPAIR: a bare count */"
  , "typedef struct { icell *h[NTAGS]; } sheads;                         /* the tops of the s stacks */"
  , "typedef struct { void *resume; mcell *m; icell *i; sheads *s; long long ns; long mp, ip; long long sw; char *top[NAR]; } jrec;"
  , "#include <sys/mman.h>"
  , "#ifndef MAP_NORESERVE"
  , "#define MAP_NORESERVE 0"
  , "#endif"
  , "static char *arenas[NAR];                          /* mmap'd at the first reset */"
  , "static char *ap[NAR], *mk[NAR];                    /* arena tops; cells below mk are shared */"
  , "static jrec recs[RMAX]; static long rp;           /* the return records */"
  , "static mcell *mtop; static icell *itop; static sheads *stop;"
  , "static long mp, ip;                                /* entries in m and i */"
  , "#else"
  , "static unsigned char ms[MMAX]; static long mp;               /* m: l/r stack  */"
  , "static long long ia[IMAX], ib[IMAX]; static long ip;         /* i: counts / (c1,c2) */"
  , "static long long sa[NTAGS][SMAX], sb[NTAGS][SMAX]; static long sp[NTAGS]; /* s: one stack per t node */"
  , "#endif"
  , "static long long ds[DMAX]; static long dp;                   /* d: data stack */"
  , ""
    -- -DCOUNT: jumps, leaps (ajumps) and stack heights.
  , "#ifdef COUNT"
  , "static unsigned long long jumps, ajumps; static long maxm, maxi, maxd, maxr;"
  , "#define HI(v, m) do { if ((v) > (m)) (m) = (v); } while (0)"
  , "#else"
  , "#define HI(v, m) ((void)0)"
  , "#endif"
  , ""
    -- -DMEMSTATS (and -DSTACKSPLIT, -DSCAP_WORDS): token size after every
    -- jump; TICK, run at every jump, is defined at the end of this part.
  , "#ifdef MEMSTATS"
  , "static long long pw[IMAX + 1];   /* pw[k] = words in i[0..k-1], valid for k <= pwok */"
  , "static long pwok;"
  , "static long long sw;             /* words in all the s stacks */"
  , "static long long pk_m, pk_i, pk_s, pk_d, pk_bits;"
  , "#ifdef JUMP"
  , "static long pk_rp; static long long pk_arena;  /* peak records, peak arena bytes */"
  , "#endif"
  , "#ifdef STACKSPLIT"
  , "static long pk_ip, se, pk_se, pk_ise;            /* i entries; s entries, all stacks */"
  , "static long pk_spt[NTAGS]; static long long swt[NTAGS], pk_swt[NTAGS]; /* per t node */"
  , "#define SPLIT_PUSH(t, w) do { swt[t] += (w); se++; if (sp[t] + 1 > pk_spt[t]) pk_spt[t] = sp[t] + 1; if (swt[t] > pk_swt[t]) pk_swt[t] = swt[t]; } while (0)"
  , "#define SPLIT_POP(t, w) do { swt[t] -= (w); se--; } while (0)"
  , "#define SPLIT_SAMPLE() do { if (ip > pk_ip) pk_ip = ip; if (se > pk_se) pk_se = se; if (ip + se > pk_ise) pk_ise = ip + se; } while (0)"
  , "#else"
  , "#define SPLIT_PUSH(t, w) ((void)0)"
  , "#define SPLIT_POP(t, w) ((void)0)"
  , "#define SPLIT_SAMPLE() ((void)0)"
  , "#endif"
  , "#include <sys/resource.h>"
  , "/* Peak resident set size in KB: ru_maxrss is in bytes on macOS, KB on Linux. */"
  , "static long peak_rss_kb(void) {"
  , "  struct rusage ru; getrusage(RUSAGE_SELF, &ru);"
  , "#ifdef __APPLE__"
  , "  return (long)(ru.ru_maxrss / 1024);"
  , "#else"
  , "  return (long)ru.ru_maxrss;"
  , "#endif"
  , "}"
  , "/* One line, key=value, for scripts: peaks of m (bits), i, s and d (64-bit"
  , "   words) and of the whole token at any one moment (bits and bytes). */"
  , "static void memstats_report(int capped) {"
  , "  fprintf(stderr, \"memstats peak_m_bits=%lld peak_i_words=%lld peak_s_words=%lld \""
  , "                  \"peak_d_words=%lld peak_token_bits=%lld peak_token_bytes=%lld peak_rss_kb=%ld capped=%d\\n\","
  , "          pk_m, pk_i, pk_s, pk_d, pk_bits, (pk_bits + 7) / 8, peak_rss_kb(), capped);"
  , "#ifdef JUMP"
  , "  fprintf(stderr, \"jumpstats peak_records=%ld record_bytes=%ld peak_arena_bytes=%lld\\n\", pk_rp, (long)sizeof(jrec), pk_arena);"
  , "#endif"
  , "#ifdef STACKSPLIT"
  , "  fprintf(stderr, \"stacksplit ntags=%d peak_i_entries=%ld peak_s_entries=%ld peak_is_entries=%ld\", NTAGS, pk_ip, pk_se, pk_ise);"
  , "  for (int t = 0; t < NTAGS; t++) fprintf(stderr, \" s%d_entries=%ld s%d_words=%lld\", t, pk_spt[t], t, pk_swt[t]);"
  , "  fprintf(stderr, \"\\n\");"
  , "#endif"
  , "}"
  , "#ifdef SCAP_WORDS"
  , "#define SCAP() do { if (sw > (SCAP_WORDS)) { if (sw > pk_s) pk_s = sw; memstats_report(1); exit(3); } } while (0)"
  , "#else"
  , "#define SCAP() ((void)0)"
  , "#endif"
  , "#ifdef JUMP"
  , "static inline void mem_sample(void) {   /* i is short: count its words */"
  , "  long long iw = 0;"
  , "  for (icell *c = itop; c; c = c->next) iw += c->b == NOPAIR ? 1 : 2;"
  , "  long long bits = mp + 64 * (iw + sw + dp);"
  , "  if (mp > pk_m) pk_m = mp;"
  , "  if (iw > pk_i) pk_i = iw;"
  , "  if (sw > pk_s) pk_s = sw;"
  , "  if (dp > pk_d) pk_d = dp;"
  , "  if (bits > pk_bits) pk_bits = bits;"
  , "  if (rp > pk_rp) pk_rp = rp;"
  , "  long long ab = 0; for (int x = 0; x < NAR; x++) ab += ap[x] - arenas[x];"
  , "  if (ab > pk_arena) pk_arena = ab;"
  , "}"
  , "#else"
  , "#define IWORDS(k) (ib[k] == NOPAIR ? 1 : 2)"
  , "static inline void mem_sample(void) {"
  , "  long k = (pwok < ip ? pwok : ip) - 1;  /* entries below this are unchanged */"
  , "  if (k < 0) k = 0;"
  , "  for (; k < ip; k++) pw[k + 1] = pw[k] + IWORDS(k);"
  , "  pwok = ip;"
  , "  long long iw = pw[ip], bits = mp + 64 * (iw + sw + dp);"
  , "  if (mp > pk_m) pk_m = mp;"
  , "  if (iw > pk_i) pk_i = iw;"
  , "  if (sw > pk_s) pk_s = sw;"
  , "  if (dp > pk_d) pk_d = dp;"
  , "  if (bits > pk_bits) pk_bits = bits;"
  , "  SPLIT_SAMPLE();"
  , "}"
  , "#endif"
  , "#ifdef COUNT"
  , "#define TICK() (jumps++, mem_sample())"
  , "#else"
  , "#define TICK() mem_sample()"
  , "#endif"
  , "#elif defined(COUNT)"
  , "#define TICK() (jumps++)"
  , "#else"
  , "#define TICK() ((void)0)"
  , "#endif"
  , ""
    -- -DWRITESTATS: writes to the token.
  , "#ifdef WRITESTATS"
  , "/* Writes to the token: m in bits, i/s/d in words; pushed and updated in place. */"
  , "static unsigned long long wm, wip, wiu, ws, wdp, wdu, wa, wr;"
  , "#define WA(n) (wa += (n))"
  , "#define WR(n) (wr += (n))"
  , "#define WM(n) (wm += (n))"
  , "#define WIP(n) (wip += (n))"
  , "#define WIU(n) (wiu += (n))"
  , "#define WS(n) (ws += (n))"
  , "#define WDP(n) (wdp += (n))"
  , "#define WDU(n) (wdu += (n))"
  , "#define WIWORDS(k) (ib[k] == NOPAIR ? 1 : 2)"
  , "static void writestats_report(void) {"
  , "  unsigned long long words = wip + wiu + ws + wdp + wdu;"
  , "  fprintf(stderr, \"writestats m_bits=%llu i_push_words=%llu i_update_words=%llu s_push_words=%llu \""
  , "                  \"d_push_words=%llu d_update_words=%llu total_words=%llu total_bytes=%llu\\n\","
  , "          wm, wip, wiu, ws, wdp, wdu, words, (wm + 7) / 8 + 8 * words);"
  , "#ifdef JUMP"
  , "  fprintf(stderr, \"jumpwrites arena_write_bytes=%llu record_write_bytes=%llu\\n\", wa, wr);"
  , "#endif"
  , "}"
  , "#else"
  , "#define WM(n) ((void)0)"
  , "#define WIP(n) ((void)0)"
  , "#define WIU(n) ((void)0)"
  , "#define WS(n) ((void)0)"
  , "#define WDP(n) ((void)0)"
  , "#define WDU(n) ((void)0)"
  , "#define WA(n) ((void)0)"
  , "#define WR(n) ((void)0)"
  , "#endif"
  , ""
  , "static void fail(const char *what) { fprintf(stderr, \"token machine stuck: %s\\n\", what); exit(2); }"
  , ""
    -- The stack operations the node blocks use: for -DJUMP the arenas,
    -- copy-on-write (IOWN, SOWN), JFREE, and the records (ASK, ANSWER);
    -- otherwise array pushes and pops.
  , "#ifdef JUMP"
  , "static inline void *jalloc(int x, long n) {"
  , "  char *p = ap[x]; ap[x] += n;"
  , "  if (ap[x] > arenas[x] + ARENA) fail(\"arena overflow: raise -DARENA (bytes per arena)\");"
  , "  WA(n); return p;"
  , "}"
  , "/* give back a popped cell that no record shares (it is then the arena's top) */"
  , "#define JFREE(x, c, n) do { if ((char *)(c) >= mk[x] && (char *)(c) + (n) == ap[x]) ap[x] = (char *)(c); } while (0)"
  , "#ifndef SCAP"
  , "#define SCAP() ((void)0)"
  , "#endif"
  , "#define MPUSH(x) do { mcell *c_ = jalloc(AM, sizeof(mcell)); c_->v = (x); c_->next = mtop; mtop = c_; mp++; WM(1); HI(mp, maxm); } while (0)"
  , "static inline long jmpop(void) { mcell *c = mtop; if (!c) fail(\"m underflow\"); long v = c->v; mtop = c->next; mp--; JFREE(AM, c, sizeof(mcell)); return v; }"
  , "#define MPOP() jmpop()"
  , "#define DTOP (ds[dp-1])"
  , "#define DPUSH(x) do { if (dp >= DMAX) fail(\"d overflow: raise -DDMAX\"); ds[dp++] = (x); WDP(1); HI(dp, maxd); } while (0)"
  , "#define DPOP() (ds[--dp])"
  , "#define IPUSH(a_, b_) do { icell *c_ = jalloc(AI, sizeof(icell)); c_->a = (a_); c_->b = (b_); c_->next = itop; itop = c_; WIP((b_) == NOPAIR ? 1 : 2); ip++; HI(ip, maxi); } while (0)"
  , "#define ITA (itop->a)"
  , "#define ITB (itop->b)"
  , "#define IOWN() do { if ((char *)itop < mk[AI]) { icell *c_ = jalloc(AI, sizeof(icell)); *c_ = *itop; itop = c_; } } while (0)"
  , "#define IDROP() do { icell *c_ = itop; itop = c_->next; ip--; JFREE(AI, c_, sizeof(icell)); } while (0)"
  , "#define SOWN() do { if ((char *)stop < mk[AH]) { sheads *h_ = jalloc(AH, sizeof(sheads)); *h_ = *stop; stop = h_; } } while (0)"
  , "#ifdef MEMSTATS"
  , "#define JSW(n) (sw += (n))"
  , "#else"
  , "#define JSW(n) ((void)0)"
  , "#endif"
  , "#define SPUSH(t) do { long long a_ = ITA, b_ = ITB; IDROP(); SOWN(); icell *c_ = jalloc(AS(t), sizeof(icell)); c_->a = a_; c_->b = b_; c_->next = stop->h[t]; stop->h[t] = c_; JSW(b_ == NOPAIR ? 1 : 2); WS(b_ == NOPAIR ? 1 : 2); SCAP(); } while (0)"
  , "#define SPOP(t) do { icell *c_ = stop->h[t]; if (!c_) fail(\"s underflow\"); long long a_ = c_->a, b_ = c_->b; SOWN(); stop->h[t] = c_->next; JFREE(AS(t), c_, sizeof(icell)); JSW(b_ == NOPAIR ? -1 : -2); IPUSH(a_, b_); } while (0)"
  , "/* a question: push a return record; its answer resumes at label lbl */"
  , "#define ASK(lbl) do { if (rp >= RMAX) fail(\"record overflow: raise -DRMAX\"); jrec *r_ = &recs[rp++]; r_->resume = &&lbl; r_->m = mtop; r_->i = itop; r_->s = stop; r_->ns = 0; r_->mp = mp; r_->ip = ip; JSAVE(r_); for (int x_ = 0; x_ < NAR; x_++) r_->top[x_] = mk[x_] = ap[x_]; WR(sizeof(jrec)); HI(rp, maxr); } while (0)"
  , "/* an answer: pop the record, restore m, i and s, add the S nodes the"
  , "   question passed (SHARE_SUCC), cut the arena back and jump */"
  , "#define ANSWER() do { jrec *r_ = &recs[--rp]; mtop = r_->m; itop = r_->i; stop = r_->s; mp = r_->mp; ip = r_->ip; DTOP += r_->ns; JRESTORE(r_); for (int x_ = 0; x_ < NAR; x_++) { ap[x_] = r_->top[x_]; mk[x_] = rp ? recs[rp-1].top[x_] : arenas[x_]; } AJ(); TICK(); goto *r_->resume; } while (0)"
  , "#ifdef MEMSTATS"
  , "#define JSAVE(r) ((r)->sw = sw)"
  , "#define JRESTORE(r) (sw = (r)->sw)"
  , "#else"
  , "#define JSAVE(r) ((void)0)"
  , "#define JRESTORE(r) ((void)0)"
  , "#endif"
  , "#ifdef COUNT"
  , "#define AJ() (ajumps++)"
  , "#else"
  , "#define AJ() ((void)0)"
  , "#endif"
  , "#else"
  , "#define MPUSH(x) do { if (mp >= MMAX) fail(\"m overflow: raise -DMMAX\"); ms[mp++] = (x); WM(1); HI(mp, maxm); } while (0)"
  , "#define MPOP() (mp <= 0 ? (fail(\"m underflow\"), 0) : ms[--mp])"
  , "#define DTOP (ds[dp-1])"
  , "#define DPUSH(x) do { if (dp >= DMAX) fail(\"d overflow: raise -DDMAX\"); ds[dp++] = (x); WDP(1); HI(dp, maxd); } while (0)"
  , "#define DPOP() (ds[--dp])"
  , "#define ITA ia[ip-1]"
  , "#define ITB ib[ip-1]"
  , "#define IOWN() ((void)0)"
  , "#define IDROP() ip--"
  , "#define IPUSH(a, b) do { if (ip >= IMAX) fail(\"i overflow: raise -DIMAX\"); ia[ip] = (a); ib[ip] = (b); WIP((b) == NOPAIR ? 1 : 2); ip++; HI(ip, maxi); } while (0)"
  , "#ifdef MEMSTATS"
  , "#define SPUSH(t) do { if (sp[t] >= SMAX) fail(\"s overflow: raise -DSMAX (per t node)\"); ip--; sa[t][sp[t]] = ia[ip]; sb[t][sp[t]] = ib[ip]; sw += IWORDS(ip); SPLIT_PUSH(t, IWORDS(ip)); WS(WIWORDS(ip)); sp[t]++; SCAP(); } while (0)"
  , "#define SPOP(t) do { if (sp[t] <= 0) fail(\"s underflow\"); sp[t]--; ia[ip] = sa[t][sp[t]]; ib[ip] = sb[t][sp[t]]; sw -= IWORDS(ip); SPLIT_POP(t, IWORDS(ip)); WIP(WIWORDS(ip)); ip++; HI(ip, maxi); } while (0)"
  , "#else"
  , "#define SPUSH(t) do { if (sp[t] >= SMAX) fail(\"s overflow: raise -DSMAX (per t node)\"); ip--; sa[t][sp[t]] = ia[ip]; sb[t][sp[t]] = ib[ip]; WS(WIWORDS(ip)); sp[t]++; } while (0)"
  , "#define SPOP(t) do { if (sp[t] <= 0) fail(\"s underflow\"); sp[t]--; ia[ip] = sa[t][sp[t]]; ib[ip] = sb[t][sp[t]]; WIP(WIWORDS(ip)); ip++; HI(ip, maxi); } while (0)"
  , "#endif"
  , ""
  , "#endif"
  , ""
    -- reset: an empty token before each run (-DREPEAT, -DSTEADY); with
    -- -DJUMP it reserves the arenas the first time.
  , "static void reset(void) {"
  , "#ifdef JUMP"
  , "  mp = 0; ip = 0; dp = 0; rp = 0; mtop = 0; itop = 0;"
  , "  if (!arenas[0]) {"
  , "    char *p = mmap(0, (size_t)NAR * ARENA, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0);"
  , "    if (p == MAP_FAILED) fail(\"cannot reserve the arenas: lower -DARENA\");"
  , "    for (int x = 0; x < NAR; x++) arenas[x] = p + (size_t)x * ARENA;"
  , "  }"
  , "  for (int x = 0; x < NAR; x++) ap[x] = mk[x] = arenas[x];"
  , "  stop = jalloc(AH, sizeof(sheads)); for (int t = 0; t < NTAGS; t++) stop->h[t] = 0;"
  , "#else"
  , "  mp = 0; ip = 0; dp = 0; for (int t = 0; t < NTAGS; t++) sp[t] = 0;"
  , "#endif"
  , "#ifdef MEMSTATS"
  , "  pwok = 0; sw = 0;"
  , "#ifdef STACKSPLIT"
  , "  se = 0; for (int t = 0; t < NTAGS; t++) swt[t] = 0;"
  , "#endif"
  , "#endif"
  , "}"
  , ""
  ]

-- | @main@: run the program once (or @-DREPEAT@ times, or for STEADY
-- seconds with @-DSTEADY@), print the result on stdout and the statistics
-- on stderr.
mainC :: String
mainC = intercalate "\n"
  [ "#ifdef STEADY"
  , "#include <time.h>"
  , "static double now(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return ts.tv_sec + ts.tv_nsec * 1e-9; }"
  , "static int steady_main(double secs) {"
  , "  double warm = getenv(\"WARMUP\") ? atof(getenv(\"WARMUP\")) : 0, t = now();"
  , "  long long r = 0; long reps = 0;"
  , "  while (now() - t < warm) r = run_once();"
  , "  double t0 = now(), t1;"
  , "  do { r = run_once(); reps++; t1 = now(); } while (t1 - t0 < secs);"
  , "  printf(\"result=%lld reps=%ld seconds=%.6f warmup=%.3f t_start=%.6f t_end=%.6f\\n\", r, reps, t1 - t0, warm, t0, t1);"
  , "  return 0;"
  , "}"
  , "#endif"
  , "int main(void) {"
  , "#ifdef STEADY"
  , "  if (getenv(\"STEADY\")) return steady_main(atof(getenv(\"STEADY\")));"
  , "#endif"
  , "  long long result = 0;"
  , "  for (long r = 0; r < REPEAT; r++) result = run_once();"
  , "  printf(\"%lld\\n\", result);"
  , "#ifdef COUNT"
  , "  fprintf(stderr, \"jumps %llu  max m %ld  max i %ld  max d %ld\\n\", jumps, maxm, maxi, maxd);"
  , "#ifdef JUMP"
  , "  fprintf(stderr, \"answer jumps %llu  max records %ld\\n\", ajumps, maxr);"
  , "#endif"
  , "#endif"
  , "#ifdef MEMSTATS"
  , "  memstats_report(0);"
  , "#endif"
  , "#ifdef WRITESTATS"
  , "  writestats_report();"
  , "#endif"
  , "  return 0;"
  , "}"
  ]
