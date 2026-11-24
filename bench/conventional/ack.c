/* Conventional baseline: Ackermann's function by ordinary recursion.
   Usage: ./ack M N     (prints ack M N, like the GoI version)
   -DMEMSTATS: report the call stack used and the peak RSS (memstats.h). */
#include <stdio.h>
#include <stdlib.h>
#include "memstats.h"

#ifndef REPEAT
#define REPEAT 1
#endif

static long long ack(long long m, long long n) {
  STACK_PROBE();
  if (m == 0) return n + 1;
  if (n == 0) return ack(m - 1, 1);
  return ack(m - 1, ack(m, n - 1));
}

int main(int argc, char **argv) {
  if (argc != 3) { fprintf(stderr, "usage: %s M N\n", argv[0]); return 1; }
  /* volatile: re-read every repeat, so the compiler cannot compute ack once */
  volatile long long m = atoll(argv[1]), n = atoll(argv[2]);
  long long r = 0;
  MEM_BEGIN();
  for (long i = 0; i < REPEAT; i++) r = ack(m, n);
  MEM_END();
  printf("%lld\n", r);
  return 0;
}
