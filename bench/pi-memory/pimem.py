#!/usr/bin/env python3
"""Driver for the Pi 5 memory experiments (run it through run.sh).

    python3 pimem.py --out DIR --bin DIR [--quick] [--no-energy] [--no-perf]
                     [--estimate-only] [options]

A  store vs recompute (memtest): for each k, one batch: idle before, every
   size x {store, recompute} x repeats, idle after.
B  conventional Ackermann (ackstack): ack(3, n) for n = 8..16, one batch
   (idle before, repeats of every n, idle after), then one perf stat run per n.
   n goes up while the time budget allows: before each n its cost is
   predicted from the measured ns per call, and the rest are skipped (and
   recorded as skipped) if it would pass --budget seconds since START_EPOCH.

Writes into --out: a_runs.csv, a_summary.csv, a_ddr_per_mb.csv, b_runs.csv,
b_summary.csv, b_perf.csv, idle.csv, raw.log, traces/, summary.txt.
"""
import argparse
import csv
import json
import math
import os
import statistics
import subprocess
import sys
import time

import rails

KB = 1024
MB = 1024 * 1024
L2_BYTES = 512 * KB          # Pi 5: 512 KB L2 per core
L3_BYTES = 2 * MB            # Pi 5: 2 MB shared L3
FULL_SIZES = [16 * KB, 64 * KB, 256 * KB, 1 * MB, 4 * MB, 16 * MB, 64 * MB, 256 * MB]
QUICK_SIZES = [16 * KB, 64 * KB, 256 * KB]
KS = [1, 16, 64]
STORE_BYTES_PER_ELEMENT = 16   # store: 8 B written in pass 1, 8 B read in pass 2

# Same metric -> event preferences as bench/perf.sh.
PERF_METRICS = [
    ("cycles", ["cycles", "cpu_cycles"]),
    ("instructions", ["instructions", "inst_retired"]),
    ("cache-references", ["cache-references", "l1d_cache", "L1-dcache-loads"]),
    ("cache-misses", ["cache-misses", "l1d_cache_refill"]),
    ("L1-dcache-load-misses", ["L1-dcache-load-misses", "l1d_cache_refill_rd", "l1d_cache_refill"]),
    ("L2-refills", ["l2d_cache_refill"]),
    ("LLC-load-misses", ["LLC-load-misses", "ll_cache_miss_rd", "l3d_cache_refill"]),
    ("duration_ns", ["duration_time"]),
]


# --- Ackermann counts (exact, from the recursion; checked against
#     bench/mac/conventional/ack-calls.c for ack 2 3, 3 2, 3 3) -------------

def ack3(n):
    return 2 ** (n + 3) - 3


def ack_counts(n):
    """(calls, inner non-tail calls ack(m, n-1), calls with m = 0) for ack(3, n)."""
    def a2(x): return 2 * x + 3
    def c2(x): return 2 * x * x + 7 * x + 5      # calls of ack(2, x)
    def i2(x): return x * x + 3 * x + 1          # inner calls in ack(2, x)
    def l2(x): return x * x + 3 * x + 2          # m = 0 calls in ack(2, x)
    c, i, l = 1 + c2(1), i2(1), l2(1)            # ack(3, 0) = ack(2, 1)
    for j in range(1, n + 1):
        prev = ack3(j - 1)
        c, i, l = 1 + c + c2(prev), 1 + i + i2(prev), l + l2(prev)
    return c, i, l


assert ack_counts(2) == (541, 257, 258) and ack_counts(3) == (2432, 1187, 1188)   # brute force


# --- helpers --------------------------------------------------------------

def mem_available():
    try:
        for line in open("/proc/meminfo"):
            if line.startswith("MemAvailable:"):
                return int(line.split()[1]) * 1024
    except OSError:
        pass
    return None


def kv(line):
    return dict(p.split("=", 1) for p in line.split() if "=" in p)


