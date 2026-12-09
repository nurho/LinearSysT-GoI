#!/usr/bin/env python3
"""Check that every version of every bench/lang program gives the right
answer, before anything is measured.

    python3 bench/lang/check.py [--quick] [--versions v1,v2,...]

For each item it runs every version that has the program (built first;
versions whose toolchain is missing are reported as skipped) and compares
the answer:
  * ack and church with the closed form (ack 2 n = 2n+3, ack 3 n =
    2^(n+3)-3, church K = 2^K), and, where linsyst is available (it needs
    GHC), with `linsyst eval` on the same program, with a time limit;
  * store and stream with each other, across all conventional versions:
    every version and both modes must give the same sum.
It also runs each version once in STEADY mode (step 5) and checks the
result and the t_start/t_end line.

Exit status 1 if any answer is wrong. bench/lang/run.py also checks every
answer it measures and refuses a wrong one.
"""
import argparse
import os
import shutil
import subprocess
import sys
import time

import versions as V

FULL = (
    [("ack", [2, 3]), ("ack", [3, 2]), ("ack", [3, 3]), ("ack", [2, 24]), ("ack", [3, 8])]
    + [("church", [k]) for k in range(16, 23)]
    + [(p, [b, k]) for p in ("store", "stream") for b in (16384, 1 << 20) for k in (1, 16, 64)]
    + [("store-uarray", [1 << 20, 16]), ("store-vector", [1 << 20, 16])]
    + [("empty", [])]
)
QUICK = (
    [("ack", [2, 3]), ("ack", [3, 2]), ("ack", [3, 3]), ("church", [16]), ("church", [17])]
    + [(p, [16384, 16]) for p in ("store", "stream", "store-uarray", "store-vector")]
    + [("empty", [])]
)
# GoI programs too slow for a check run on the reversible machine
SLOW = {("goi-rev", "ack", (3, 3)), ("goi-rev", "ack", (2, 24)), ("goi-rev", "ack", (3, 8))}


def linsyst():
    """Path to linsyst, or None (on the Pi there is no GHC build)."""
    root = os.path.join(V.HERE, "..", "..")
    if not shutil.which("cabal"):
        return None
    r = subprocess.run(["cabal", "list-bin", "linsyst"], cwd=root, capture_output=True, text=True)
    p = r.stdout.strip()
    return p if r.returncode == 0 and os.path.exists(p) else None


def eval_goi(ls, prog, args, timeout=60):
    """linsyst eval on the GoI source of an item, or None if it times out."""
    src = V.goi_source(prog, args)
    # the program text is the comment at the top of the generated C
    text = src.split("*/", 1)[0].split("from:", 1)[1]
    lst = os.path.join(V.BUILD, "check-%s.lst" % V.item_name(prog, args))
    os.makedirs(V.BUILD, exist_ok=True)
    with open(lst, "w") as f:
        f.write("\n".join(l[5:] if l.startswith("     ") else l for l in text.splitlines()))
    try:
        r = subprocess.run([ls, "eval", lst], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None
    return int(r.stdout.strip()) if r.returncode == 0 else "error: " + r.stderr.strip()


def run(cmd, env=None, timeout=600):
    t = time.time()
    r = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=timeout)
    return r, time.time() - t


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--quick", action="store_true", help="a few small items only")
    ap.add_argument("--versions", default=",".join(V.VERSIONS))
    a = ap.parse_args()
    versions = a.versions.split(",")
    skipped = V.build_all(versions)
    versions = [v for v in versions if v not in skipped]
    items = QUICK if a.quick else FULL
    ls = linsyst()
    bad = 0
    sums = {}   # (BYTES, K) -> {answer: [who]}: store and stream must agree
    print("%-24s %s" % ("item", "  ".join("%-9s" % v for v in versions)))
    for prog, args in items:
        name = V.item_name(prog, args)
        want = V.expected(prog, args)
        note = ""
        if want is not None and ls and prog != "empty":
            e = eval_goi(ls, prog, args)
            if e is None:
                note = "(linsyst eval: over 60 s, not compared)"
            elif e != want:
                note = "LINSYST EVAL GIVES %s, closed form %s" % (e, want)
                bad += 1
            else:
                note = "(= linsyst eval)"
        got = {}
        cells = []
        for v in versions:
            if not V.runs_on(v, prog):
                cells.append("-")
                continue
            if (v, prog, tuple(args)) in SLOW:
                cells.append("slow")
                continue
            r, secs = run(V.command(v, prog, args))
            ans = V.parse_result(r.stdout) if r.returncode == 0 else None
            got[v] = ans
            ok = ans is not None and (want is None or ans == want)
            cells.append(("ok %.1fs" % secs) if ok else "WRONG")
            if not ok:
                bad += 1
                print("  %s %s: exit %d, printed %r, stderr %r" % (v, name, r.returncode, r.stdout[-200:], r.stderr[-300:]))
        if prog.startswith("store") or prog == "stream":
            for v, ans in got.items():
                sums.setdefault(tuple(args), {}).setdefault(ans, []).append("%s %s" % (v, prog))
        if want is None and len(set(got.values())) > 1:
            note = "VERSIONS DISAGREE: %s" % got
            bad += 1
        print("%-24s %s %s" % (name, "  ".join("%-9s" % c for c in cells), note))
        sys.stdout.flush()
    for (b, k), answers in sorted(sums.items()):
        if len(answers) > 1:
            print("STORE AND STREAM DISAGREE at %d bytes, k = %d: %s" % (b, k, answers))
            bad += 1
        else:
            print("store and stream agree at %d bytes, k = %d (%d runs)" % (b, k, sum(map(len, answers.values()))))
    print("STEADY mode (0.3 s after 0.1 s warm-up, ack 2 3):")
    env = dict(os.environ, STEADY="0.3", WARMUP="0.1")
    for v in versions:
        r, _ = run(V.command(v, "ack", [2, 3]), env=env)
        out = r.stdout
        good = ("t_start=" in out and "t_end=" in out and V.parse_result(out) == 9)
        print("  %-9s %s  %s" % (v, "ok" if good else "WRONG", out.strip()))
        bad += 0 if good else 1
    for v, why in skipped.items():
        print("skipped %s: %s" % (v, why))
    print("all answers right" if bad == 0 else "%d WRONG" % bad)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
