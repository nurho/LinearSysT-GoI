/* -DMEMSTATS for the conventional baselines: how much call stack the
   computation uses, and the peak RSS.

   Two measurements of the stack, which should agree to within a frame:

   * peak_stack_bytes: STACK_PROBE() at the top of each function records the
     lowest frame address seen; the depth is main's frame address minus that.
     It uses __builtin_frame_address(0) rather than the address of a local,
     because taking a local's address stops the compiler turning ack's tail
     calls into a loop, and the measured build would then use far more stack
     than the real one.
   * painted_stack_bytes: before the run, fill the stack below main with a
     pattern; after it, find the deepest byte that changed. This needs no
     probe and includes the deepest frame's saved registers. The painted
     region is PAINT_BYTES (default 64 KB; it counts towards the RSS, so keep
     it small); if the run reaches its end, raise -DPAINT_BYTES.

   Peak RSS comes from getrusage; ru_maxrss is bytes on macOS, KB on Linux. */
#ifndef MEMSTATS_H
#define MEMSTATS_H
#ifdef MEMSTATS
#include <stdint.h>
#include <stdio.h>
#include <sys/resource.h>

#ifndef PAINT_BYTES
#define PAINT_BYTES (1 << 16)
#endif
#define PAINT 0xA5

static uintptr_t stack_base, stack_low = UINTPTR_MAX, paint_lo, paint_hi;

#define STACK_PROBE() do { uintptr_t a_ = (uintptr_t)__builtin_frame_address(0); \
                           if (a_ < stack_low) stack_low = a_; } while (0)

__attribute__((noinline)) static void stack_paint(void) {
  volatile unsigned char buf[PAINT_BYTES];
  for (long k = 0; k < PAINT_BYTES; k++) buf[k] = PAINT;
  paint_lo = (uintptr_t)buf;
  paint_hi = (uintptr_t)(buf + PAINT_BYTES);
}

__attribute__((noinline)) static uintptr_t stack_deepest(void) {
  for (uintptr_t a = paint_lo; a < paint_hi; a++)
    if (*(volatile unsigned char *)a != PAINT) return a;
  return paint_hi;
}

static long peak_rss_kb(void) {
  struct rusage ru; getrusage(RUSAGE_SELF, &ru);
#ifdef __APPLE__
  return (long)(ru.ru_maxrss / 1024);
#else
  return (long)ru.ru_maxrss;
#endif
}

/* Call MEM_BEGIN() in main before the computation, MEM_END() after it. */
#define MEM_BEGIN() do { stack_base = (uintptr_t)__builtin_frame_address(0); stack_paint(); } while (0)
#define MEM_END() do { uintptr_t d_ = stack_deepest(); \
    if (d_ == paint_lo) fprintf(stderr, "memstats: the stack went past the painted region: raise -DPAINT_BYTES\n"); \
    fprintf(stderr, "memstats peak_stack_bytes=%ld painted_stack_bytes=%ld peak_rss_kb=%ld\n", \
            stack_low == UINTPTR_MAX ? 0L : (long)(stack_base - stack_low), \
            (long)(stack_base > d_ ? stack_base - d_ : 0), peak_rss_kb()); } while (0)
#else
#define STACK_PROBE() ((void)0)
#define MEM_BEGIN() ((void)0)
#define MEM_END() ((void)0)
#endif
#endif