def human(b):
    for u, k in (("MB", MB), ("KB", KB)):
        if b >= k:
            return f"{b / k:g} {u}"
    return f"{b} B"


def mean_sd(xs):
    xs = [x for x in xs if x is not None]
    if not xs:
        return None, None
    return statistics.mean(xs), (statistics.stdev(xs) if len(xs) > 1 else 0.0)


def f(v, spec):
    return "" if v is None else format(v, spec)


class Runner:
    def __init__(self, args):
        self.a = args
        self.out = args.out
        os.makedirs(os.path.join(self.out, "traces"), exist_ok=True)
        self.raw = open(os.path.join(self.out, "raw.log"), "a")
        self.idle_csv = os.path.join(self.out, "idle.csv")
        with open(self.idle_csv, "w", newline="") as fh:
            csv.writer(fh).writerow(["batch", "when", "rail", "watts", "samples"])
        self.energy = not args.no_energy
        self.groups = None
        self.cpu = None
        if hasattr(os, "sched_setaffinity") and (os.cpu_count() or 1) > 1:
            self.cpu = (os.cpu_count() or 1) - 1     # benchmark on the last core
            os.sched_setaffinity(0, {0})              # the sampler on core 0
        if self.energy:
            raw = rails.raw_output()
            open(os.path.join(self.out, "pmic_read_adc.txt"), "w").write(raw)
            self.groups = rails.Groups(rails.read_rails(), log=self.log)
        self.start = float(os.environ.get("START_EPOCH", time.time()))

    def log(self, msg):
        print(msg, flush=True)
        self.raw.write(msg + "\n")
        self.raw.flush()

    def elapsed(self):
        return time.time() - self.start

    def pin(self):
        cpu = self.cpu
        return (lambda: os.sched_setaffinity(0, {cpu})) if cpu is not None else None

    def run(self, cmd, label):
        """Run once; returns (key=value dict, energies or None, window used)."""
        if self.energy:
            secs, samples, out, rc = self._sampled(cmd)
        else:
            t = time.monotonic()
            p = subprocess.run(cmd, capture_output=True, text=True, preexec_fn=self.pin())
            secs, samples, out, rc = time.monotonic() - t, [], (p.stdout + p.stderr).strip(), p.returncode
        self.raw.write(f"$ {' '.join(cmd)}\n{out}\n")
        self.raw.flush()
        if rc != 0:
            raise RuntimeError(f"{' '.join(cmd)} failed ({rc}): {out}")
        line = [l for l in out.splitlines() if "t_start=" in l][-1]
        if samples:
            rails.save_trace(os.path.join(self.out, "traces", label + ".csv"), samples)
        return kv(line), samples

    def _sampled(self, cmd):
        samples = [rails.sample()]
        start = time.monotonic()
        proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                                preexec_fn=self.pin())
        while proc.poll() is None:
            samples.append(rails.sample())
        out = proc.communicate()[0]
        end = time.monotonic()
        samples.append(rails.sample())
        return end - start, samples, out.strip(), proc.returncode

    def idle(self, batch, when):
        if not self.energy:
            return None
        self.log(f"  idle {when} ({batch}): settle {self.a.settle:g} s, measure {self.a.idle:g} s")
        means, n = rails.idle(self.a.idle, self.a.settle)
        with open(self.idle_csv, "a", newline="") as fh:
            w = csv.writer(fh)
            for r in sorted(means):
                w.writerow([batch, when, r, f"{means[r]:.5f}", n])
            for k, v in self.groups.sums(means).items():
                w.writerow([batch, when, "SUM_" + k, f(v, ".5f"), n])
        s = self.groups.sums(means)
        self.log(f"    idle {when}: total {s['total']:.3f} W" +
                 (f", ddr {s['ddr']:.3f} W, core {s['core']:.3f} W" if s["ddr"] is not None else ""))
        return means

    def energies(self, samples, before, after, window):
        if not self.energy:
            return {k: None for k in rails.SUMS}, ""
        rail_idle = {k: (before.get(k, 0.0) + after.get(k, 0.0)) / 2 for k in set(before) | set(after)}
        idle_w = self.groups.sums(rail_idle)
        res, used = rails.energies(self.groups, samples, idle_w, window)
        if abs(self.groups.sums(before)["total"] - self.groups.sums(after)["total"]) > 0.15:
            used += "+idle_drift"
        return {k: res[k][1] for k in rails.SUMS}, used

    # --- perf ---------------------------------------------------------------

    def perf_events(self):
        perf = os.environ.get("PERF", "perf")
        try:
            p = subprocess.run([perf, "stat", "-x,", "-e", "task-clock", "--", "true"],
                               capture_output=True, text=True)
        except OSError:
            self.log("perf not found: skipping the perf runs")
            return perf, []
        if "task-clock" not in p.stderr:
            self.log("perf cannot count here (try: sudo sysctl kernel.perf_event_paranoid=1): "
                     + p.stderr.strip()[:200])
            return perf, []
        chosen = []
        for metric, evs in PERF_METRICS:
            for ev in evs:
                q = subprocess.run([perf, "stat", "-x,", "-e", ev, "--", "true"], capture_output=True, text=True)
                if any(l.split(",")[0].replace(".", "").isdigit() and ev in l for l in q.stderr.splitlines()):
                    chosen.append((metric, ev))
                    self.log(f"  perf {metric} -> {ev}")
                    break
            else:
                self.log(f"  perf {metric}: no event available (tried {' '.join(evs)})")
        return perf, chosen

    def perf_run(self, perf, chosen, cmd, tag):
        path = os.path.join(self.out, f"perf-{tag}.txt")
        evlist = ",".join(ev for _, ev in chosen)
        p = subprocess.run([perf, "stat", "-x,", "-o", path, "-e", evlist, "--"] + cmd,
                           capture_output=True, text=True, preexec_fn=self.pin())
        self.raw.write(f"$ perf stat {' '.join(cmd)}\n{p.stdout}{p.stderr}\n")
        rows = {}
        if p.returncode != 0 or not os.path.exists(path):
            self.log(f"  perf run failed for {tag}: {p.stderr.strip()[:200]}")
            return rows, p.stdout
        for line in open(path):
            parts = line.strip().split(",")
            if len(parts) < 3 or line.startswith("#"):
                continue
            for metric, ev in chosen:
                if parts[2] == ev or parts[2] in (ev + ":u",):
                    rows[metric] = (ev, parts[0], parts[1], parts[4] if len(parts) > 4 else "")
        return rows, p.stdout

    # --- experiment A -------------------------------------------------------

    def experiment_a(self):
        a = self.a
        sizes = QUICK_SIZES if a.quick else FULL_SIZES
        avail = mem_available()
        limit = avail / 4 if avail else None
        self.log(f"\n== Experiment A: store vs recompute; {a.repeats} repeats of ~{a.seconds:g} s; "
                 f"available memory {human(avail) if avail else 'unknown'}")
        rows = []
        for k in KS:
            batch = f"A-k{k}"
            before = self.idle(batch, "before")
            pending = []
            for size in sizes:
                if limit and size > limit:
                    self.log(f"  skip {human(size)}: over a quarter of available memory")
                    for mode in ("store", "recompute"):
                        rows.append({"k": k, "bytes": size, "mode": mode, "rep": "", "status": "skipped_memory"})
                    continue
                sums = {}
                for mode in ("store", "recompute"):
                    for rep in range(1, a.repeats + 1):
                        label = f"A-k{k}-{size}-{mode}-{rep}"
                        res, samples = self.run([os.path.join(a.bin, "memtest"), mode, str(size), str(k),
                                                 str(a.seconds)], label)
                        sums.setdefault(mode, res["pass_sum"])
                        pending.append((label, k, size, mode, rep, res, samples))
                        self.log(f"  k={k:<2} {human(size):>7} {mode:<9} rep {rep}: "
                                 f"{float(res['ns_per_element']):8.3f} ns/element, {res['passes']} passes")
                        time.sleep(a.gap)
                if sums.get("store") != sums.get("recompute"):
                    self.log(f"  WARNING: k={k} {human(size)}: store and recompute sums differ")
            after = self.idle(batch, "after")
            for label, k_, size, mode, rep, res, samples in pending:
                e, used = self.energies(samples, before, after,
                                        (float(res["t_start"]), float(res["t_end"]))) if self.energy else ({x: None for x in rails.SUMS}, "")
                el = int(res["elements"])
                row = {"k": k_, "bytes": size, "mode": mode, "rep": rep, "status": "ok",
                       "passes": res["passes"], "elements": el, "seconds": res["seconds"],
                       "ns_per_element": res["ns_per_element"], "pass_sum": res["pass_sum"], "window": used}
                for s in rails.SUMS:
                    row[f"{s}_j"] = f(e[s], ".5f")
                    row[f"{s}_nj_per_element"] = f(None if e[s] is None else e[s] * 1e9 / el, ".5f")
                rows.append(row)
        cols = ["k", "bytes", "mode", "rep", "status", "passes", "elements", "seconds", "ns_per_element",
                "pass_sum", "window"] + [f"{s}_{c}" for s in rails.SUMS for c in ("j", "nj_per_element")]
        write_csv(os.path.join(self.out, "a_runs.csv"), cols, rows)
        return self.summarise_a(rows)

    def summarise_a(self, rows):
        summ = []
        keyed = {}
        for r in rows:
            keyed.setdefault((r["k"], r["bytes"], r["mode"]), []).append(r)
        for (k, size, mode), rs in keyed.items():
            ok = [r for r in rs if r["status"] == "ok"]
            row = {"k": k, "bytes": size, "size": human(size), "mode": mode, "runs": len(ok),
                   "status": "ok" if ok else rs[0]["status"]}
            m, sd = mean_sd([float(r["ns_per_element"]) for r in ok])
            row["ns_per_element"], row["ns_sd"] = f(m, ".4f"), f(sd, ".4f")
            for s in rails.SUMS:
                m, sd = mean_sd([float(r[f"{s}_nj_per_element"]) for r in ok if r.get(f"{s}_nj_per_element")])
                row[f"{s}_nj_per_element"], row[f"{s}_nj_sd"] = f(m, ".5f"), f(sd, ".5f")
            summ.append(row)
        write_csv(os.path.join(self.out, "a_summary.csv"), list(summ[0].keys()), summ)
        # DDR joules per MB moved, for the sizes past the L3
        per_mb = []
        idx = {(r["k"], r["bytes"], r["mode"]): r for r in summ}
        for (k, size, mode), r in idx.items():
            if mode != "store" or size <= L3_BYTES or r["status"] != "ok":
                continue
            rc = idx.get((k, size, "recompute"), {})
            row = {"k": k, "bytes": size, "size": human(size), "bytes_moved_per_element": STORE_BYTES_PER_ELEMENT}
            for s in rails.SUMS:
                st, re_ = r.get(f"{s}_nj_per_element"), rc.get(f"{s}_nj_per_element")
                # nJ per element / bytes per element = nJ/B = J/GB; x 1e-3 -> J per MB (10^6 B)
                row[f"{s}_j_per_mb_store"] = f(float(st) / STORE_BYTES_PER_ELEMENT * 1e-3, ".6f") if st else ""
                row[f"{s}_j_per_mb_delta"] = (f((float(st) - float(re_)) / STORE_BYTES_PER_ELEMENT * 1e-3, ".6f")
                                             if st and re_ else "")
            st_ns, rc_ns = r.get("ns_per_element"), rc.get("ns_per_element")
            row["extra_ns_per_mb"] = (f((float(st_ns) - float(rc_ns)) / STORE_BYTES_PER_ELEMENT * 1e6, ".1f")
                                      if st_ns and rc_ns else "")
            per_mb.append(row)
        if per_mb:
            write_csv(os.path.join(self.out, "a_ddr_per_mb.csv"), list(per_mb[0].keys()), per_mb)
        return summ, per_mb

    # --- experiment B -------------------------------------------------------

    def predict_b(self, n, ns_per_call):
        t1 = ack_counts(n)[0] * ns_per_call * 1e-9
        one = max(self.a.seconds, t1)
        return self.a.repeats * (one + self.a.gap + 0.3), one   # energy repeats, one perf run

    def experiment_b(self, asm):
        a = self.a
        frame = asm.get("frame_bytes")
        self.log(f"\n== Experiment B: ack(3, n), n = {a.nmin}..{a.nmax}; ack frame {frame} bytes "
                 f"(from the asm); budget {a.budget:g} s, {self.elapsed():.0f} s used so far")
        before = self.idle("B", "before")
        done, rows, skipped = [], [], []
        ns_call = a.ns_per_call_guess
        idle_after_cost = (a.settle + a.idle) if self.energy else 0
        for n in range(a.nmin, a.nmax + 1):
            energy_cost, perf_one = self.predict_b(n, ns_call)
            perf_left = (sum(self.predict_b(m, ns_call)[1] for m in done) + perf_one) if not a.no_perf else 0
            if self.elapsed() + energy_cost + idle_after_cost + perf_left > a.budget:
                self.log(f"  skip n={n} and above: predicted {energy_cost + perf_one:.0f} s "
                         f"({ns_call:.2f} ns/call) would pass the {a.budget:g} s budget")
                skipped = list(range(n, a.nmax + 1))
                break
            calls = ack_counts(n)[0]
            for rep in range(1, a.repeats + 1):
                label = f"B-n{n}-{rep}"
                res, samples = self.run([os.path.join(a.bin, "ackstack"), "3", str(n), str(a.seconds)], label)
                ns = float(res["seconds"]) * 1e9 / (int(res["reps"]) * calls)
                ns_call = ns
                rows.append((label, n, rep, res, samples, ns))
                self.log(f"  n={n:<2} rep {rep}: result {res['result']}, {res['reps']} x ack, {ns:.3f} ns/call")
                time.sleep(a.gap)
            done.append(n)
        after = self.idle("B", "after")
        out = []
        for label, n, rep, res, samples, ns in rows:
            calls = ack_counts(n)[0] * int(res["reps"])
            e, used = self.energies(samples, before, after, (float(res["t_start"]), float(res["t_end"]))) \
                if self.energy else ({x: None for x in rails.SUMS}, "")
            row = {"n": n, "rep": rep, "result": res["result"], "reps": res["reps"], "seconds": res["seconds"],
                   "calls": calls, "ns_per_call": f(ns, ".4f"), "window": used}
            for s in rails.SUMS:
                row[f"{s}_j"] = f(e[s], ".5f")
                row[f"{s}_nj_per_call"] = f(None if e[s] is None else e[s] * 1e9 / calls, ".6f")
            out.append(row)
        if out:
            write_csv(os.path.join(self.out, "b_runs.csv"), list(out[0].keys()), out)
        # perf, one run per n
        perf_rows, perf = {}, None
        if not a.no_perf and done:
            self.log("\n  perf stat, one run per n")
            perf, chosen = self.perf_events()
            prows = []
            for n in done:
                if not chosen:
                    break
                got, stdout = self.perf_run(perf, chosen, [os.path.join(a.bin, "ackstack"), "3", str(n), str(a.seconds)], f"n{n}")
                reps = int(kv([l for l in stdout.splitlines() if "reps=" in l][-1]).get("reps", 1)) if "reps=" in stdout else 1
                calls = ack_counts(n)[0] * reps
                perf_rows[n] = {}
                for metric, (ev, val, unit, pct) in got.items():
                    try:
                        per = float(val) / calls
                    except ValueError:
                        per = None
                    perf_rows[n][metric] = per
                    prows.append({"n": n, "metric": metric, "event": ev, "value": val, "unit": unit,
                                  "running_pct": pct, "reps": reps, "calls": calls, "per_call": f(per, ".6g")})
                self.log(f"  n={n} perf done")
            if prows:
                write_csv(os.path.join(self.out, "b_perf.csv"), list(prows[0].keys()), prows)
        return self.summarise_b(out, done, skipped, asm, perf_rows)

    def summarise_b(self, runs, done, skipped, asm, perf_rows):
        frame = asm.get("frame_bytes")
        model = asm.get("model")
        summ = []
        for n in list(done) + list(skipped):
            calls, inner, leaves = ack_counts(n)
            if model == "loop":
                frames = inner + 1
            elif model == "branch-early-exit":
                frames = calls - leaves
            else:
                frames = calls
            stack = ack3(n) * frame if frame is not None else None
            row = {"n": n, "status": "ok" if n in done else "skipped_budget", "A_3_n": ack3(n),
                   "calls": calls, "inner_calls": inner, "m0_calls": leaves, "frame_bytes": frame,
                   "stack_bytes_A_x_frame": stack,
                   "passes_L2_512KB": "" if stack is None else ("yes" if stack > L2_BYTES else "no"),
                   "passes_L3_2MB": "" if stack is None else ("yes" if stack > L3_BYTES else "no"),
                   "frames_written": frames, "frame_bytes_written": None if frame is None else frames * frame}
            rs = [r for r in runs if r["n"] == n]
            m, sd = mean_sd([float(r["ns_per_call"]) for r in rs])
            row["ns_per_call"], row["ns_sd"] = f(m, ".4f"), f(sd, ".4f")
            for s in rails.SUMS:
                m, sd = mean_sd([float(r[f"{s}_nj_per_call"]) for r in rs if r.get(f"{s}_nj_per_call")])
                row[f"{s}_nj_per_call"], row[f"{s}_nj_sd"] = f(m, ".6f"), f(sd, ".6f")
            for metric, _ in PERF_METRICS:
                row[f"perf_{metric}_per_call"] = f(perf_rows.get(n, {}).get(metric), ".6g")
            summ.append(row)
        if summ:
            write_csv(os.path.join(self.out, "b_summary.csv"), list(summ[0].keys()), summ)
        return summ


