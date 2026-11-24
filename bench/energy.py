#!/usr/bin/env python3
"""Measure the energy a program uses on a Raspberry Pi 5.

Power is a rate (watts = joules per second); energy is the total over the
run (joules). This script samples power with `vcgencmd pmic_read_adc`,
integrates it over time, and subtracts the idle power so that only the
energy due to the program is left:

    E_program = integral of (P(t) - P_idle) dt      (trapezium rule)

Usage:
    python3 energy.py [--runs 5] [--idle 10] [--label NAME] [--repeat N] -- ./program args...

It prints one line per run and a summary, and appends every run to
results.csv (label, run, seconds, mean watts, idle watts, joules above idle,
samples, program output).

Notes:
* pmic_read_adc reports the Pi 5's PMIC rails (core, memory, I/O...). Their
  sum is the power the board itself uses, not what the USB supply delivers;
  that is fine for comparing programs on the same board.
* Each reading starts a vcgencmd process (several ms), which costs a little
  power itself. The idle baseline is measured with the same sampling loop,
  so that cost cancels out.
* Programs that finish in well under a second get very few samples: compile
  them with -DREPEAT=n so each run lasts at least a few seconds.
* For fair comparisons: same board, same cooling, nothing else running,
  and a fixed CPU frequency, e.g.
      echo performance | sudo tee /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor
"""
import argparse
import csv
import re
import statistics
import subprocess
import sys
import time

VOLT = re.compile(r"^\s*(\S+)_V volt\(\d+\)=([\d.]+)V")
AMP = re.compile(r"^\s*(\S+)_A current\(\d+\)=([\d.]+)A")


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


def idle_power(seconds):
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--runs", type=int, default=5)
    ap.add_argument("--idle", type=float, default=10.0, help="seconds of idle baseline")
    ap.add_argument("--label", default=None)
    ap.add_argument("--repeat", type=int, default=1,
                    help="the program runs its computation this many times (-DREPEAT); "
                         "the summary is also given per computation")
    ap.add_argument("--csv", default="results.csv")
    ap.add_argument("cmd", nargs=argparse.REMAINDER)
    args = ap.parse_args()
    cmd = args.cmd[1:] if args.cmd[:1] == ["--"] else args.cmd
    if not cmd:
        ap.error("give the program to run after --")
    label = args.label or " ".join(cmd)

    p_idle, n_idle = idle_power(args.idle)
    print(f"idle: {p_idle:.3f} W ({n_idle} samples over {args.idle:.0f} s)")

    energies, times = [], []
    with open(args.csv, "a", newline="") as f:
        w = csv.writer(f)
        for r in range(1, args.runs + 1):
            secs, samples, output = measure(cmd)
            total = integrate(samples)
            span = samples[-1][0] - samples[0][0]
            mean_w = total / span if span > 0 else float("nan")
            above = total - p_idle * span
            energies.append(above)
            times.append(secs)
            print(f"run {r}: {secs:.2f} s, mean {mean_w:.3f} W, "
                  f"{above:.2f} J above idle, {len(samples)} samples, output {output!r}")
            w.writerow([label, r, f"{secs:.4f}", f"{mean_w:.4f}", f"{p_idle:.4f}",
                        f"{above:.4f}", len(samples), output])
            time.sleep(2)  # let the board settle between runs

    sd = statistics.stdev(energies) if len(energies) > 1 else 0.0
    mean_e = statistics.mean(energies)
    print(f"{label}: {mean_e:.2f} ± {sd:.2f} J above idle, "
          f"{statistics.mean(times):.2f} s per run")
    if args.repeat > 1:
        print(f"  per computation (/{args.repeat}): {mean_e / args.repeat:.6g} J, "
              f"{statistics.mean(times) / args.repeat:.6g} s")


if __name__ == "__main__":
    main()
