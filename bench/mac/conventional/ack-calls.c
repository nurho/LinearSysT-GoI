/* Call counts for bench/conventional/ack.c (same function, plus counters).
   Usage: ./ack-calls M N
   Prints the result on stdout and, on stderr,
     calls        every call of ack in the source (each recursive call)
     inner_calls  the non-tail calls ack(m, n-1); at -O2 clang turns the two
                  tail calls into a loop, so these, plus the call from main,
                  are the only real calls (one bl each)
     frames       real calls that write a frame: the one from main and every
                  inner call (each has m > 0; ack(0, n) returns before the
                  prologue and writes nothing)
     max_frames   the deepest nesting of such frames at one moment
   Multiply by the frame size of the uninstrumented -O2 build (32 bytes on
   arm64 with Apple clang 21, see bench/mac/RESULTS.md) for bytes written. */
#include <stdio.h>
#include <stdlib.h>

static unsigned long long calls, inner_calls, frames_now, max_frames;

static long long ack(long long m, long long n) {
  calls++;
  if (m == 0) return n + 1;
  if (n == 0) return ack(m - 1, 1);
  inner_calls++;
  if (++frames_now > max_frames) max_frames = frames_now;
  long long r = ack(m, n - 1);
  frames_now--;
  return ack(m - 1, r);
}

int main(int argc, char **argv) {
  if (argc != 3) { fprintf(stderr, "usage: %s M N\n", argv[0]); return 1; }
  long long m = atoll(argv[1]), n = atoll(argv[2]);
  frames_now = m > 0;  /* the call from main writes a frame if m > 0 */
  max_frames = frames_now;
  long long r = ack(m, n);
  printf("%lld\n", r);
  fprintf(stderr, "callstats calls=%llu inner_calls=%llu frames=%llu max_frames=%llu\n",
          calls, inner_calls, inner_calls + (m > 0), max_frames);
  return 0;
}