def write_csv(path, cols, rows):
    with open(path, "w", newline="") as fh:
        w = csv.DictWriter(fh, fieldnames=cols, extrasaction="ignore")
        w.writeheader()
        for r in rows:
            w.writerow({c: ("" if r.get(c) is None else r.get(c)) for c in cols})


def ack_model(info):
    """Which ack calls write a frame, from asm_info's view of the main ack."""
    main = info.get("ack") or next(iter(info.values()), {})
    if main.get("tail_branches", 0) == 0:
        model = "loop"            # tail calls became loops: a frame per non-tail call (+ the first)
    elif main.get("early_exit"):
        model = "branch-early-exit"   # every call with m > 0 runs the prologue
    else:
        model = "branch"          # every call runs the prologue
    return dict(main, model=model, functions=sorted(info))


def estimate(a, ns_per_call):
    """Seconds for the whole run (A, B, idles, perf), and the n of B that fit."""
    sizes = QUICK_SIZES if a.quick else FULL_SIZES
    avail = mem_available()
    sizes = [s for s in sizes if not avail or s <= avail / 4]
    idle_cost = 0 if a.no_energy else (a.settle + a.idle)
    t_a = 0.0
    for k in KS:
        t_a += 2 * idle_cost
        for s in sizes:
            for store in (True, False):
                n = s // 8
                pass_t = n * (k * 1.2 + (3.0 if store else 0.3)) * 1e-9   # guess: ~1.2 ns per madd
                one = math.ceil(a.seconds / pass_t) * pass_t if pass_t < a.seconds else pass_t
                t_a += a.repeats * (one + a.gap + 0.4)
    t_b, fits = 2 * idle_cost, []
    budget_left = a.budget - t_a - 60
    for n in range(a.nmin, a.nmax + 1):
        one = max(a.seconds, ack_counts(n)[0] * ns_per_call * 1e-9)
        cost = a.repeats * (one + a.gap + 0.3) + (0 if a.no_perf else one)
        if t_b + cost > budget_left:
            break
        t_b += cost
        fits.append(n)
    return t_a, t_b, fits


