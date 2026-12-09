/* The benchmark programs in C (bench/lang, version "c").

     lang ack M N              Ackermann's function, by ordinary recursion
     lang church K             2^K by Church numerals (K = 16 .. 24)
     lang store BYTES K        store vs stream: see below
     lang stream BYTES K
     lang empty                nothing: start up, print 0, exit

   The result is printed on stdout and the program exits (the primary mode).
   With STEADY=SECONDS in the environment the computation is repeated in
   process for that long, after WARMUP seconds (default 0) of repeats that
   are not timed, and one line is printed instead:
     result=R reps=N seconds=S warmup=W t_start=T0 t_end=T1
   t_start and t_end are CLOCK_MONOTONIC seconds around the timed repeats,
   as in bench/pi-memory, so a power trace can be cut to that window.

   Every computation runs on a thread with a 1 GB stack, so deep recursion
   (ack 3 16 is about 524,000 calls deep) does not overflow. */
#define _POSIX_C_SOURCE 200809L
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static double now(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (double)ts.tv_sec + ts.tv_nsec * 1e-9;
}

static void die(const char *msg) { fprintf(stderr, "%s\n", msg); exit(2); }

/* ---- Ackermann ----------------------------------------------------------- */

static uint64_t ack(uint64_t m, uint64_t n) {
  if (m == 0) return n + 1;
  if (n == 0) return ack(m - 1, 1);
  return ack(m - 1, ack(m, n - 1));
}

/* ---- Church numerals ------------------------------------------------------

   Closures are represented the usual way in C: a struct holding a code
   pointer and the captured variables, allocated on the heap. A value is
   either a number or a pointer to a closure (a union; the program is well
   typed, so the code always knows which). Closures come from a bump
   allocator that is reset before each computation, so STEADY repeats do
   not leak. A numeral n applied to f and x applies f to x n times in a
   loop, as iter does. A numeral applied to a numeral is exponentiation
   (m n = n^m), and mul multiplies; the expressions are those of
   examples/churchK.lst. */

typedef struct clo clo;
typedef union { int64_t n; clo *c; } val;
struct clo { val (*code)(clo *self, val arg); val env[3]; };

#define HEAP (1 << 28)
static char heap[HEAP], *hp;
static clo *mk(val (*code)(clo *, val)) {
  if (hp + sizeof(clo) > heap + HEAP) die("closure heap full");
  clo *c = (clo *)hp; hp += sizeof(clo); c->code = code; return c;
}
static inline val app(val f, val x) { return f.c->code(f.c, x); }
static val V(clo *c) { val v; v.c = c; return v; }

/* numeral k = λf. λx. f (f (... x)) */
static val num_fx(clo *self, val x) {                /* env: k, f */
  for (int64_t i = 0; i < self->env[0].n; i++) x = app(self->env[1], x);
  return x;
}
static val num_f(clo *self, val f) {                 /* env: k */
  clo *c = mk(num_fx); c->env[0] = self->env[0]; c->env[1] = f; return V(c);
}
static val numeral(int64_t k) { clo *c = mk(num_f); c->env[0].n = k; return V(c); }

/* mul = λm n f x. m (n f) x */
static val mul_fx(clo *s, val x) { return app(app(s->env[0], app(s->env[1], s->env[2])), x); }
static val mul_f(clo *s, val f) { clo *c = mk(mul_fx); c->env[0] = s->env[0]; c->env[1] = s->env[1]; c->env[2] = f; return V(c); }
static val mul_n(clo *s, val n) { clo *c = mk(mul_f); c->env[0] = s->env[0]; c->env[1] = n; return V(c); }
static val mul_m(clo *s, val m) { (void)s; clo *c = mk(mul_n); c->env[0] = m; return V(c); }

static val succ_code(clo *self, val x) { (void)self; x.n += 1; return x; }

static volatile int64_t zero = 0;   /* the base: read at run time, not a constant */

#define A(f, x) app(f, x)
#define TWO numeral(2)
#define THREE numeral(3)
#define MUL(m, n) A(A(V(mk(mul_m)), m), n)
#define TWO4 A(A(A(TWO, TWO), TWO), TWO)              /* two two two two = 2^16 */

