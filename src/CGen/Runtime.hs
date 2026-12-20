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
  , Stacks (..)
  , runtimeWith
  , mainC
  , mainCWith
  ) where

import Data.List (intercalate, isPrefixOf)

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
runtime ntags = intercalate "\n" (runtimeLines ntags)

-- | The lines of 'runtime'.
runtimeLines :: Int -> [String]
runtimeLines ntags =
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

-- = Code-generation options for the leaping machine (@linsyst c --opt=…@)

-- | How the leaping machine (@-DJUMP@) keeps m, i and s. The reversible
-- machine (no @-DJUMP@) is the same in every variant.
--
-- * 'Persistent' (the default): linked cells in arenas, copy-on-write; a
--   record holds a pointer to each stack ('runtime').
-- * 'Heights' (@--opt=heights@): arrays, as in the reversible machine; a
--   record holds their heights, and an undo log keeps every entry that is
--   popped or changed below what a live record saw. Three switches go with
--   it:
--
--     - 'hRegs' (@regs@): the heights of m, i and d, the watermarks of m
--       and i, the numbers of records and undo entries, the top of d and
--       the top entry of i are local variables of @run_once@. The s
--       stacks' heights and watermarks are locals only if there is one t
--       node: a leap copies all of them, and with several (church16 has 8)
--       the copying into and out of locals costs more than they save.
--     - 'hGuard' (@guard@): no overflow checks on m, i, d and s; each of
--       these arrays ends at a page boundary followed by an inaccessible
--       guard page, and a signal handler turns the fault into the same
--       message and exit status as the check. The underflow check on m
--       goes too: d and i are unchecked in every variant, and m does not
--       underflow on checked programs either (no test reaches that check).
--       The s underflow check stays (a checked program reaches it with
--       @--per-iterator@), and so do the rare checks on the records and
--       the undo log.
--     - 'hFuse' (@fuse@): the counter of fused jumps and its report; the
--       fused blocks themselves are written by "CGen".
--
-- Why the undo log gives exactly the stacks a question saw. Each stack has
-- a watermark: below it, every entry is as all live records saw it. A
-- push writes at the stack's height, which is never below the watermark,
-- so it needs no care. A pop below the watermark, or a change in place to
-- the top of i below it, first saves the entry in the log and lowers the
-- watermark to it, so each entry is saved at most once per record. A
-- question (ASK) saves the heights, the watermarks and the log's length in
-- its record and raises the watermarks to the heights. Its answer
-- (ANSWER) undoes the log back to that length, newest first, and restores
-- the heights and watermarks. Entries an older record needs above the new
-- record's heights were saved in the older record's part of the log when
-- they were popped, so nesting is safe.
data Stacks
  = Persistent
  | Heights { hRegs :: Bool, hGuard :: Bool, hFuse :: Bool }
  deriving (Eq, Show)

-- | The run-time system for a variant. 'Persistent' is 'runtime' itself;
-- the others replace only code inside @#ifdef JUMP@, so the reversible
-- machine's C is the same.
runtimeWith :: Stacks -> Int -> String
runtimeWith Persistent ntags = runtime ntags
runtimeWith v ntags = intercalate "\n" (swapLines (runtimeLines ntags) (jumpChunks v ntags))

-- | 'mainC' for a variant: with 'hFuse', @-DJUMP -DCOUNT@ also prints the
-- fused jumps and the blocks executed.
mainCWith :: Stacks -> String
mainCWith v@Heights{} | hFuse v = intercalate "\n" (swapLines (lines mainC)
  [ ("  fprintf(stderr, \"answer jumps ", "  fprintf(stderr, \"answer jumps ", 0,
      [ "  fprintf(stderr, \"answer jumps %llu  max records %ld\\n\", ajumps, maxr);"
      , "  fprintf(stderr, \"fused jumps %llu  executed blocks %llu\\n\", fused, jumps - fused);" ]) ])
mainCWith _ = mainC

-- | Replace, for each (from, to, extra, new), the lines from the one
-- starting with @from@ to the one starting with @to@, and @extra@ more,
-- by @new@. Each marker must occur exactly once.
swapLines :: [String] -> [(String, String, Int, [String])] -> [String]
swapLines = foldl swap
  where
    swap ls (from, to, extra, new) =
      case ([ k | (k, l) <- zip [0 :: Int ..] ls, from `isPrefixOf` l ], [ k | (k, l) <- zip [0 ..] ls, to `isPrefixOf` l ]) of
        ([a], [b]) | a <= b -> take a ls ++ new ++ drop (b + 1 + extra) ls
        _ -> error ("CGen.Runtime.swapLines: no unique place for " ++ show from)

