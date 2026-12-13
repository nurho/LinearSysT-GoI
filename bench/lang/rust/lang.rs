//! The benchmark programs in Rust (bench/lang, version "rust").
//!
//!     lang ack M N              Ackermann's function, by ordinary recursion
//!     lang church K             2^K by Church numerals (K = 16 .. 24)
//!     lang store BYTES K        store vs stream, see below
//!     lang stream BYTES K
//!     lang empty                nothing: start up, print 0, exit
//!
//! Build: rustc -C opt-level=3 lang.rs -o lang (no crates). The result is
//! printed and the program exits. With STEADY=SECONDS in the environment
//! the computation is repeated for that long, after WARMUP seconds (default
//! 0) that are not timed, and one line is printed:
//!     result=R reps=N seconds=S warmup=W t_start=T0 t_end=T1
//! (CLOCK_MONOTONIC seconds, read with clock_gettime, as in bench/pi-memory).
//!
//! Deep recursion: the computation runs on a thread with a 1 GB stack
//! (std::thread::Builder::stack_size).

use std::env;
// std::hint::black_box is unstable before Rust 1.66, which is older than the
// Pi's apt rustc; a volatile read is the stable way to hide a value from the
// optimiser. The value is moved out bit for bit and the original forgotten, so
// nothing is dropped twice.
#[inline(never)]
fn black_box<T>(x: T) -> T {
    let r = unsafe { std::ptr::read_volatile(&x) };
    std::mem::forget(x);
    r
}
use std::process::exit;
use std::rc::Rc;

// Ackermann -------------------------------------------------------------------

fn ack(m: u64, n: u64) -> u64 {
    if m == 0 {
        n + 1
    } else if n == 0 {
        ack(m - 1, 1)
    } else {
        ack(m - 1, ack(m, n - 1))
    }
}

// Church numerals ---------------------------------------------------------------
//
// Closures are Rust closures behind a reference-counted pointer,
// Rc<dyn Fn(V) -> V>: the captured variables live in a heap block with the
// count, and the call goes through the trait object's vtable. The numerals
// are applied at many types, so a value is an enum: a number or a function.
// A numeral applies f n times in a loop, as iter does. A numeral applied to
// a numeral is exponentiation (m n = n^m), and mul multiplies; the
// expressions are those of examples/churchK.lst.

#[derive(Clone)]
enum V {
    N(u64),
    F(Rc<dyn Fn(V) -> V>),
}

fn ap(f: &V, x: V) -> V {
    match f {
        V::F(g) => g(x),
        V::N(_) => panic!("applied a number"),
    }
}

fn fun(g: impl Fn(V) -> V + 'static) -> V {
    V::F(Rc::new(g))
}

fn numeral(k: u64) -> V {
    fun(move |f| {
        fun(move |x| {
            let mut y = x;
            for _ in 0..k {
                y = ap(&f, y);
            }
            y
        })
    })
}

fn mul(m: V, n: V) -> V {
    fun(move |f| {
        let mf = ap(&m, ap(&n, f));
        fun(move |x| ap(&mf, x))
    })
}

fn church(k: u32, zero: u64) -> u64 {
    let two = || numeral(2);
    let three = || numeral(3);
    let a = |f: V, x: V| ap(&f, x);
    let two4 = || a(a(a(two(), two()), two()), two());
    let e = match k {
        16 => two4(),
        17 => mul(two4(), two()),
        18 => mul(two4(), a(two(), two())),
        19 => mul(two4(), a(three(), two())),
        20 => mul(two4(), a(a(two(), two()), two())),
        21 => mul(two4(), mul(a(a(two(), two()), two()), two())),
        22 => mul(two4(), a(three(), a(two(), two()))),
        23 => mul(two4(), mul(a(three(), a(two(), two())), two())),
        24 => mul(two4(), a(two(), a(two(), a(two(), two())))),
        _ => {
            eprintln!("church K: K must be 16 .. 24");
            exit(2)
        }
    };
    let succ = fun(|x| match x {
        V::N(n) => V::N(n + 1),
        V::F(_) => panic!("successor of a function"),
    });
    match ap(&ap(&e, succ), V::N(zero)) {
        V::N(n) => n,
        V::F(_) => panic!("result is a function"),
    }
}