static int64_t church(int k) {
  hp = heap;
  val e;
  switch (k) {
  case 16: e = TWO4; break;
  case 17: e = MUL(TWO4, TWO); break;
  case 18: e = MUL(TWO4, A(TWO, TWO)); break;
  case 19: e = MUL(TWO4, A(THREE, TWO)); break;
  case 20: e = MUL(TWO4, A(A(TWO, TWO), TWO)); break;
  case 21: e = MUL(TWO4, MUL(A(A(TWO, TWO), TWO), TWO)); break;
  case 22: e = MUL(TWO4, A(THREE, A(TWO, TWO))); break;
  case 23: e = MUL(TWO4, MUL(A(THREE, A(TWO, TWO)), TWO)); break;
  case 24: e = MUL(TWO4, A(TWO, A(TWO, A(TWO, TWO)))); break;
  default: die("church K: K must be 16 .. 24"); return 0;
  }
  val base; base.n = zero;
  return A(A(e, V(mk(succ_code))), base).n;
}

/* ---- Store vs stream ------------------------------------------------------

   n = BYTES / 8 values f(i, k), each a chain of k dependent multiply-adds
   modulo 2^64 (as bench/pi-memory/memtest.c), summed modulo 2^64.
     store   the idiomatic intermediate: a malloc'd array of the n values,
             then a second loop that sums it; freed at the end.
     stream  one loop that sums f(i, k) as it goes.
   The barrier stops the compiler fusing the two loops of store into one
   (and so removing the array), which it may otherwise do. */

#define M 0x9E3779B97F4A7C15ULL
static inline uint64_t f(uint64_t i, uint64_t k) {
  uint64_t x = i;
  for (uint64_t j = 0; j < k; j++) x = x * M + j;
  return x;
}
#define BARRIER(p) __asm__ __volatile__("" : : "r"(p) : "memory")

static uint64_t store(uint64_t n, uint64_t k) {
  uint64_t *a = malloc(n * sizeof *a);
  if (!a) die("out of memory");
  for (uint64_t i = 0; i < n; i++) a[i] = f(i, k);
  BARRIER(a);
  uint64_t s = 0;
  for (uint64_t i = 0; i < n; i++) s += a[i];
  free(a);
  return s;
}

static uint64_t stream(uint64_t n, uint64_t k) {
  uint64_t s = 0;
  for (uint64_t i = 0; i < n; i++) s += f(i, k);
  return s;
}

/* ---- Driver -------------------------------------------------------------- */

static int argc_; static char **argv_;

static uint64_t once(void) {
  const char *w = argv_[1];
  if (!strcmp(w, "ack") && argc_ == 4) return ack(strtoull(argv_[2], 0, 10), strtoull(argv_[3], 0, 10));
  if (!strcmp(w, "church") && argc_ == 3) return (uint64_t)church(atoi(argv_[2]));
  if (!strcmp(w, "store") && argc_ == 4) return store(strtoull(argv_[2], 0, 10) / 8, strtoull(argv_[3], 0, 10));
  if (!strcmp(w, "stream") && argc_ == 4) return stream(strtoull(argv_[2], 0, 10) / 8, strtoull(argv_[3], 0, 10));
  if (!strcmp(w, "empty") && argc_ == 2) return 0;
  die("usage: lang ack M N | church K | store BYTES K | stream BYTES K | empty");
  return 0;
}

static void *body(void *unused) {
  (void)unused;
  const char *steady = getenv("STEADY");
  if (!steady) {
    printf("%llu\n", (unsigned long long)once());
    return 0;
  }
  double secs = atof(steady), warm = getenv("WARMUP") ? atof(getenv("WARMUP")) : 0;
  uint64_t r = 0;
  double t = now();
  while (now() - t < warm) r = once();
  long reps = 0;
  double t0 = now(), t1;
  do { r = once(); reps++; t1 = now(); } while (t1 - t0 < secs);
  printf("result=%llu reps=%ld seconds=%.6f warmup=%.3f t_start=%.6f t_end=%.6f\n",
         (unsigned long long)r, reps, t1 - t0, warm, t0, t1);
  return 0;
}

int main(int argc, char **argv) {
  argc_ = argc; argv_ = argv;
  if (argc < 2) { argv_[1] = ""; once(); }
  pthread_attr_t at;
  pthread_t th;
  pthread_attr_init(&at);
  if (pthread_attr_setstacksize(&at, (size_t)1 << 30)) die("cannot set a 1 GB stack");
  if (pthread_create(&th, &at, body, 0)) die("cannot start the thread");
  pthread_join(th, 0);
  return 0;
}
