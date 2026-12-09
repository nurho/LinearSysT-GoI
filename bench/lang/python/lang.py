"""The benchmark programs in Python (bench/lang, versions "python" and "pypy":
the same file under CPython and PyPy).

    lang.py ack M N              Ackermann's function, by ordinary recursion
    lang.py church K             2^K by Church numerals (K = 16 .. 24)
    lang.py store BYTES K        store vs stream, see below
    lang.py stream BYTES K
    lang.py empty                nothing: start up, print 0, exit

The result is printed and the program exits. With STEADY=SECONDS in the
environment the computation is repeated for that long, after WARMUP seconds
that are not timed (default 1 under PyPy, so the JIT has compiled the hot
code, and 0 under CPython), and one line is printed:
    result=R reps=N seconds=S warmup=W t_start=T0 t_end=T1
(CLOCK_MONOTONIC seconds, as in bench/pi-memory).

With TRACEMALLOC=1 the run is traced by tracemalloc and a second line goes
to stderr: tracemalloc_peak=BYTES tracemalloc_current=BYTES (or
tracemalloc=unavailable where the implementation lacks it, as PyPy may).
Used by the memory pass of bench/lang/run.py only, never when timing.

Deep recursion: the recursion limit is raised and the computation runs on a
thread with a 1 GB stack (threading.stack_size), so ack 3 n does not
overflow the C stack of the interpreter.
"""
import os
import platform
import sys
import threading
import time

# Ackermann ------------------------------------------------------------------


def ack(m, n):
    if m == 0:
        return n + 1
    if n == 0:
        return ack(m - 1, 1)
    return ack(m - 1, ack(m, n - 1))


# Church numerals -------------------------------------------------------------
#
# Closures are Python's own: a lambda or nested function that captures its
# free variables in cells, allocated on the heap. A numeral applies f n times
# in a loop, as iter does. A numeral applied to a numeral is exponentiation
# (m n = n^m), and mul multiplies; the expressions are those of
# examples/churchK.lst.


def numeral(k):
    def take_f(f):
        def take_x(x):
            for _ in range(k):
                x = f(x)
            return x
        return take_x
    return take_f


def mul(m):
    return lambda n: lambda f: lambda x: m(n(f))(x)


def church(k, zero):
    two = lambda: numeral(2)
    three = lambda: numeral(3)
    two4 = lambda: two()(two())(two())(two())
    e = {
        16: lambda: two4(),
        17: lambda: mul(two4())(two()),
        18: lambda: mul(two4())(two()(two())),
        19: lambda: mul(two4())(three()(two())),
        20: lambda: mul(two4())(two()(two())(two())),
        21: lambda: mul(two4())(mul(two()(two())(two()))(two())),
        22: lambda: mul(two4())(three()(two()(two()))),
        23: lambda: mul(two4())(mul(three()(two()(two())))(two())),
        24: lambda: mul(two4())(two()(two()(two()(two())))),
    }[k]()
    return e(lambda x: x + 1)(zero)


# Store vs stream -------------------------------------------------------------
#
# n = BYTES // 8 values f(i, k), each k dependent multiply-adds modulo 2^64
# (as bench/pi-memory/memtest.c), summed modulo 2^64. Python's integers are
# unbounded, so every operation is masked to 64 bits.
#   store   the idiomatic intermediate: a list of the n values, then sum()
#   stream  sum() over a generator: no list
# A list holds a pointer per value and each value is its own object, so the
# list takes far more than BYTES (measured by the harness as max RSS).

MASK = (1 << 64) - 1
MUL = 0x9E3779B97F4A7C15


def f(i, k):
    x = i
    for j in range(k):
        x = (x * MUL + j) & MASK
    return x


def store(n, k):
    xs = [f(i, k) for i in range(n)]
    return sum(xs) & MASK


def stream(n, k):
    return sum(f(i, k) for i in range(n)) & MASK


# Driver ----------------------------------------------------------------------


def now():
    return time.clock_gettime(time.CLOCK_MONOTONIC)


USAGE = "usage: lang.py ack M N | church K | store BYTES K | stream BYTES K | empty"


def once(args, zero):
    if len(args) == 3 and args[0] == "ack":
        return ack(int(args[1]), int(args[2]) + zero)
    if len(args) == 2 and args[0] == "church":
        return church(int(args[1]), zero)
    if len(args) == 3 and args[0] == "store":
        return store(int(args[1]) // 8 + zero, int(args[2]))
    if len(args) == 3 and args[0] == "stream":
        return stream(int(args[1]) // 8 + zero, int(args[2]))
    if args == ["empty"]:
        return 0
    sys.exit(USAGE)


def body(args, out):
    steady = os.environ.get("STEADY")
    if steady is None:
        out.append(str(once(args, 0)))
        return
    pypy = platform.python_implementation() == "PyPy"
    warm = float(os.environ.get("WARMUP", "1" if pypy else "0"))
    tw = now()
    while now() - tw < warm:
        once(args, 0)
    secs = float(steady)
    reps = 0
    t0 = now()
    while True:
        r = once(args, 0)
        reps += 1
        t1 = now()
        if t1 - t0 >= secs:
            break
    out.append("result=%d reps=%d seconds=%.6f warmup=%.3f t_start=%.6f t_end=%.6f"
               % (r, reps, t1 - t0, warm, t0, t1))


def main():
    args = sys.argv[1:]
    if not args:
        sys.exit(USAGE)
    sys.setrecursionlimit(10 ** 8)
    threading.stack_size(1 << 30)
    traced = os.environ.get("TRACEMALLOC") == "1"
    if traced:
        try:
            import tracemalloc
            tracemalloc.start()
        except Exception:
            traced = False
            sys.stderr.write("tracemalloc=unavailable\n")
    out = []
    t = threading.Thread(target=body, args=(args, out))
    t.start()
    t.join()
    if not out:
        sys.exit(1)
    print(out[0])
    if traced:
        try:
            cur, peak = tracemalloc.get_traced_memory()
            sys.stderr.write("tracemalloc_peak=%d tracemalloc_current=%d\n" % (peak, cur))
        except Exception:
            sys.stderr.write("tracemalloc=unavailable\n")


if __name__ == "__main__":
    main()
