#!/usr/bin/env python3
"""Per-rail power and energy on a Raspberry Pi 5, from `vcgencmd pmic_read_adc`.

The same method as bench/energy.py (which is left as it is), but every rail is
kept separately instead of only their total:

* each reading pairs a rail's current (NAME_A current(..)=xA) with its
  voltage (NAME_V volt(..)=yV) to give watts for that rail;
* three sums are reported:
    ddr    every rail whose name contains "DDR" (Pi 5: DDR_VDD2, DDR_VDDQ);
    core   VDD_CORE;
    total  every rail that reports both current and voltage;
* idle is measured per rail, before and after a batch (after waiting
  --settle seconds), and the idle of a sum is the sum of its rails' idles;
* energy above idle for each sum is  E = integral of (P(t) - P_idle) dt
  (trapezium rule), over the program's own timed window if it prints
  t_start=... t_end=... (CLOCK_MONOTONIC seconds), else over the whole run.

If the rail names are not what is expected (no DDR rail, or no VDD_CORE), the
names are printed once and only the total is reported (ddr and core empty).

As a module it is used by pimem.py. As a script it is a drop-in alternative
to energy.py for any program:

    python3 rails.py [--runs 5] [--idle 10] [--settle 30] [--repeat N]
                     [--label NAME] [--csv FILE] [--trace-dir DIR] -- ./program args...

The CSV gets one row per run: label, run, repeat, seconds, window, then for
each of ddr, core, total: mean W, idle W, joules above idle, joules per
computation. VCGENCMD (environment) names the vcgencmd binary.
"""
import argparse
import csv
import os
import re
import statistics
import subprocess
import sys
import time

VOLT = re.compile(r"^\s*(\S+)_V volt\(\d+\)=([\d.]+)V")
AMP = re.compile(r"^\s*(\S+)_A current\(\d+\)=([\d.]+)A")
SUMS = ("ddr", "core", "total")


def vcgencmd():
    return os.environ.get("VCGENCMD", "vcgencmd")


def read_rails():
    """{rail: watts} for every rail that reports both volts and amps."""
    out = subprocess.run([vcgencmd(), "pmic_read_adc"],
                         capture_output=True, text=True, check=True).stdout
    volts, amps = {}, {}
    for line in out.splitlines():
        m = VOLT.match(line)
        if m:
            volts[m.group(1)] = float(m.group(2))
        m = AMP.match(line)
        if m:
            amps[m.group(1)] = float(m.group(2))
    return {k: volts[k] * amps[k] for k in volts if k in amps}


def raw_output():
    return subprocess.run([vcgencmd(), "pmic_read_adc"], capture_output=True, text=True).stdout


class Groups:
    """Which rails make up ddr, core and total. Decided from the first reading."""

    def __init__(self, rails, log=print):
        names = sorted(rails)
        self.names = names
        self.ddr = [n for n in names if "DDR" in n.upper()]
        self.core = [n for n in names if n.upper() == "VDD_CORE"]
        self.ok = bool(self.ddr) and bool(self.core) and bool(names)
        if not names:
            log("WARNING: pmic_read_adc gave no rail with both a current and a voltage")
        elif not self.ok:
            log("WARNING: rail names are not as expected (want some *DDR* rail and VDD_CORE);")
            log("         reporting the total only. Rails seen: " + ", ".join(names))
        else:
            log(f"rails: ddr = {'+'.join(self.ddr)}; core = {'+'.join(self.core)}; "
                f"total = all {len(names)} rails")

    def sums(self, rails):
        """{ddr, core, total: watts}; ddr and core are None when not available."""
        total = sum(rails.values())
        if not self.ok:
            return {"ddr": None, "core": None, "total": total}
        return {"ddr": sum(rails.get(n, 0.0) for n in self.ddr),
                "core": sum(rails.get(n, 0.0) for n in self.core),
                "total": total}


def sample():
    """One reading: (time, {rail: watts}); time is the middle of the call."""
    t0 = time.monotonic()
    r = read_rails()
    return ((t0 + time.monotonic()) / 2, r)


def integrate(samples, key, a=None, b=None):
    """Integral of the piecewise-linear signal samples[i] = (t, {key: W}) over
    [a, b] (clipped to the samples), and the length of that interval."""
    pts = [(t, v[key]) for t, v in samples if v.get(key) is not None]
    if len(pts) < 2:
        return 0.0, 0.0
    lo = pts[0][0] if a is None else max(a, pts[0][0])
    hi = pts[-1][0] if b is None else min(b, pts[-1][0])
    if hi <= lo:
        return 0.0, 0.0
    total = 0.0
    for (t0, p0), (t1, p1) in zip(pts, pts[1:]):
        s, e = max(t0, lo), min(t1, hi)
        if e <= s:
            continue
        ps = p0 + (p1 - p0) * (s - t0) / (t1 - t0)
        pe = p0 + (p1 - p0) * (e - t0) / (t1 - t0)
        total += (e - s) * (ps + pe) / 2
    return total, hi - lo


