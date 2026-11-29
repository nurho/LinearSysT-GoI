/* Experiment B: the conventional Ackermann function leaving the cache.

     ./ackstack M N SECONDS

   Uses bench/conventional/ack.c's ack() itself: that file is #included with
   its main renamed, so the function measured is the same source the energy
   runs use. It runs on a pthread with a 512 MB stack (ack(3, 16) nests about
   2^19 frames). Before the clock starts it touches STACK_TOUCH bytes of that
   stack (default 64 MB), so first-touch page faults are not timed.

   ack(M, N) is computed again and again until SECONDS have gone by (at least
   once). Prints one line of key=value on stdout:
     m n result reps seconds ns_per_rep t_start t_end
   t_start and t_end are CLOCK_MONOTONIC seconds around the timed loop. */
#define _POSIX_C_SOURCE 200809L
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#define main ack_c_main
#include "../conventional/ack.c"
#undef main

#ifndef STACK_BYTES
#define STACK_BYTES (512L << 20)
#endif
#ifndef STACK_TOUCH
#define STACK_TOUCH (64L << 20)
#endif

static long long arg_m, arg_n;
static double target;

static double now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}

/* Touch the stack below the caller so its pages are resident. */
__attribute__((noinline)) static void touch_stack(void) {
  volatile char buf[STACK_TOUCH];
  for (long i = 0; i < STACK_TOUCH; i += 4096) buf[i] = 0;
  buf[STACK_TOUCH - 1] = 0;
}

static void *worker(void *unused) {
  (void)unused;
  touch_stack();
  volatile long long m = arg_m, n = arg_n;   /* re-read each repeat */
  long long r = 0, reps = 0;
  double t0 = now(), t1;
  do {
    r = ack(m, n);
    reps++;
    t1 = now();
  } while (t1 - t0 < target);
  printf("m=%lld n=%lld result=%lld reps=%lld seconds=%.6f ns_per_rep=%.1f t_start=%.6f t_end=%.6f\n",
         arg_m, arg_n, r, reps, t1 - t0, (t1 - t0) * 1e9 / reps, t0, t1);
  return 0;
}

int main(int argc, char **argv) {
  if (argc != 4) { fprintf(stderr, "usage: %s M N SECONDS\n", argv[0]); return 1; }
  arg_m = atoll(argv[1]); arg_n = atoll(argv[2]); target = atof(argv[3]);
  pthread_attr_t at;
  pthread_t th;
  pthread_attr_init(&at);
  if (pthread_attr_setstacksize(&at, STACK_BYTES)) { fprintf(stderr, "cannot set a %ld-byte stack\n", (long)STACK_BYTES); return 2; }
  if (pthread_create(&th, &at, worker, 0)) { fprintf(stderr, "pthread_create failed\n"); return 2; }
  pthread_join(th, 0);
  return 0;
}
