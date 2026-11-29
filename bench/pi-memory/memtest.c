/* Experiment A: store vs recompute.

     ./memtest store|recompute BYTES K SECONDS

   n = BYTES / 8 values of 64 bits. f(i, k) is a chain of k dependent
   multiply-adds (x = x * M + j, one madd instruction on AArch64), starting
   from x = i. k is read at run time and every result is summed and printed,
   so the compiler can neither fold f nor drop it; run.sh checks the
   assembly of store_pass and recompute_pass for the multiply-add.

   store      pass 1: a[i] = f(i, k) for every i; pass 2: sum a[i].
   recompute  one pass: sum f(i, k) for every i; no array.

   One "pass" below is the whole of that (both halves for store). The passes
   repeat until SECONDS have gone by (checked after each pass), so a run
   takes about SECONDS whatever the size. The array is allocated and touched
   before the clock starts, so page faults are not timed.

   Prints one line of key=value on stdout:
     mode bytes n k passes elements seconds ns_per_element pass_sum t_start t_end
   elements = passes x n; pass_sum is the sum of one pass (the same for
   store and recompute: a check that both did the same work); t_start and
   t_end are CLOCK_MONOTONIC seconds around the timed loop, so a power trace
   can be cut to exactly that window. */
#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define M 0x9E3779B97F4A7C15ULL

static double now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}

/* k dependent integer operations (one madd each). Inlined into the passes;
   the passes are noinline so each is easy to find in the assembly. */
static inline uint64_t f(uint64_t i, uint64_t k) {
  uint64_t x = i;
  for (uint64_t j = 0; j < k; j++) x = x * M + j;
  return x;
}

/* A compiler barrier: memory may have changed, so pass 2 must reload a[]. */
#define BARRIER(p) __asm__ __volatile__("" : : "r"(p) : "memory")

__attribute__((noinline)) static void store_pass(uint64_t *a, uint64_t n, uint64_t k) {
  for (uint64_t i = 0; i < n; i++) a[i] = f(i, k);
  BARRIER(a);
}

__attribute__((noinline)) static uint64_t sum_pass(const uint64_t *a, uint64_t n) {
  uint64_t s = 0;
  BARRIER(a);
  for (uint64_t i = 0; i < n; i++) s += a[i];
  return s;
}

__attribute__((noinline)) static uint64_t recompute_pass(uint64_t n, uint64_t k) {
  uint64_t s = 0;
  for (uint64_t i = 0; i < n; i++) s += f(i, k);
  return s;
}

int main(int argc, char **argv) {
  if (argc != 5 || (strcmp(argv[1], "store") && strcmp(argv[1], "recompute"))) {
    fprintf(stderr, "usage: %s store|recompute BYTES K SECONDS\n", argv[0]);
    return 1;
  }
  int store = strcmp(argv[1], "store") == 0;
  uint64_t bytes = strtoull(argv[2], 0, 10), n = bytes / 8;
  volatile uint64_t kv = strtoull(argv[3], 0, 10);   /* volatile: not a constant */
  uint64_t k = kv;
  double target = atof(argv[4]);
  uint64_t *a = 0;
  if (store) {
    a = aligned_alloc(64, (n * 8 + 63) / 64 * 64);
    if (!a) { fprintf(stderr, "cannot allocate %llu bytes\n", (unsigned long long)bytes); return 2; }
    memset(a, 0, n * 8);   /* fault every page in before timing */
  }
  uint64_t passes = 0, pass_sum = 0;
  double t0 = now(), t1;
  do {
    if (store) { store_pass(a, n, k); pass_sum = sum_pass(a, n); }
    else pass_sum = recompute_pass(n, k);
    passes++;
    t1 = now();
  } while (t1 - t0 < target);
  printf("mode=%s bytes=%llu n=%llu k=%llu passes=%llu elements=%llu seconds=%.6f "
         "ns_per_element=%.4f pass_sum=%llu t_start=%.6f t_end=%.6f\n",
         argv[1], (unsigned long long)bytes, (unsigned long long)n, (unsigned long long)k,
         (unsigned long long)passes, (unsigned long long)(passes * n), t1 - t0,
         (t1 - t0) * 1e9 / (double)(passes * n), (unsigned long long)pass_sum, t0, t1);
  free(a);
  return 0;
}