// Store vs stream ---------------------------------------------------------------
//
// n = BYTES / 8 values f(i, k), each k dependent multiply-adds modulo 2^64
// (wrapping arithmetic, as bench/pi-memory/memtest.c), summed modulo 2^64.
//   store   the idiomatic intermediate: collect into a Vec<u64>, then sum it
//   stream  an iterator chain, (0..n).map(f).fold(...): no Vec
// black_box between the two halves of store stops the compiler fusing them.

const MUL: u64 = 0x9E3779B97F4A7C15;

fn f(i: u64, k: u64) -> u64 {
    let mut x = i;
    for j in 0..k {
        x = x.wrapping_mul(MUL).wrapping_add(j);
    }
    x
}

fn store(n: u64, k: u64) -> u64 {
    let v: Vec<u64> = (0..n).map(|i| f(i, k)).collect();
    let v = black_box(v);
    v.iter().fold(0u64, |s, &x| s.wrapping_add(x))
}

fn stream(n: u64, k: u64) -> u64 {
    (0..n).map(|i| f(i, k)).fold(0u64, |s, x| s.wrapping_add(x))
}

// Driver --------------------------------------------------------------------------

#[repr(C)]
struct Timespec {
    tv_sec: i64,
    tv_nsec: i64,
}
extern "C" {
    fn clock_gettime(clk: i32, ts: *mut Timespec) -> i32;
}
#[cfg(target_os = "linux")]
const CLOCK_MONOTONIC: i32 = 1;
#[cfg(target_os = "macos")]
const CLOCK_MONOTONIC: i32 = 6;

fn now() -> f64 {
    let mut ts = Timespec { tv_sec: 0, tv_nsec: 0 };
    unsafe { clock_gettime(CLOCK_MONOTONIC, &mut ts) };
    ts.tv_sec as f64 + ts.tv_nsec as f64 * 1e-9
}

const USAGE: &str = "usage: lang ack M N | church K | store BYTES K | stream BYTES K | empty";

fn num(s: &str) -> u64 {
    s.parse().unwrap_or_else(|_| {
        eprintln!("{}", USAGE);
        exit(2)
    })
}

fn once(a: &[String], zero: u64) -> u64 {
    let w: Vec<&str> = a.iter().map(|s| s.as_str()).collect();
    match w.as_slice() {
        ["ack", m, n] => ack(num(m), num(n) + zero),
        ["church", k] => church(num(k) as u32, zero),
        ["store", b, k] => store(num(b) / 8 + zero, num(k)),
        ["stream", b, k] => stream(num(b) / 8 + zero, num(k)),
        ["empty"] => 0,
        _ => {
            eprintln!("{}", USAGE);
            exit(2)
        }
    }
}

fn body(a: Vec<String>) -> String {
    let zero = black_box(0u64);
    match env::var("STEADY") {
        Err(_) => format!("{}", once(&a, zero)),
        Ok(s) => {
            let secs: f64 = s.parse().unwrap_or(1.0);
            let warm: f64 = env::var("WARMUP").ok().and_then(|w| w.parse().ok()).unwrap_or(0.0);
            let tw = now();
            while now() - tw < warm {
                black_box(once(&a, black_box(0)));
            }
            let mut reps = 0u64;
            let t0 = now();
            let (r, t1) = loop {
                let r = once(&a, black_box(0));
                reps += 1;
                let t1 = now();
                if t1 - t0 >= secs {
                    break (r, t1);
                }
            };
            format!(
                "result={} reps={} seconds={:.6} warmup={:.3} t_start={:.6} t_end={:.6}",
                r, reps, t1 - t0, warm, t0, t1
            )
        }
    }
}

fn main() {
    let a: Vec<String> = env::args().skip(1).collect();
    let h = std::thread::Builder::new()
        .stack_size(1 << 30)
        .spawn(move || body(a))
        .expect("cannot start the thread");
    match h.join() {
        Ok(s) => println!("{}", s),
        Err(_) => exit(2),
    }
}
