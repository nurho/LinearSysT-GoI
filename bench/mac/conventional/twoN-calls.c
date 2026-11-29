/* Call counts for bench/conventional/twoN.c (same loop, plus a counter).
   Build with -DN=...; prints the result on stdout and, on stderr,
     calls  calls of succ through the function pointer (one blr each at -O2)
   At -O2 iterate is inlined into main and succ is a leaf that writes no
   stack (the return address stays in x30), so its frame size is 0 bytes. */
#include <stdio.h>

#ifndef N
#define N 65536
#endif

static unsigned long long calls;
typedef long long (*fn)(long long);
static long long succ(long long x) { calls++; return x + 1; }
static long long iterate(long long k, fn f, long long x) { while (k--) x = f(x); return x; }

int main(void) {
  volatile fn f = succ;
  long long r = iterate(N, f, 0);
  printf("%lld\n", r);
  fprintf(stderr, "callstats calls=%llu\n", calls);
  return 0;
}