def idle(seconds, settle, log=print):
    """Wait settle seconds, then sample for seconds: {rail: mean W}, n samples."""
    if settle > 0:
        time.sleep(settle)
    samples = []
    end = time.monotonic() + seconds
    while time.monotonic() < end or len(samples) < 2:
        samples.append(sample())
    names = set().union(*(r for _, r in samples))
    means = {}
    for n in names:
        e, span = integrate([(t, r) for t, r in samples], n)
        means[n] = e / span if span > 0 else samples[0][1].get(n, 0.0)
    return means, len(samples)


def idle_sums(groups, rail_idle):
    return groups.sums(rail_idle)


def window_of(output):
    """(t_start, t_end) printed by the program, or None."""
    a = re.search(r"\bt_start=([\d.]+)", output)
    b = re.search(r"\bt_end=([\d.]+)", output)
    return (float(a.group(1)), float(b.group(1))) if a and b else None


def run_sampled(cmd, sample_power=True):
    """Run cmd, sampling power while it runs. Returns (seconds, samples, output, rc)."""
    samples = [sample()] if sample_power else []
    start = time.monotonic()
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if sample_power:
        while proc.poll() is None:
            samples.append(sample())
    out = proc.communicate()[0]
    end = time.monotonic()
    if sample_power:
        samples.append(sample())
    return end - start, samples, out.strip(), proc.returncode


def energies(groups, samples, idle_w, window):
    """{sum: (mean W, joules above idle)} over window (or the whole run), and
    the window actually used ('program' or 'span')."""
    sums = [(t, groups.sums(r)) for t, r in samples]
    used = "span"
    a = b = None
    if window and len(sums) >= 2 and window[0] >= sums[0][0] - 0.05 and window[1] <= sums[-1][0] + 0.05:
        a, b = window
        used = "program"
    res = {}
    for k in SUMS:
        if idle_w.get(k) is None or sums[0][1].get(k) is None:
            res[k] = (None, None)
            continue
        e, span = integrate(sums, k, a, b)
        res[k] = ((e / span) if span > 0 else None, e - idle_w[k] * span)
    return res, used


def save_trace(path, samples):
    names = sorted(set().union(*(r for _, r in samples))) if samples else []
    with open(path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["seconds"] + names)
        t0 = samples[0][0] if samples else 0
        for t, r in samples:
            w.writerow([f"{t - t0:.4f}"] + [f"{r.get(n, 0.0):.5f}" for n in names])


def fmt(v, spec=".4f"):
    return "" if v is None else format(v, spec)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--runs", type=int, default=5)
    ap.add_argument("--idle", type=float, default=10.0)
    ap.add_argument("--settle", type=float, default=30.0)
    ap.add_argument("--repeat", type=int, default=1)
    ap.add_argument("--label", default=None)
    ap.add_argument("--csv", default="results-rails.csv")
    ap.add_argument("--trace-dir", default=None)
    ap.add_argument("cmd", nargs=argparse.REMAINDER)
    args = ap.parse_args()
    cmd = args.cmd[1:] if args.cmd[:1] == ["--"] else args.cmd
    if not cmd:
        ap.error("give the program to run after --")
    label = args.label or " ".join(cmd)
    groups = Groups(read_rails())
    before, n = idle(args.idle, args.settle)
    print(f"idle before: {groups.sums(before)['total']:.3f} W total ({n} samples)")
    runs = []
    for r in range(1, args.runs + 1):
        secs, samples, out, rc = run_sampled(cmd)
        if rc != 0:
            sys.exit(f"program failed ({rc}): {out}")
        runs.append((secs, samples, out))
        if args.trace_dir:
            os.makedirs(args.trace_dir, exist_ok=True)
            save_trace(os.path.join(args.trace_dir, f"{re.sub(r'[^A-Za-z0-9._-]+', '_', label)}-{r}.csv"), samples)
        print(f"run {r}: {secs:.2f} s, {len(samples)} samples, output {out!r}")
        time.sleep(2)
    after, n = idle(args.idle, args.settle)
    print(f"idle after:  {groups.sums(after)['total']:.3f} W total ({n} samples)")
    rail_idle = {k: (before.get(k, 0.0) + after.get(k, 0.0)) / 2 for k in set(before) | set(after)}
    idle_w = groups.sums(rail_idle)
    new = not os.path.exists(args.csv) or os.path.getsize(args.csv) == 0
    per = {k: [] for k in SUMS}
    with open(args.csv, "a", newline="") as f:
        w = csv.writer(f)
        if new:
            w.writerow(["label", "run", "repeat", "seconds", "window"] +
                       [f"{k}_{c}" for k in SUMS for c in ("mean_w", "idle_w", "joules_above_idle", "joules_per_computation")])
        for r, (secs, samples, out) in enumerate(runs, start=1):
            res, used = energies(groups, samples, idle_w, window_of(out))
            row = [label, r, args.repeat, f"{secs:.4f}", used]
            for k in SUMS:
                mean_w, e = res[k]
                row += [fmt(mean_w), fmt(idle_w[k]), fmt(e), fmt(None if e is None else e / args.repeat, ".6g")]
                if e is not None:
                    per[k].append(e)
            w.writerow(row)
    for k in SUMS:
        if per[k]:
            sd = statistics.stdev(per[k]) if len(per[k]) > 1 else 0.0
            print(f"{label} {k}: {statistics.mean(per[k]):.3f} ± {sd:.3f} J above idle per run")


if __name__ == "__main__":
    main()
