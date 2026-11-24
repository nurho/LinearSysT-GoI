/* Hand-optimised baseline for the Church-numeral workloads, e.g.
   two two two two (\x. S x) 0 = 2^16: apply the successor N times through
   a function pointer, so the higher-order structure (a function applied
   repeatedly) is kept and the compiler cannot fold the loop away.
   Build with -DN=... (default 65536, i.e. two4 / church16).
   -DMEMSTATS: report the call stack used and the peak RSS (memstats.h);
   iterate is a loop, so this is a constant. */
#include <stdio.h>
#include "memstats.h"

#ifndef N
#define N 65536
#endif
#ifndef REPEAT
#define REPEAT 1
#endif

typedef long long (*fn)(long long);
static long long succ(long long x) { STACK_PROBE(); return x + 1; }
static long long iterate(long long k, fn f, long long x) { STACK_PROBE(); while (k--) x = f(x); return x; }

int main(void) {
  volatile fn f = succ;           /* volatile: stop the compiler folding it away */
  long long r = 0;
  MEM_BEGIN();
  for (long i = 0; i < REPEAT; i++) r = iterate(N, f, 0);
  MEM_END();
  printf("%lld\n", r);
  return 0;
}
