/* The benchmark programs in Java (bench/lang, version "java").

     java -Xss1g Lang ack M N       Ackermann's function, by ordinary recursion
     java Lang church K             2^K by Church numerals (K = 16 .. 24)
     java Lang store BYTES K        store vs stream, see below
     java Lang stream BYTES K
     java Lang empty                nothing: start up, print 0, exit

   The result is printed and the program exits. With STEADY=SECONDS in the
   environment the computation is repeated for that long, after WARMUP
   seconds that are not timed (default 1, so the JIT has compiled the hot
   code), and one line is printed:
     result=R reps=N seconds=S warmup=W t_start=T0 t_end=T1
   System.nanoTime() is CLOCK_MONOTONIC on Linux, as in bench/pi-memory.

   Deep recursion: the computation runs on a thread created with a 1 GB
   stack (the Thread constructor's stackSize), so ack 3 n does not overflow. */
import java.util.function.Supplier;

public final class Lang {

  // Ackermann ----------------------------------------------------------------

  static long ack(long m, long n) {
    if (m == 0) return n + 1;
    if (n == 0) return ack(m - 1, 1);
    return ack(m - 1, ack(m, n - 1));
  }

  // Church numerals ----------------------------------------------------------
  //
  // Closures are Java lambdas: objects implementing a one-method interface,
  // holding their captured variables as fields, allocated on the heap. The
  // numerals are applied at many different types, so values are untyped
  // (Object): a function is an Fn and a number a boxed Long. A numeral
  // applies f n times in a loop, as iter does. A numeral applied to a
  // numeral is exponentiation (m n = n^m), and mul multiplies; the
  // expressions are those of examples/churchK.lst.

  interface Fn { Object apply(Object x); }

  static Fn numeral(int k) {
    return f -> (Fn) x -> {
      Object y = x;
      for (int i = 0; i < k; i++) y = ((Fn) f).apply(y);
      return y;
    };
  }

  static Fn mul() {
    return m -> (Fn) n -> (Fn) f -> (Fn) x -> ((Fn) ((Fn) m).apply(((Fn) n).apply(f))).apply(x);
  }

  static Object ap(Object f, Object x) { return ((Fn) f).apply(x); }
  static Fn two() { return numeral(2); }
  static Fn three() { return numeral(3); }
  static Object two4() { return ap(ap(ap(two(), two()), two()), two()); }
  static Object mul(Object m, Object n) { return ap(ap(mul(), m), n); }

  static long church(int k, long zero) {
    Object e;
    switch (k) {
      case 16: e = two4(); break;
      case 17: e = mul(two4(), two()); break;
      case 18: e = mul(two4(), ap(two(), two())); break;
      case 19: e = mul(two4(), ap(three(), two())); break;
      case 20: e = mul(two4(), ap(ap(two(), two()), two())); break;
      case 21: e = mul(two4(), mul(ap(ap(two(), two()), two()), two())); break;
      case 22: e = mul(two4(), ap(three(), ap(two(), two()))); break;
      case 23: e = mul(two4(), mul(ap(three(), ap(two(), two())), two())); break;
      case 24: e = mul(two4(), ap(two(), ap(two(), ap(two(), two())))); break;
      default: throw new IllegalArgumentException("church K: K must be 16 .. 24");
    }
    Fn succ = x -> (Long) x + 1;
    return (Long) ap(ap(e, succ), zero);
  }

  // Store vs stream ----------------------------------------------------------
  //
  // n = BYTES / 8 values f(i, k), each k dependent multiply-adds modulo 2^64
  // (long arithmetic wraps; as bench/pi-memory/memtest.c), summed modulo 2^64.
  //   store   the idiomatic intermediate: a long[] of the n values, then a
  //           loop that sums it
  //   stream  java.util.stream: LongStream.range(0, n).map(f).sum(), no array

  static final long MUL = 0x9E3779B97F4A7C15L;

  static long f(long i, long k) {
    long x = i;
    for (long j = 0; j < k; j++) x = x * MUL + j;
    return x;
  }

  static long store(long n, long k) {
    long[] a = new long[Math.toIntExact(n)];
    for (int i = 0; i < a.length; i++) a[i] = f(i, k);
    long s = 0;
    for (long v : a) s += v;
    return s;
  }

  static long stream(long n, long k) {
    return java.util.stream.LongStream.range(0, n).map(i -> f(i, k)).sum();
  }

  // Driver -------------------------------------------------------------------

  static final String USAGE = "usage: Lang ack M N | church K | store BYTES K | stream BYTES K | empty";

  static long once(String[] a, long zero) {
    if (a.length == 3 && a[0].equals("ack")) return ack(Long.parseLong(a[1]), Long.parseLong(a[2]) + zero);
    if (a.length == 2 && a[0].equals("church")) return church(Integer.parseInt(a[1]), zero);
    if (a.length == 3 && a[0].equals("store")) return store(Long.parseLong(a[1]) / 8 + zero, Long.parseLong(a[2]));
    if (a.length == 3 && a[0].equals("stream")) return stream(Long.parseLong(a[1]) / 8 + zero, Long.parseLong(a[2]));
    if (a.length == 1 && a[0].equals("empty")) return 0;
    throw new IllegalArgumentException(USAGE);
  }

  static double now() { return System.nanoTime() * 1e-9; }

  static String body(String[] a) {
    String steady = System.getenv("STEADY");
    if (steady == null) return Long.toUnsignedString(once(a, 0));
    String w = System.getenv("WARMUP");
    double warm = w == null ? 1.0 : Double.parseDouble(w), secs = Double.parseDouble(steady);
    double tw = now();
    while (now() - tw < warm) once(a, 0);
    long r, reps = 0;
    double t0 = now(), t1;
    do { r = once(a, 0); reps++; t1 = now(); } while (t1 - t0 < secs);
    return String.format("result=%s reps=%d seconds=%.6f warmup=%.3f t_start=%.6f t_end=%.6f",
                         Long.toUnsignedString(r), reps, t1 - t0, warm, t0, t1);
  }

  public static void main(String[] a) throws InterruptedException {
    String[] out = new String[1];
    Throwable[] err = new Throwable[1];
    Thread t = new Thread(null, () -> {
      try { out[0] = body(a); } catch (Throwable e) { err[0] = e; }
    }, "lang", 1L << 30);
    t.start();
    t.join();
    if (err[0] != null) { System.err.println(err[0]); System.exit(2); }
    System.out.println(out[0]);
  }
}
