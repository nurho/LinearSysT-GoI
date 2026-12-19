#!/usr/bin/env python3
# HISTORICAL (24 Nov 2026): the first harness's energy meter; bench/lang uses
# bench/pi-memory/rails.py. See bench/README.md.
"""Measure the energy a program uses on a Raspberry Pi 5.

Power is a rate (watts = joules per second); energy is the total over the
run (joules). This script samples power with `vcgencmd pmic_read_adc`,
integrates it over time, and subtracts the idle power so that only the
energy due to the program is left:

    E_program = integral of (P(t) - P_idle) dt      (trapezium rule)

Usage:
    python3 energy.py [--runs 5] [--idle 10] [--settle 30] [--repeat N]
                      [--label NAME] [--csv FILE] [--trace-dir DIR] -- ./program args...

Idle power is measured twice, before and after the runs, each time after
waiting --settle seconds for the board to cool down; P_idle is their mean.
If they differ by more than 0.15 W a warning is printed: the baseline was
drifting and the "above idle" figures are less reliable.

Every run is appended to the CSV (with a header if the file is new):
    label, run, repeat, seconds, mean_w, idle_before_w, idle_after_w,
    joules_above_idle, joules_per_computation, samples, output
and, with --trace-dir, every power reading of every run is saved to
DIR/<label>-<run>.csv (seconds since start, watts) for plotting.

Notes:
* pmic_read_adc reports the Pi 5's PMIC rails (core, memory, I/O...). Their
  sum is the power the board itself uses, not what the USB supply delivers;
  that is fine for comparing programs on the same board.
* Each reading starts a vcgencmd process (~20 ms), which costs a little
  power itself. The idle baseline uses the same sampling loop, so that
  cost cancels out.
* Programs that finish in well under a second get very few samples: compile
  them with -DREPEAT=n so each run lasts a few seconds, and pass the same n
  as --repeat to get the energy per computation.
* For fair comparisons: same board, same cooling, nothing else running,
  and a fixed CPU frequency, e.g.
      echo performance | sudo tee /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor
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

HEADER = ["label", "run", "repeat", "seconds", "mean_w", "idle_before_w", "idle_after_w",
          "joules_above_idle", "joules_per_computation", "samples", "output"]


def read_power():
    """Total power in watts over all rails that report both volts and amps."""
    out = subprocess.run(["vcgencmd", "pmic_read_adc"],
                         capture_output=True, text=True, check=True).stdout
    volts, amps = {}, {}
    for line in out.splitlines():
        m = VOLT.match(line)
        if m:
            volts[m.group(1)] = float(m.group(2))
        m = AMP.match(line)
        if m:
            amps[m.group(1)] = float(m.group(2))
    return sum(volts[k] * amps[k] for k in volts if k in amps)


def integrate(samples):
    """Trapezium rule over [(t, watts)] -> joules."""
    return sum((t1 - t0) * (p0 + p1) / 2
               for (t0, p0), (t1, p1) in zip(samples, samples[1:]))


def idle_power(seconds, settle):
    """Wait for the board to settle, then return the mean idle power."""
    time.sleep(settle)
    samples = []
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        samples.append((time.monotonic(), read_power()))
    span = samples[-1][0] - samples[0][0]
    return integrate(samples) / span, len(samples)


def measure(cmd):
    samples = [(time.monotonic(), read_power())]
    start = time.monotonic()
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    while proc.poll() is None:
        samples.append((time.monotonic(), read_power()))
    end = time.monotonic()
    samples.append((end, read_power()))
    output = proc.stdout.read().strip()
    if proc.returncode != 0:
        sys.exit(f"program failed ({proc.returncode}): {output}")
    return end - start, samples, output


def safe(name):
    return re.sub(r"[^A-Za-z0-9._-]+", "_", name)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=5)
    ap.add_argument("--idle", type=float, default=10.0, help="seconds of idle measurement")
    ap.add_argument("--settle", type=float, default=30.0,
                    help="seconds to wait before each idle measurement, so the board cools down")
    ap.add_argument("--repeat", type=int, default=1,
                    help="the program runs its computation this many times (-DREPEAT)")
    ap.add_argument("--label", default=None)
    ap.add_argument("--csv", default="results.csv")
    ap.add_argument("--trace-dir", default=None, help="save every reading of every run here")
    ap.add_argument("cmd", nargs=argparse.REMAINDER)
    args = ap.parse_args()
    cmd = args.cmd[1:] if args.cmd[:1] == ["--"] else args.cmd
    if not cmd:
        ap.error("give the program to run after --")
    label = args.label or " ".join(cmd)
    if args.trace_dir:
        os.makedirs(args.trace_dir, exist_ok=True)

    print(f"settling {args.settle:.0f} s, then measuring idle for {args.idle:.0f} s...")
    idle_before, n = idle_power(args.idle, args.settle)
    print(f"idle before: {idle_before:.3f} W ({n} samples)")

    runs = []   # (seconds, samples, output)
    for r in range(1, args.runs + 1):
        secs, samples, output = measure(cmd)
        runs.append((secs, samples, output))
        total = integrate(samples)
        span = samples[-1][0] - samples[0][0]
        print(f"run {r}: {secs:.2f} s, mean {total / span:.3f} W, "
              f"{len(samples)} samples, output {output!r}")
        if args.trace_dir:
            t0 = samples[0][0]
            with open(os.path.join(args.trace_dir, f"{safe(label)}-{r}.csv"), "w", newline="") as f:
                w = csv.writer(f)
                w.writerow(["seconds", "watts"])
                w.writerows((f"{t - t0:.4f}", f"{p:.4f}") for t, p in samples)
        time.sleep(2)

    idle_after, n = idle_power(args.idle, args.settle)
    print(f"idle after:  {idle_after:.3f} W ({n} samples)")
    p_idle = (idle_before + idle_after) / 2
    if abs(idle_before - idle_after) > 0.15:
        print(f"WARNING: idle drifted by {abs(idle_before - idle_after):.2f} W; "
              "'above idle' figures are less reliable (try a longer --settle)")

    new_file = not os.path.exists(args.csv) or os.path.getsize(args.csv) == 0
    energies, times, powers = [], [], []
    with open(args.csv, "a", newline="") as f:
        w = csv.writer(f)
        if new_file:
            w.writerow(HEADER)
        for r, (secs, samples, output) in enumerate(runs, start=1):
            total = integrate(samples)
            span = samples[-1][0] - samples[0][0]
            mean_w = total / span
            above = total - p_idle * span
            energies.append(above)
            times.append(secs)
            powers.append(mean_w)
            w.writerow([label, r, args.repeat, f"{secs:.4f}", f"{mean_w:.4f}",
                        f"{idle_before:.4f}", f"{idle_after:.4f}", f"{above:.4f}",
                        f"{above / args.repeat:.6g}", len(samples), output])

    sd = statistics.stdev(energies) if len(energies) > 1 else 0.0
    print(f"{label}: mean power {statistics.mean(powers):.3f} W (idle {p_idle:.3f} W), "
          f"{statistics.mean(energies):.2f} ± {sd:.2f} J above idle per run, "
          f"{statistics.mean(times):.2f} s per run")
    if args.repeat > 1:
        print(f"  per computation (/{args.repeat}): "
              f"{statistics.mean(energies) / args.repeat:.6g} J, "
              f"{statistics.mean(times) / args.repeat:.6g} s")


if __name__ == "__main__":
    main()
