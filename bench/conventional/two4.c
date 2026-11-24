/* Conventional baseline for  two two two two (\x. S x) 0  = 2^16:
   apply the successor 65536 times through a function pointer, so the
   higher-order structure (a function applied repeatedly) is kept. */
#include <stdio.h>

#ifndef REPEAT
#define REPEAT 1
#endif

typedef long long (*fn)(long long);
static long long succ(long long x) { return x + 1; }
static long long iterate(long long k, fn f, long long x) { while (k--) x = f(x); return x; }

int main(void) {
  volatile fn f = succ;           /* volatile: stop the compiler folding it away */
  long long r = 0;
  for (long i = 0; i < REPEAT; i++) r = iterate(65536, f, 0);
  printf("%lld\n", r);
  return 0;
}