-- | The @#ifdef JUMP@ chunks of 'runtimeLines' that a 'Heights' variant
-- replaces. The stacks are reached through macros (MS, IA, IB, DS, SA(t),
-- SB(t)), so that the guard pages and the locals change only what they must.
jumpChunks :: Stacks -> Int -> [(String, String, Int, [String])]
jumpChunks Persistent _ = []
jumpChunks (Heights regs guard fuse) ntags =
  [ ("/* -DJUMP: m, i and s are persistent", "static long mp, ip;", 0, stacks)
  , ("static long pk_rp; static long long pk_arena;", "static long pk_rp; static long long pk_arena;", 0,
      [ "static long pk_rp, pk_ul;                       /* peak records, peak undo-log entries */" ])
  , ("  fprintf(stderr, \"jumpstats ", "  fprintf(stderr, \"jumpstats ", 0,
      [ "  fprintf(stderr, \"jumpstats peak_records=%ld record_bytes=%ld peak_undo_entries=%ld undo_entry_bytes=%ld\\n\", pk_rp, (long)sizeof(jrec), pk_ul, (long)sizeof(uent));" ])
  , ("static inline void mem_sample(void) {   /* i is short", "  if (ab > pk_arena)", 1, sample)
  , ("  fprintf(stderr, \"jumpwrites ", "  fprintf(stderr, \"jumpwrites ", 0,
      [ "  fprintf(stderr, \"jumpwrites undo_write_bytes=%llu record_write_bytes=%llu\\n\", wa, wr);" ])
  , ("static inline void *jalloc(", "#define AJ() ((void)0)", 1, common ++ ops ++ records ++ guardSetup)
  , ("  mp = 0; ip = 0; dp = 0; rp = 0; mtop = 0;", "  stop = jalloc(AH,", 0, reset)
  ]
  where
    unlessG s = if guard then [] else [s]
    -- With regs and a single t node, its s stack's height and watermark are
    -- locals too; with more, a leap's copying of all of them into and out of
    -- locals costs more than the locals save (church16: 8 t nodes).
    sLocal = regs && ntags == 1
    stacks =
      [ "/* --opt=heights: the leaping machine keeps m, i and s in arrays, as the"
      , "   reversible machine does, and a return record saves their heights. Each"
      , "   stack has a watermark: below it, every entry is as all live records saw"
      , "   it. Popping an entry below the watermark, or changing the top of i in"
      , "   place below it, first saves the entry in the undo log and lowers the"
      , "   watermark. A question saves the heights, the watermarks and the log's"
      , "   length in its record and raises the watermarks to the heights; its"
      , "   answer undoes the log back to that length and restores the rest, so m,"
      , "   i and s are exactly as the question saw them. */"
      , "#ifdef STACKSPLIT"
      , "#error \"-DSTACKSPLIT is not supported with -DJUMP\""
      , "#endif"
      , "#ifndef RMAX"
      , "#define RMAX (1L << 17)                                   /* as DMAX: one record per pending question */"
      , "#endif"
      , "#ifndef ULMAX"
      , "#define ULMAX (1L << 22)                                  /* undo log entries: untouched pages are not resident */"
      , "#endif"
      , "typedef struct { long pos; long st; long long a, b; } uent; /* an undo entry; st: 0 = m, 1 = i, 2 + t = s[t] */"
      , "typedef struct { void *resume; long mp, ip, lw_m, lw_i, ulp; long long ns, sw;" ++ (if regs then " long long ita, itb;" else "") ++ " long sp[NTAGS], lw_s[NTAGS]; } jrec;"
      , "static uent ul[ULMAX];                                     /* the undo log */"
      , "static jrec recs[RMAX];                                    /* the return records */"
      ] ++
      [ "static long sp[NTAGS], lw_s[NTAGS];                        /* heights and watermarks of the s stacks */" | not sLocal ] ++
      (if guard then
      [ "/* --opt=guard: m, i, d and each s stack end at a page boundary, followed by"
      , "   a guard page that cannot be touched; a push past the end faults, and"
      , "   guard_hit stops with the same message as the check it replaces. */"
      , "#include <signal.h>"
      , "#include <string.h>"
      , "#include <unistd.h>"
      , "#include <sys/mman.h>"
      , "#ifndef GUARD"
      , "#define GUARD 16384L                                      /* a multiple of the page size (macOS arm64, Pi 5: 16 KB) */"
      , "#endif"
      , "#define GROUND(b) (((b) + GUARD - 1) / GUARD * GUARD)"
      , "#define GSIZE(n, t) ((GROUND((n) * (long)sizeof(t)) + GUARD) / (long)sizeof(t))  /* entries: padding, n, guard */"
      , "#define GOFF(n, t) ((GROUND((n) * (long)sizeof(t)) - (n) * (long)sizeof(t)) / (long)sizeof(t))"
      , "static unsigned char ms_g[GSIZE(MMAX, unsigned char)] __attribute__((aligned(GUARD)));"
      , "static long long ia_g[GSIZE(IMAX, long long)] __attribute__((aligned(GUARD))), ib_g[GSIZE(IMAX, long long)] __attribute__((aligned(GUARD)));"
      , "static long long ds_g[GSIZE(DMAX, long long)] __attribute__((aligned(GUARD)));"
      , "static long long sa_g[NTAGS][GSIZE(SMAX, long long)] __attribute__((aligned(GUARD))), sb_g[NTAGS][GSIZE(SMAX, long long)] __attribute__((aligned(GUARD)));"
      , "#define MS (ms_g + GOFF(MMAX, unsigned char))"
      , "#define IA (ia_g + GOFF(IMAX, long long))"
      , "#define IB (ib_g + GOFF(IMAX, long long))"
      , "#define DS (ds_g + GOFF(DMAX, long long))"
      , "#define SA(t) (sa_g[t] + GOFF(SMAX, long long))"
      , "#define SB(t) (sb_g[t] + GOFF(SMAX, long long))"
      ]
      else
      [ "static unsigned char ms[MMAX];                             /* m: l/r stack */"
      , "static long long ia[IMAX], ib[IMAX];                       /* i: counts / (c1,c2) */"
      , "static long long sa[NTAGS][SMAX], sb[NTAGS][SMAX];         /* s: one stack per t node */"
      , "#define MS ms"
      , "#define IA ia"
      , "#define IB ib"
      , "#define DS ds"
      , "#define SA(t) sa[t]"
      , "#define SB(t) sb[t]"
      ]) ++
      (if regs then
      [ "/* --opt=regs: the heights of m, i and d, the watermarks of m and i, the"
      , "   numbers of records and undo entries, the top of d (dtop) and the top"
      , "   entry of i (ita, itb) are local variables of run_once (JLOCALS), and"
      , "   so are the s stack's height and watermark if there is one t node. The"
      , "   rest of d and of i is in DS and IA/IB, entry k at [k + 1] (k + 1 is"
      , "   below the height, so the arrays need no more room); a record keeps"
      , "   the top entry of i itself. */"
      , "#define JLOCALS long mp = 0, ip = 0, dp = 0, rp = 0, ulp = 0, lw_m = 0, lw_i = 0" ++ (if sLocal then ", sp[NTAGS] = {0}, lw_s[NTAGS] = {0}" else "") ++ "; long long dtop = 0, ita = 0, itb = 0"
      ]
      else
      [ "static long mp, ip, ulp, rp;                               /* heights of m and i; undo entries, records */"
      , "static long lw_m, lw_i;                                    /* the watermarks of m and i */"
      ])
    sample
      | regs =
      [ "#define IWORDSR(k) (IB[(k) + 1] == NOPAIR ? 1 : 2)"
      , "/* a statement expression: the token is in run_once's locals */"
      , "#define mem_sample() ({ long top_ = ip - 1, k_ = (pwok < top_ ? pwok : top_) - 1; if (k_ < 0) k_ = 0; for (; k_ < top_; k_++) pw[k_ + 1] = pw[k_] + IWORDSR(k_); pwok = top_ < 0 ? 0 : top_; long long iw_ = ip > 0 ? pw[top_] + (itb == NOPAIR ? 1 : 2) : 0, bits_ = mp + 64 * (iw_ + sw + dp); if (mp > pk_m) pk_m = mp; if (iw_ > pk_i) pk_i = iw_; if (sw > pk_s) pk_s = sw; if (dp > pk_d) pk_d = dp; if (bits_ > pk_bits) pk_bits = bits_; if (rp > pk_rp) pk_rp = rp; if (ulp > pk_ul) pk_ul = ulp; (void)0; })"
      ]
      | otherwise =
      [ "#define IWORDS(k) (IB[k] == NOPAIR ? 1 : 2)"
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
      , "  if (rp > pk_rp) pk_rp = rp;"
      , "  if (ulp > pk_ul) pk_ul = ulp;"
      , "}"
      ]
    common =
      [ "#ifndef SCAP"
      , "#define SCAP() ((void)0)"
      , "#endif"
      , "#ifdef MEMSTATS"
      , "#define JSW(n) (sw += (n))"
      , "#define PWINV(k) do { if ((k) < pwok) pwok = (k); } while (0)  /* entry k of i was restored */"
      , "#define JSAVE(r) ((r)->sw = sw)"
      , "#define JRESTORE(r) (sw = (r)->sw)"
      , "#else"
      , "#define JSW(n) ((void)0)"
      , "#define PWINV(k) ((void)0)"
      , "#define JSAVE(r) ((void)0)"
      , "#define JRESTORE(r) ((void)0)"
      , "#endif"
      , "#ifdef COUNT"
      , "#define AJ() (ajumps++)"
      , "#else"
      , "#define AJ() ((void)0)"
      , "#endif"
      ] ++
      (if fuse then
      [ "/* --opt=fuse: a multiplexer side port whose edge leads to a multiplexer's"
      , "   principal port pushes an entry the next block pops at once. The fused"
      , "   block does neither, and goes to where that pop leads; it still counts"
      , "   both jumps, the height m reaches and the bit written, so every statistic"
      , "   is as before. -DCOUNT also counts the fused jumps (blocks = jumps - fused). */"
      , "#ifdef COUNT"
      , "static unsigned long long fused;"
      , "#define FUSED() (fused++)"
      , "#else"
      , "#define FUSED() ((void)0)"
      , "#endif"
      , "#define FPUSHPOP(x) do { " ++ (if guard then "MS[mp] = (x); " else "if (mp >= MMAX) fail(\"m overflow: raise -DMMAX\"); ") ++ "mp++; WM(1); HI(mp, maxm); TICK(); mp--; TICK(); FUSED(); } while (0)"
      ]
      else []) ++
      [ "/* save an entry before it is popped or changed below its stack's watermark */"
      , "#define ULOG(st_, pos_, a_, b_) do { if (ulp >= ULMAX) fail(\"undo log overflow: raise -DULMAX\"); uent *u_ = &ul[ulp++]; u_->st = (st_); u_->pos = (pos_); u_->a = (a_); u_->b = (b_); WA(sizeof(uent)); } while (0)"
      , "#define MPUSH(x) do { " ++ concat (unlessG "if (mp >= MMAX) fail(\"m overflow: raise -DMMAX\"); ") ++ "MS[mp++] = (x); WM(1); HI(mp, maxm); } while (0)"
      , "#define MPOP() ({ " ++ concat (unlessG "if (mp <= 0) fail(\"m underflow\"); ") ++ "long v_ = MS[--mp]; if (mp < lw_m) { ULOG(0, mp, v_, 0); lw_m = mp; } v_; })"
      ]
    ops
      | regs =
      [ "#define DTOP dtop"
      , "#define DPUSH(x) do { " ++ concat (unlessG "if (dp >= DMAX) fail(\"d overflow: raise -DDMAX\"); ") ++ "long long x_ = (x); DS[dp] = dtop; dtop = x_; dp++; WDP(1); HI(dp, maxd); } while (0)"
      , "#define DPOP() ({ long long v_ = dtop; dp--; dtop = DS[dp]; v_; })"
      , "#define ITA ita"
      , "#define ITB itb"
      , "#define IOWN() do { if (ip - 1 < lw_i) { ULOG(1, ip - 1, ita, itb); lw_i = ip - 1; } } while (0)"
      , "#define IDROP() do { ip--; if (ip < lw_i) { ULOG(1, ip, ita, itb); lw_i = ip; } ita = IA[ip]; itb = IB[ip]; } while (0)"
      , "#define IPUSH(a, b) do { " ++ concat (unlessG "if (ip >= IMAX) fail(\"i overflow: raise -DIMAX\"); ") ++ "long long a_ = (a), b_ = (b); IA[ip] = ita; IB[ip] = itb; ita = a_; itb = b_; WIP(b_ == NOPAIR ? 1 : 2); ip++; HI(ip, maxi); } while (0)"
      , "#define SPUSH(t) do { " ++ concat (unlessG "if (sp[t] >= SMAX) fail(\"s overflow: raise -DSMAX (per t node)\"); ") ++ "long long a1_ = ita, b1_ = itb; IDROP(); SA(t)[sp[t]] = a1_; SB(t)[sp[t]] = b1_; JSW(b1_ == NOPAIR ? 1 : 2); WS(b1_ == NOPAIR ? 1 : 2); sp[t]++; SCAP(); } while (0)"
      , "#define SPOP(t) do { if (sp[t] <= 0) fail(\"s underflow\"); sp[t]--; if (sp[t] < lw_s[t]) { ULOG(2 + (t), sp[t], SA(t)[sp[t]], SB(t)[sp[t]]); lw_s[t] = sp[t]; } long long a2_ = SA(t)[sp[t]], b2_ = SB(t)[sp[t]]; JSW(b2_ == NOPAIR ? -1 : -2); IPUSH(a2_, b2_); } while (0)"
      , "#define ISAVE(r) ((r)->ita = ita, (r)->itb = itb)  /* the record keeps the top of i */"
      , "#define IRESTORE(r) (ita = (r)->ita, itb = (r)->itb)"
      , "/* restore entry pos of i; the top (pos + 1 == ip) comes from the record */"
      , "#define IUNDO(u) do { if ((u)->pos + 1 < IMAX) { IA[(u)->pos + 1] = (u)->a; IB[(u)->pos + 1] = (u)->b; } } while (0)"
      ]
      | otherwise =
      [ "#define DTOP (DS[dp-1])"
      , "#define DPUSH(x) do { " ++ concat (unlessG "if (dp >= DMAX) fail(\"d overflow: raise -DDMAX\"); ") ++ "DS[dp++] = (x); WDP(1); HI(dp, maxd); } while (0)"
      , "#define DPOP() (DS[--dp])"
      , "#define ITA IA[ip-1]"
      , "#define ITB IB[ip-1]"
      , "#define IOWN() do { if (ip - 1 < lw_i) { ULOG(1, ip - 1, IA[ip-1], IB[ip-1]); lw_i = ip - 1; } } while (0)"
      , "#define IDROP() do { ip--; if (ip < lw_i) { ULOG(1, ip, IA[ip], IB[ip]); lw_i = ip; } } while (0)"
      , "#define IPUSH(a, b) do { " ++ concat (unlessG "if (ip >= IMAX) fail(\"i overflow: raise -DIMAX\"); ") ++ "IA[ip] = (a); IB[ip] = (b); WIP((b) == NOPAIR ? 1 : 2); ip++; HI(ip, maxi); } while (0)"
      , "#define SPUSH(t) do { " ++ concat (unlessG "if (sp[t] >= SMAX) fail(\"s overflow: raise -DSMAX (per t node)\"); ") ++ "IDROP(); SA(t)[sp[t]] = IA[ip]; SB(t)[sp[t]] = IB[ip]; JSW(IB[ip] == NOPAIR ? 1 : 2); WS(IB[ip] == NOPAIR ? 1 : 2); sp[t]++; SCAP(); } while (0)"
      , "#define SPOP(t) do { if (sp[t] <= 0) fail(\"s underflow\"); sp[t]--; if (sp[t] < lw_s[t]) { ULOG(2 + (t), sp[t], SA(t)[sp[t]], SB(t)[sp[t]]); lw_s[t] = sp[t]; } long long a_ = SA(t)[sp[t]], b_ = SB(t)[sp[t]]; JSW(b_ == NOPAIR ? -1 : -2); IPUSH(a_, b_); } while (0)"
      , "#define ISAVE(r) ((void)0)"
      , "#define IRESTORE(r) ((void)0)"
      , "#define IUNDO(u) (IA[(u)->pos] = (u)->a, IB[(u)->pos] = (u)->b)"
      ]
    records =
      [ "/* a question: push a return record; its answer resumes at label lbl */"
      , "#define ASK(lbl) do { if (rp >= RMAX) fail(\"record overflow: raise -DRMAX\"); jrec *r_ = &recs[rp++]; ISAVE(r_); r_->resume = &&lbl; r_->ns = 0; r_->mp = mp; r_->ip = ip; r_->lw_m = lw_m; r_->lw_i = lw_i; r_->ulp = ulp; JSAVE(r_); lw_m = mp; lw_i = ip; for (int t_ = 0; t_ < NTAGS; t_++) { r_->sp[t_] = sp[t_]; r_->lw_s[t_] = lw_s[t_]; lw_s[t_] = sp[t_]; } WR(sizeof(jrec)); HI(rp, maxr); } while (0)"
      , "#define UNDO(mark) do { while (ulp > (mark)) { uent *u_ = &ul[--ulp]; if (u_->st == 0) MS[u_->pos] = (unsigned char)u_->a; else if (u_->st == 1) { IUNDO(u_); PWINV(u_->pos); } else { SA(u_->st - 2)[u_->pos] = u_->a; SB(u_->st - 2)[u_->pos] = u_->b; } } } while (0)"
      , "/* an answer: pop the record, undo the log back to it, restore the heights"
      , "   and watermarks, add the S nodes the question passed (SHARE_SUCC) and jump */"
      , "#define ANSWER() do { jrec *r_ = &recs[--rp]; UNDO(r_->ulp); mp = r_->mp; ip = r_->ip; IRESTORE(r_); lw_m = r_->lw_m; lw_i = r_->lw_i; for (int t_ = 0; t_ < NTAGS; t_++) { sp[t_] = r_->sp[t_]; lw_s[t_] = r_->lw_s[t_]; } DTOP += r_->ns; JRESTORE(r_); AJ(); TICK(); goto *r_->resume; } while (0)"
      ]
    guardSetup
      | guard =
      [ "static struct { char *lo; const char *msg; } guards[4 + 2 * NTAGS];"
      , "static int nguards;"
      , "static void guard_hit(int sig, siginfo_t *si, void *ctx) {"
      , "  char *a = (char *)si->si_addr; (void)ctx;"
      , "  for (int g = 0; g < nguards; g++)"
      , "    if (a >= guards[g].lo && a < guards[g].lo + GUARD) {"
      , "      const char *p = \"token machine stuck: \";"
      , "      write(2, p, strlen(p)); write(2, guards[g].msg, strlen(guards[g].msg)); write(2, \"\\n\", 1);"
      , "      _exit(2);"
      , "    }"
      , "  signal(sig, SIG_DFL); raise(sig);"
      , "}"
      , "static void guard_add(void *end, const char *msg) {   /* end: just past an array's last entry */"
      , "  if (mprotect(end, GUARD, PROT_NONE)) fail(\"cannot set a guard page: check -DGUARD (a multiple of the page size)\");"
      , "  guards[nguards].lo = end; guards[nguards].msg = msg; nguards++;"
      , "}"
      , "static void guard_setup(void) {"
      , "  static int done_;"
      , "  if (done_) return;"
      , "  done_ = 1;"
      , "  guard_add(MS + MMAX, \"m overflow: raise -DMMAX\");"
      , "  guard_add(IA + IMAX, \"i overflow: raise -DIMAX\");"
      , "  guard_add(IB + IMAX, \"i overflow: raise -DIMAX\");"
      , "  guard_add(DS + DMAX, \"d overflow: raise -DDMAX\");"
      , "  for (int t = 0; t < NTAGS; t++) {"
      , "    guard_add(SA(t) + SMAX, \"s overflow: raise -DSMAX (per t node)\");"
      , "    guard_add(SB(t) + SMAX, \"s overflow: raise -DSMAX (per t node)\");"
      , "  }"
      , "  struct sigaction sa; memset(&sa, 0, sizeof sa);"
      , "  sa.sa_sigaction = guard_hit; sa.sa_flags = SA_SIGINFO;"
      , "  sigaction(SIGSEGV, &sa, 0); sigaction(SIGBUS, &sa, 0);"
      , "}"
      ]
      | otherwise = []
    reset =
      [ "  for (int t = 0; t < NTAGS; t++) { sp[t] = 0; lw_s[t] = 0; }" | not sLocal ] ++
      (if regs then [ "  /* the rest of the token is in run_once's local variables (JLOCALS) */" ]
       else [ "  mp = 0; ip = 0; dp = 0; rp = 0; ulp = 0; lw_m = 0; lw_i = 0;" ]) ++
      [ "  guard_setup();" | guard ]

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