def table(rows, cols, heads):
    widths = [max(len(h), *(len(str(r.get(c, ""))) for r in rows)) for c, h in zip(cols, heads)]
    lines = ["  ".join(h.rjust(w) for h, w in zip(heads, widths))]
    lines += ["  ".join(str(r.get(c, "")).rjust(w) for c, w in zip(cols, widths)) for r in rows]
    return "\n".join(lines)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", required=True)
    ap.add_argument("--bin", required=True, help="directory with memtest, ackstack and ack-asm.json")
    ap.add_argument("--quick", action="store_true", help="tiny sizes, short runs; implies --no-energy --no-perf")
    ap.add_argument("--no-energy", action="store_true")
    ap.add_argument("--no-perf", action="store_true")
    ap.add_argument("--estimate-only", action="store_true")
    ap.add_argument("--seconds", type=float, default=3.0, help="length of one measured run")
    ap.add_argument("--repeats", type=int, default=3)
    ap.add_argument("--settle", type=float, default=30.0, help="seconds to wait before each idle measurement")
    ap.add_argument("--idle", type=float, default=10.0, help="seconds of each idle measurement")
    ap.add_argument("--gap", type=float, default=1.0, help="seconds between runs")
    ap.add_argument("--budget", type=float, default=1800.0, help="stop adding n in B past this many seconds")
    ap.add_argument("--nmin", type=int, default=8)
    ap.add_argument("--nmax", type=int, default=16)
    ap.add_argument("--sizes", default=None, help="comma-separated sizes in bytes (for testing)")
    ap.add_argument("--ks", default=None, help="comma-separated k values (for testing)")
    ap.add_argument("--ns-per-call-guess", type=float, default=8.0,
                    help="for the estimate before B has measured anything")
    a = ap.parse_args()
    global FULL_SIZES, QUICK_SIZES, KS
    if a.sizes:
        FULL_SIZES = QUICK_SIZES = [int(x) for x in a.sizes.split(",")]
    if a.ks:
        KS = [int(x) for x in a.ks.split(",")]
    if a.quick:
        a.no_energy = a.no_perf = True
        a.seconds, a.repeats, a.gap, a.settle, a.idle = 0.2, 2, 0.0, 0.0, 0.0
        a.nmax = min(a.nmax, 10)

    t_a, t_b, fits = estimate(a, a.ns_per_call_guess)
    skipped = [n for n in range(a.nmin, a.nmax + 1) if n not in fits]
    est = (f"Estimated run time: A {t_a / 60:.1f} min, B {t_b / 60:.1f} min, total about "
           f"{(t_a + t_b) / 60 + 1:.0f} min (B guessed at {a.ns_per_call_guess:g} ns per call; "
           f"n = {fits[0] if fits else '-'}..{fits[-1] if fits else '-'} expected to fit"
           + (f", n = {skipped[0]}..{skipped[-1]} expected to be skipped by the {a.budget / 60:.0f}-minute budget"
              if skipped else "") + ")")
    if a.estimate_only:
        print(est, flush=True)
        return

    r = Runner(a)
    r.log(est)
    asm = ack_model(json.load(open(os.path.join(a.bin, "ack-asm.json"))))
    r.log(f"ack in the asm: {json.dumps(asm)}")
    a_summ, per_mb = r.experiment_a()
    b_summ = r.experiment_b(asm)

    lines = ["", "=" * 78, "Experiment A: store vs recompute (means of the repeats)"]
    rows = []
    idx = {(x["k"], x["bytes"], x["mode"]): x for x in a_summ}
    for k in KS:
        for size in (QUICK_SIZES if a.quick else FULL_SIZES):
            s, c = idx.get((k, size, "store"), {}), idx.get((k, size, "recompute"), {})
            if not s:
                continue
            rows.append({"k": k, "size": human(size), "st_ns": s.get("ns_per_element") or s.get("status"),
                         "rc_ns": c.get("ns_per_element", ""),
                         "st_ddr": s.get("ddr_nj_per_element", ""), "rc_ddr": c.get("ddr_nj_per_element", ""),
                         "st_core": s.get("core_nj_per_element", ""), "rc_core": c.get("core_nj_per_element", ""),
                         "st_tot": s.get("total_nj_per_element", ""), "rc_tot": c.get("total_nj_per_element", "")})
    lines.append(table(rows, ["k", "size", "st_ns", "rc_ns", "st_ddr", "rc_ddr", "st_core", "rc_core", "st_tot", "rc_tot"],
                       ["k", "size", "store ns/el", "recomp ns/el", "store DDR nJ", "recomp DDR nJ",
                        "store core nJ", "recomp core nJ", "store tot nJ", "recomp tot nJ"]))
    if per_mb:
        lines += ["", "DDR (and total) joules per MB moved, sizes past the 2 MB L3 "
                  "(store moves 16 B per element; delta = store minus recompute)"]
        lines.append(table(per_mb, ["k", "size", "ddr_j_per_mb_store", "ddr_j_per_mb_delta", "total_j_per_mb_delta",
                                    "extra_ns_per_mb"],
                           ["k", "size", "DDR J/MB (store)", "DDR J/MB (delta)", "total J/MB (delta)", "extra ns/MB"]))
    lines += ["", f"Experiment B: ack(3, n); frame {asm.get('frame_bytes')} B, model '{asm.get('model')}' "
              "(stack = A(3,n) x frame; L2 512 KB, L3 2 MB)"]
    lines.append(table(b_summ, ["n", "status", "A_3_n", "stack_bytes_A_x_frame", "passes_L2_512KB", "passes_L3_2MB",
                                "ns_per_call", "ddr_nj_per_call", "core_nj_per_call", "total_nj_per_call",
                                "perf_L2-refills_per_call", "perf_LLC-load-misses_per_call"],
                       ["n", "status", "A(3,n)", "stack B", ">L2", ">L3", "ns/call", "DDR nJ/call",
                        "core nJ/call", "total nJ/call", "L2 refill/call", "LLC miss/call"]))
    if r.energy:
        wins = {}
        for name in ("a_runs.csv", "b_runs.csv"):
            path = os.path.join(a.out, name)
            if os.path.exists(path):
                for row in csv.DictReader(open(path)):
                    if row.get("window"):
                        wins[row["window"]] = wins.get(row["window"], 0) + 1
        lines.append("\nEnergy windows: " + ", ".join(f"{k} {v}" for k, v in sorted(wins.items())) +
                     "  (program = the program's own timed window; span = whole process, used when the"
                     " clocks did not line up; +idle_drift = idle moved by over 0.15 W in that batch)")
    if r.energy and not r.groups.ok:
        lines.append("\nNOTE: rail names were not as expected, so only the total is reported (see pmic_read_adc.txt).")
    text = "\n".join(lines)
    r.log(text)
    open(os.path.join(a.out, "summary.txt"), "w").write(est + "\n" + text + "\n")


if __name__ == "__main__":
    main()
