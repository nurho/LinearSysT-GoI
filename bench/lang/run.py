#!/usr/bin/env python3
"""Measure the bench/lang programs on a Raspberry Pi 5: time, per-rail energy,
memory and hardware counters, under controlled CPU-frequency conditions.

    python3 bench/lang/run.py SCRIPT [options]

Scripts (each one at most --max-minutes long per invocation, 45 by default;
run the same command again to resume where it stopped):

  calibrate    For each version and family (ack2 = ack 2 n, ack3 = ack 3 n,
               church = church K) find the inputs whose single run takes
               about 3, 10 and 30 s; saved to bench/lang/calibration.json.
               Also decides church 23 and 24 (only if one goi-rev church 22
               run takes under 3 s and memory allows). Run this first.
  a-core       Experiment A (blocks of N back-to-back runs, the same N for
               every version of a program): ack 2 3, ack 3 2, ack 3 3,
               ack 2 24, church 16..22 (23, 24), EMPTY.
  a-store      Experiment A for store vs stream: 16 KB .. 256 MB in powers
               of 4, k = 1, 16, 64; Haskell list, UArray and Vector.
  b-ack2, b-ack3, b-church
               Experiment B (single runs of 3 s or more) on the calibrated
               inputs, shared between versions where they can be.
  b-store      Experiment B for the store/stream items that left a-store.
  memory       The instrumented pass (one run of each item, not timed): GoI
               MEMSTATS + STACKSPLIT + WRITESTATS (and the jump's records and
               arena), GHC +RTS -s, Java -Xlog:gc, Python/PyPy tracemalloc.
  steady       STEADY mode (repeat in process for --steady seconds after a
               warm-up), 5 repeats.
  sweep        A subset of A at 4 fixed frequencies (userspace governor).
  default-gov  The same subset under the boot's default governor.

Every measured launch is

    /usr/bin/time -v -o T  perf stat -x, -e EVENTS -o P --  blockrun N EXPECT -- PROGRAM ARGS

(STEADY launches leave out blockrun: the program prints its own window).
blockrun (bench/lang/blockrun.c) checks every answer; a wrong one stops the
script. The power rails are read (bench/pi-memory/rails.py) by this process,
pinned to core 0, while the program runs pinned to core 3; energy is cut to
the t_start..t_end window that blockrun or the program prints.

Exit status: 0 finished (or --estimate-only), 75 stopped by --max-minutes
with work left (run it again; `while :; do python3 bench/lang/run.py a-core;
[ $? -eq 75 ] || break; done` chains invocations), 2 stopped for a reason it
prints (condition, wrong answer, missing tool).

Conditions: --condition performance (the default: governor performance at
the maximum frequency), default (the boot governor), userspace-KHZ. Setting
a governor needs sudo; if `sudo -n` cannot, the script prints the exact
command and stops. It never runs in a condition it could not set.

Output: bench/results-YYYY-MM-DD-lang-SCRIPT/ (see docs/methodology.md):
runs.csv (one row per measured launch, the same columns for every version),
order.csv, plan.json, skipped.csv, state.csv, idle.csv, machine.txt,
memory.csv, raw.log. Summarise with bench/lang/summarise.py DIR.
"""
import argparse
import csv
import datetime
import glob
import gzip
import json
import math
import os
import platform
import random
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
BENCH = os.path.dirname(HERE)
sys.path.insert(0, os.path.join(BENCH, "pi-memory"))
import rails  # noqa: E402
import versions as V  # noqa: E402

CPUFREQ = "/sys/devices/system/cpu/cpufreq"
CALIBRATION = os.path.join(HERE, "calibration.json")
SIZES = [16384 * 4 ** i for i in range(8)]          # 16 KB .. 256 MB
KS = (1, 16, 64)
TARGETS = (3.0, 10.0, 30.0)
# perf events, in the order of the spec; "a|b" takes the first that exists
WANTED = ["cycles", "instructions", "l1d_cache", "l1d_cache_refill", "l1d_cache_wb",
          "l2d_cache", "l2d_cache_refill", "l2d_cache_wb", "ll_cache_miss_rd",
          "mem_access", "mem_access_wr|st_spec", "bus_access"]
PER_GROUP = 4          # events besides cycles and instructions in one launch
# the sweep and default-gov subset: programs whose cost is computation, not
# start-up (a start-up-dominated block costs Java/PyPy many minutes per round)
SUBSET = ["church-22", "store-16777216-16", "stream-16777216-16"]
STEADY_ITEMS = ["ack-3-2", "ack-3-8", "church-20", "store-1048576-16", "stream-1048576-16"]
# known to be far beyond any budget: never piloted (docs/jump.md)
# goi-rev ack 3 3 is 227.6 G machine steps: about 1-2 minutes on the Pi at the
# measured 2-3 G steps/s, so it is measured in B (raise --max-run to cover it).
INFEASIBLE = {("goi-rev", "ack-3-8"): "ack 3 n on the reversible machine is infeasible for n > 3"}
# the memory pass samples the token at every step (5-10x slower): skip there
MEMORY_INFEASIBLE = {("goi-rev", "ack-3-3"): "memory pass: 227.6 G steps with per-step sampling; measured on the Mac (bench/mac)",
                     ("goi-rev", "church-24"): "church-24 does not link: s stacks over 4 GB of .bss"}
CAL_LIMIT = {("goi-rev", "ack3"): (3, "ack 3 4 on the reversible machine is far beyond any budget"),
             # church-24's static s stacks pass 4 GB of .bss, which the default
             # AArch64 code model cannot address (the link fails); stop at 23
             ("goi-rev", "church"): (23, "church-24 does not link: s stacks over 4 GB of .bss"),
             ("goi-jump", "church"): (23, "church-24 not built for the GoI versions (see goi-rev)")}
# calibration points measured whatever the prediction says (with --max-run as
# the timeout): the reversible machine's ack 3 3, one of the paper's programs
FORCE_CAL = {("goi-rev", "ack3"): 3}
# the -nokb versions (old network, no known-base) and goi-jump-opt (the same
# machine, other C) share these limits
for _d in (INFEASIBLE, MEMORY_INFEASIBLE, CAL_LIMIT, FORCE_CAL):
    for (_v, _k), _r in list(_d.items()):
        _d.setdefault((_v + "-nokb", _k), _r)
        if _v == "goi-jump":
            _d.setdefault(("goi-jump-opt", _k), _r)


def ack2_grid():
    """3, 4, 6, 8, 12, 17, 24, 34, 48, ...: steps of sqrt 2 through 3 and 24."""
    g = set()
    for j in range(-6, 40):
        g.add(int(round(24 * 2 ** (j / 2))))
    return sorted(x for x in g if 3 <= x <= 1 << 24)


FAMILIES = {
    "ack2": {"prog": "ack", "args": lambda p: [2, p], "grid": ack2_grid},
    "ack3": {"prog": "ack", "args": lambda p: [3, p], "grid": lambda: list(range(2, 17))},
    "church": {"prog": "church", "args": lambda p: [p], "grid": lambda: list(range(16, 25))},
}


def family_item(fam, p):
    f = FAMILIES[fam]
    return V.item_name(f["prog"], f["args"](p))


def nice_ceil(x):
    """Round up to 1, 2, 3 or 5 times a power of ten."""
    if x <= 1:
        return 1
    e = 10 ** math.floor(math.log10(x))
    for m in (1, 2, 3, 5, 10):
        if m * e >= x - 1e-9:
            return int(m * e)
    return int(10 * e)


def fmt(v, spec=".6g"):
    return "" if v is None else format(v, spec)


class Stop(Exception):
    """Stop the script with a message (and a non-zero status)."""


# --- the program wrapper ---------------------------------------------------------

def run_proc(cmd, env=None, timeout=None, pin=None, sample=False):
    """Run cmd in its own process group, stdout and stderr to files. While it
    runs, read the power rails if sample. Returns a dict: rc, out, err, secs,
    samples, timed_out."""
    fo, fe = tempfile.TemporaryFile("w+"), tempfile.TemporaryFile("w+")
    samples = [rails.sample()] if sample else []
    t0 = time.monotonic()
    p = subprocess.Popen(cmd, stdout=fo, stderr=fe, env=env, preexec_fn=pin, start_new_session=True)
    timed_out = False
    while True:
        if sample:
            samples.append(rails.sample())
            if p.poll() is not None:
                break
        else:
            try:
                p.wait(timeout=0.5 if timeout else None)
                break
            except subprocess.TimeoutExpired:
                pass
        if timeout and time.monotonic() - t0 > timeout:
            timed_out = True
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except OSError:
                pass
            p.wait()
            break
    secs = time.monotonic() - t0
    if sample:
        samples.append(rails.sample())
    fo.seek(0)
    fe.seek(0)
    return {"rc": p.returncode, "out": fo.read(), "err": fe.read(), "secs": secs,
            "samples": samples, "timed_out": timed_out}


def kv(text):
    """key=value pairs of the last line that has t_start=."""
    lines = [l for l in text.splitlines() if "t_start=" in l]
    if not lines:
        return {}
    return dict(re.findall(r"(\w+)=(\S+)", lines[-1]))


def parse_time(path):
    """Fields of /usr/bin/time -v (GNU) or -l (BSD)."""
    r = {}
    try:
        text = open(path).read()
    except OSError:
        return r
    gnu = {"time_max_rss_kb": r"Maximum resident set size \(kbytes\): (\d+)",
           "major_faults": r"Major \(requiring I/O\) page faults: (\d+)",
           "minor_faults": r"Minor \(reclaiming a frame\) page faults: (\d+)",
           "vol_cs": r"Voluntary context switches: (\d+)",
           "invol_cs": r"Involuntary context switches: (\d+)",
           "user_s": r"User time \(seconds\): ([\d.]+)",
           "sys_s": r"System time \(seconds\): ([\d.]+)"}
    for k, rx in gnu.items():
        m = re.search(rx, text)
        if m:
            r[k] = m.group(1)
    if not r:   # BSD
        m = re.search(r"(\d+)\s+maximum resident set size", text)
        if m:
            r["time_max_rss_kb"] = str(int(m.group(1)) // 1024)
        for k, rx in {"minor_faults": r"(\d+)\s+page reclaims", "major_faults": r"(\d+)\s+page faults",
                      "vol_cs": r"(\d+)\s+voluntary context switches",
                      "invol_cs": r"(\d+)\s+involuntary context switches",
                      "user_s": r"([\d.]+) user", "sys_s": r"([\d.]+) sys"}.items():
            m = re.search(rx, text)
            if m:
                r[k] = m.group(1)
    return r


def norm_event(name):
    """'armv8_pmuv3_0/l1d_cache/' or 'l1d_cache:u' -> 'l1d_cache'."""
    name = name.strip()
    m = re.match(r"[^/]+/([^/]+)/", name)
    if m:
        name = m.group(1)
    return name.split(":")[0]


def parse_perf(path):
    """{event: (count or None, percent running)} from perf stat -x, -o."""
    r = {}
    try:
        lines = open(path).read().splitlines()
    except OSError:
        return r
    for line in lines:
        if not line or line.startswith("#"):
            continue
        f = line.split(",")
        if len(f) < 3:
            continue
        ev = norm_event(f[2])
        val = f[0] if re.fullmatch(r"[\d.]+", f[0]) else None
        pct = f[4] if len(f) > 4 and f[4] else ""
        r[ev] = (val, pct)
    return r


# --- CPU frequency conditions ----------------------------------------------------

def sh_quote(s):
    return "'" + s.replace("'", "'\\''") + "'"


class Cond:
    """The CPU-frequency condition: set it, check it, record it, restore it."""

    def __init__(self, h):
        self.h = h
        self.ok = bool(self.policies())
        self.initial = {p: (self.rd(p, "scaling_governor"), self.rd(p, "scaling_max_freq"))
                        for p in self.policies()}
        self.changed = False
        self.boot, self.boot_source = self.boot_default() if self.ok else (None, "no cpufreq")

    @staticmethod
    def policies():
        return sorted(glob.glob(os.path.join(CPUFREQ, "policy[0-9]*")))

    @staticmethod
    def rd(p, f):
        try:
            with open(os.path.join(p, f)) as fh:
                return fh.read().strip()
        except OSError:
            return ""

    def boot_default(self):
        """The governor this boot started with: as seen by the first run.py of
        the boot (saved per boot id), else the kernel's configured default."""
        os.makedirs(V.BUILD, exist_ok=True)
        saved = os.path.join(V.BUILD, "boot-governor-%s.txt" % self.h.boot_id)
        if os.path.exists(saved):
            return open(saved).read().strip(), "first run.py of this boot (%s)" % saved
        cur = self.rd(self.policies()[0], "scaling_governor")
        with open(saved, "w") as f:
            f.write(cur + "\n")
        kcfg = None
        rel = platform.release()
        for path in ("/boot/config-" + rel, "/proc/config.gz"):
            try:
                text = (gzip.open(path, "rt") if path.endswith(".gz") else open(path)).read()
            except OSError:
                continue
            m = re.search(r"^CONFIG_CPU_FREQ_DEFAULT_GOV_(\w+)=y", text, re.M)
            if m:
                kcfg = m.group(1).lower()
                break
        src = "governor at the first run.py of this boot"
        if kcfg and kcfg != cur:
            src += " (the kernel default is %s: was it changed by hand or by a boot script?)" % kcfg
        return cur, src

    def available_freqs(self):
        p = self.policies()[0]
        a = self.rd(p, "scaling_available_frequencies").split()
        if a:
            return sorted(int(x) for x in a)
        lo, hi = int(self.rd(p, "cpuinfo_min_freq") or 0), int(self.rd(p, "cpuinfo_max_freq") or 0)
        return sorted({lo, lo + (hi - lo) // 3, lo + 2 * (hi - lo) // 3, hi}) if hi else []

    def check(self, cond):
        """(True, '') if the machine is in cond, else (False, why)."""
        for p in self.policies():
            gov = self.rd(p, "scaling_governor")
            if cond == "performance":
                if gov != "performance":
                    return False, "%s governor is %s, not performance" % (p, gov)
                if self.rd(p, "scaling_max_freq") != self.rd(p, "cpuinfo_max_freq"):
                    return False, "%s scaling_max_freq %s is below cpuinfo_max_freq %s" % (
                        p, self.rd(p, "scaling_max_freq"), self.rd(p, "cpuinfo_max_freq"))
            elif cond == "default":
                if gov != self.boot:
                    return False, "%s governor is %s, not the boot default %s" % (p, gov, self.boot)
            elif cond.startswith("userspace-"):
                f = cond.split("-", 1)[1]
                if gov != "userspace":
                    return False, "%s governor is %s, not userspace" % (p, gov)
                if self.rd(p, "scaling_setspeed") != f:
                    return False, "%s scaling_setspeed is %s, not %s" % (p, self.rd(p, "scaling_setspeed"), f)
            else:
                raise Stop("unknown condition " + cond)
        return True, ""

    def command(self, cond):
        loop = "for p in %s/policy*; do " % CPUFREQ
        if cond == "performance":
            body = "echo performance > $p/scaling_governor; cat $p/cpuinfo_max_freq > $p/scaling_max_freq; "
        elif cond == "default":
            body = "echo %s > $p/scaling_governor; cat $p/cpuinfo_max_freq > $p/scaling_max_freq; " % self.boot
        else:
            f = cond.split("-", 1)[1]
            body = ("cat $p/cpuinfo_max_freq > $p/scaling_max_freq; echo userspace > $p/scaling_governor; "
                    "echo %s > $p/scaling_setspeed; " % f)
        return loop + body + "done"

    def ensure(self, cond):
        if not self.ok:
            if self.h.a.no_governor:
                self.h.log("!" * 78 + "\nCONDITION NOT CONTROLLED: this machine has no %s; recorded as "
                           "'uncontrolled' (--no-governor). Not valid for the Pi results.\n" % CPUFREQ + "!" * 78)
                return
            raise Stop("no %s here: the frequency condition cannot be set. Use --no-governor to run "
                       "uncontrolled (for testing only)." % CPUFREQ)
        good, why = self.check(cond)
        if good:
            self.h.log("condition %s: already set" % cond)
            return
        cmd = self.command(cond)
        if subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode != 0:
            raise Stop("condition %s is not set (%s) and sudo needs a password here.\n"
                       "Set it yourself with:\n\n    sudo sh -c %s\n\n"
                       "(or run `sudo -v` first so that run.py can), then run the same run.py command again."
                       % (cond, why, sh_quote(cmd)))
        r = subprocess.run(["sudo", "-n", "sh", "-c", cmd], capture_output=True, text=True)
        time.sleep(1)
        good, why = self.check(cond)
        if not good:
            raise Stop("could not set condition %s (%s; %s).\nThe command was:\n\n    sudo sh -c %s\n"
                       % (cond, why, r.stderr.strip(), sh_quote(cmd)))
        self.changed = True
        self.h.log("condition %s: set (sudo sh -c %s)" % (cond, sh_quote(cmd)))

    def verify(self, cond):
        if not self.ok:
            return
        good, why = self.check(cond)
        if not good:
            raise Stop("the condition changed under us: %s. Stopping (the batch in progress is not saved)." % why)

    def restore(self):
        if not self.changed:
            return
        cmds = ["echo %s > %s/scaling_max_freq; echo %s > %s/scaling_governor" % (mx, p, g, p)
                for p, (g, mx) in self.initial.items() if g]
        r = subprocess.run(["sudo", "-n", "sh", "-c", "; ".join(cmds)], capture_output=True, text=True)
        self.h.log("restored the governor to %s%s" % (
            ", ".join(sorted({g for g, _ in self.initial.values()})),
            "" if r.returncode == 0 else " FAILED: " + r.stderr.strip()))

    def snapshot(self, cond):
        s = {"condition": cond if self.ok else "uncontrolled"}
        if self.ok:
            ps = self.policies()
            s["governor"] = "/".join(sorted({self.rd(p, "scaling_governor") for p in ps}))
            s["freq_khz"] = "/".join(self.rd(p, "scaling_cur_freq") for p in ps)
            s["freq_max_khz"] = self.rd(ps[0], "cpuinfo_max_freq")
        else:
            s.update(governor="", freq_khz="", freq_max_khz="")
        s["temp_c"], s["throttled"] = "", ""
        vc = rails.vcgencmd()
        try:
            t = subprocess.run([vc, "measure_temp"], capture_output=True, text=True, timeout=5).stdout
            m = re.search(r"temp=([\d.]+)", t)
            s["temp_c"] = m.group(1) if m else ""
            t = subprocess.run([vc, "get_throttled"], capture_output=True, text=True, timeout=5).stdout
            m = re.search(r"throttled=(0x[0-9a-fA-F]+)", t)
            s["throttled"] = m.group(1) if m else ""
        except (OSError, subprocess.TimeoutExpired):
            pass
        if not s["temp_c"]:
            try:
                s["temp_c"] = "%.1f" % (int(open("/sys/class/thermal/thermal_zone0/temp").read()) / 1000)
            except (OSError, ValueError):
                pass
        return s


def throttle_flags(before, after, cond):
    flags = []

    def val(s):
        try:
            return int(s, 16)
        except (TypeError, ValueError):
            return None
    b, a = val(before.get("throttled")), val(after.get("throttled"))
    for x in (b, a):
        if x is not None and x & 0xF:
            flags.append("throttled_now(%s)" % hex(x))
            break
    if a is not None and (a & ~(b or 0)) & 0xF0000:
        flags.append("throttled_during(%s->%s)" % (before.get("throttled"), after.get("throttled")))
    if cond == "performance":
        for s in (before, after):
            fs = [int(x) for x in s.get("freq_khz", "").split("/") if x.isdigit()]
            mx = s.get("freq_max_khz", "")
            if fs and mx.isdigit() and min(fs) < int(mx):
                flags.append("freq_below_max(%s)" % s["freq_khz"])
                break
    return flags


# --- the harness -----------------------------------------------------------------

RUN_COLS = (["session", "script", "job", "condition", "round", "position", "batch", "item", "prog", "args",
             "version", "kind", "n", "status", "result", "expected", "seconds", "seconds_per_run",
             "reps", "warmup", "window", "samples", "sample_ms"]
            + ["%s_%s" % (k, c) for k in rails.SUMS for c in ("j", "j_per_run", "mean_w", "idle_w")]
            + ["idle_before_w", "idle_after_w", "drift_w", "flags",
               "max_rss_kb", "time_max_rss_kb", "minor_faults", "major_faults", "vol_cs", "invol_cs",
               "user_s", "sys_s", "perf_group", "perf_events", "perf_multiplexed"]
            + ["perf_" + w.split("|")[0] for w in WANTED]
            + ["governor", "freq_before_khz", "freq_after_khz", "temp_before_c", "temp_after_c",
               "throttled_before", "throttled_after", "started"])


def boot_id():
    try:
        return open("/proc/sys/kernel/random/boot_id").read().strip()
    except OSError:
        pass
    try:
        out = subprocess.run(["sysctl", "-n", "kern.boottime"], capture_output=True, text=True).stdout
        m = re.search(r"sec = (\d+)", out)
        return "boot" + (m.group(1) if m else "unknown")
    except OSError:
        return "unknown"


class H:
    def __init__(self, a, script):
        self.a = a
        self.script = script
        self.t0 = time.monotonic()
        self.boot_id = boot_id()
        self.session = "%s-%s" % (self.boot_id[:8], datetime.date.today().strftime("%Y%m%d"))
        self.out = self.out_dir()
        os.makedirs(self.out, exist_ok=True)
        self.raw = open(os.path.join(self.out, "raw.log"), "a")
        self.log("=== run.py %s, session %s, %s" % (script, self.session, datetime.datetime.now().isoformat(" ", "seconds")))
        self.log("output: " + self.out)
        self.plan_path = os.path.join(self.out, "plan.json")
        self.plan = json.load(open(self.plan_path)) if os.path.exists(self.plan_path) else {}
        self.versions = [v for v in a.versions.split(",")]
        self.cpu = None
        if hasattr(os, "sched_setaffinity") and (os.cpu_count() or 1) > 1:
            n = os.cpu_count()
            self.cpu = a.cpu if a.cpu < n else n - 1
            os.sched_setaffinity(0, {0})            # this process (the sampler) on core 0
        self.energy = not a.no_energy
        self.groups = None
        self.cond = Cond(self)
        self.warmed = set()

    # paths and logs
    def out_dir(self):
        a = self.a
        if a.out:
            return os.path.abspath(a.out)
        suffix = "lang-" + self.script + ("-quick" if a.quick else "")
        # resume the latest unfinished directory of this script
        for d in sorted(glob.glob(os.path.join(BENCH, "results-*-" + suffix)), reverse=True):
            if os.path.exists(os.path.join(d, "plan.json")) and not os.path.exists(os.path.join(d, "DONE")):
                return d
        return os.path.join(BENCH, "results-%s-%s" % (datetime.date.today().isoformat(), suffix))

    def log(self, msg):
        print(msg, flush=True)
        if hasattr(self, "raw"):
            self.raw.write(msg + "\n")
            self.raw.flush()

    def elapsed(self):
        return time.monotonic() - self.t0

    def pin(self):
        cpu = self.cpu
        return (lambda: os.sched_setaffinity(0, {cpu})) if cpu is not None else None

    def save_plan(self):
        tmp = self.plan_path + ".tmp"
        with open(tmp, "w") as f:
            json.dump(self.plan, f, indent=1)
        os.replace(tmp, self.plan_path)

    def append(self, name, cols, rows):
        path = os.path.join(self.out, name)
        new = not os.path.exists(path) or os.path.getsize(path) == 0
        with open(path, "a", newline="") as f:
            w = csv.DictWriter(f, fieldnames=cols, extrasaction="ignore")
            if new:
                w.writeheader()
            for r in rows:
                w.writerow(r)

    def skip(self, job, cond, item, version, reason):
        self.append("skipped.csv", ["script", "job", "condition", "item", "version", "reason"],
                    [{"script": self.script, "job": job, "condition": cond, "item": item,
                      "version": version, "reason": reason}])
        self.log("  skip %s %s: %s" % (version, item, reason))

    # setup
    def setup(self):
        a = self.a
        skipped = V.build_all(self.versions, log=self.log)
        for v, why in skipped.items():
            self.skip("all", "", "*", v, why)
        self.versions = [v for v in self.versions if v not in skipped]
        os.makedirs(V.BUILD, exist_ok=True)
        self.blockrun = os.path.join(V.BUILD, "blockrun")
        V.compile_to([V.CC, "-O2", "-o", self.blockrun, os.path.join(HERE, "blockrun.c")], self.blockrun)
        # /usr/bin/time
        self.time_style = None
        if os.path.exists("/usr/bin/time"):
            r = subprocess.run(["/usr/bin/time", "-v", "true"], capture_output=True, text=True)
            if r.returncode == 0 and "Maximum resident" in r.stderr:
                self.time_style = "-v"
            else:
                r = subprocess.run(["/usr/bin/time", "-l", "true"], capture_output=True, text=True)
                if r.returncode == 0 and "maximum resident" in r.stderr:
                    self.time_style = "-l"
        if not self.time_style:
            raise Stop("/usr/bin/time (GNU, with -v) is not installed: sudo apt install time")
        # perf
        self.perf, self.groups_ev = os.environ.get("PERF", "perf"), []
        if not a.no_perf:
            self.groups_ev = self.perf_groups()
        # energy
        if self.energy:
            vc = rails.vcgencmd()
            if not shutil.which(vc):
                raise Stop("%s is not here: no energy can be read. Use --no-energy to run without it." % vc)
            open(os.path.join(self.out, "pmic_read_adc.txt"), "w").write(rails.raw_output())
            self.groups = rails.Groups(rails.read_rails(), log=self.log)
            ss = [rails.sample() for _ in range(20)]
            self.sample_ms = 1000 * (ss[-1][0] - ss[0][0]) / (len(ss) - 1)
            self.log("power sampling: %.1f ms per reading (%.0f readings/s)" % (self.sample_ms, 1000 / self.sample_ms))
        self.machine_txt()

    def perf_groups(self):
        try:
            lst = subprocess.run([self.perf, "list"], capture_output=True, text=True, timeout=60).stdout
        except (OSError, subprocess.TimeoutExpired):
            raise Stop("perf is not installed (sudo apt install linux-perf); --no-perf to run without counters")
        chosen = []
        for want in WANTED:
            for ev in want.split("|"):
                if not re.search(r"(^|[\s/,])%s([\s/,]|$)" % re.escape(ev), lst, re.M):
                    continue
                tmp = os.path.join(self.out, ".perf-probe")
                r = subprocess.run([self.perf, "stat", "-x,", "-e", ev, "-o", tmp, "--", "true"],
                                   capture_output=True, text=True)
                got = parse_perf(tmp)
                if r.returncode == 0 and got.get(ev, (None,))[0] is not None:
                    chosen.append(ev)
                    break
                self.log("  perf: %s is listed but does not count here: %s" % (ev, r.stderr.strip()[:200]))
            else:
                self.log("  perf: no event for %s" % want)
        if not chosen:
            try:
                par = open("/proc/sys/kernel/perf_event_paranoid").read().strip()
            except OSError:
                par = "?"
            raise Stop("perf counts nothing here (perf_event_paranoid = %s). Try:\n\n    sudo sysctl "
                       "kernel.perf_event_paranoid=1\n\nor --no-perf to run without counters." % par)
        base = [e for e in ("cycles", "instructions") if e in chosen]
        rest = [e for e in chosen if e not in base]
        groups = [base + rest[i:i + PER_GROUP] for i in range(0, len(rest), PER_GROUP)] or [base]
        for i, g in enumerate(groups):
            self.log("  perf group %d: %s" % (i, ",".join(g)))
        return groups

    def machine_txt(self):
        a = self.a
        lines = ["session: %s (boot id %s)" % (self.session, self.boot_id),
                 "script: %s; arguments: %s" % (self.script, " ".join(sys.argv[1:])),
                 "date: %s" % datetime.datetime.now().isoformat(" ", "seconds"),
                 "uname: %s" % " ".join(platform.uname())]
        try:
            lines.append("model: " + open("/proc/device-tree/model").read().strip("\x00\n"))
        except OSError:
            pass
        try:
            mem = [l for l in open("/proc/meminfo") if l.startswith(("MemTotal", "MemAvailable"))]
            lines += [l.strip() for l in mem]
        except OSError:
            pass
        lines += V.tool_versions()
        lines.append("versions measured: " + ",".join(self.versions))
        lines.append("pinning: sampler core 0, programs core %s" % (self.cpu if self.cpu is not None else "(not available)"))
        lines.append("/usr/bin/time %s" % self.time_style)
        lines.append("perf groups: " + (" | ".join(",".join(g) for g in self.groups_ev) or "none (--no-perf)"))
        try:
            lines.append("perf_event_paranoid: " + open("/proc/sys/kernel/perf_event_paranoid").read().strip())
        except OSError:
            pass
        if self.energy:
            lines.append("rails: ddr=%s core=%s total=%d rails; %.1f ms per reading" % (
                "+".join(self.groups.ddr), "+".join(self.groups.core), len(self.groups.names), self.sample_ms))
        else:
            lines.append("energy: not measured (--no-energy)")
        if self.cond.ok:
            p = self.cond.policies()[0]
            lines += ["cpufreq: governors %s; available %s; cpuinfo %s..%s kHz" % (
                {k: v[0] for k, v in self.cond.initial.items()}, self.cond.rd(p, "scaling_available_governors"),
                self.cond.rd(p, "cpuinfo_min_freq"), self.cond.rd(p, "cpuinfo_max_freq")),
                "boot default governor: %s (%s)" % (self.cond.boot, self.cond.boot_source)]
        else:
            lines.append("cpufreq: none; condition uncontrolled")
        lines.append("settings: " + json.dumps({k: getattr(a, k) for k in vars(a)}))
        with open(os.path.join(self.out, "machine.txt"), "a") as f:
            f.write("\n".join(lines) + "\n\n")

    # launches
    def warm(self, version, item):
        """The unmeasured launch that fills the file cache: the version's
        EMPTY (same interpreter, JVM or binary), or for GoI the binary itself."""
        prog, args = V.parse_item(item)
        cmd = V.command(version, prog, args)
        key = cmd[0] if version in V.GOI else version
        if key in self.warmed:
            return
        if version in V.GOI:
            with open(cmd[0], "rb") as f:
                f.read()
        else:
            run_proc(V.command(version, "empty", []), timeout=120, pin=self.pin())
        self.warmed.add(key)

    def single(self, version, item, expect, n=1, timeout=None):
        """An unmeasured run of a block (pilot, calibration): (seconds per run,
        answer) or (None, reason)."""
        prog, args = V.parse_item(item)
        cmd = [self.blockrun, str(n), "-" if expect is None else str(expect), "--"] + V.command(version, prog, args)
        r = run_proc(cmd, timeout=timeout, pin=self.pin())
        self.raw.write("$ %s\n%s%s\n" % (" ".join(cmd), r["out"], r["err"][-2000:]))
        if r["timed_out"]:
            return None, "over %.0f s" % timeout
        f = kv(r["out"])
        if r["rc"] == 3:
            raise Stop("WRONG ANSWER: %s %s gave %s, expected %s (run %s). Refusing to measure it."
                       % (version, item, f.get("result"), f.get("expected"), f.get("failed_run")))
        if r["rc"] != 0 or "t_end" not in f:
            raise Stop("%s %s failed (exit %s): %s %s" % (version, item, r["rc"], r["out"][-300:], r["err"][-300:]))
        return (float(f["t_end"]) - float(f["t_start"])) / n, int(f["result"])

    def wrapper(self, tf, pf, events):
        cmd = ["/usr/bin/time", self.time_style, "-o", tf]
        if events:
            cmd += [self.perf, "stat", "-x,", "-e", ",".join(events), "-o", pf, "--"]
        return cmd

    def measure(self, unit, kind, perf_group, timeout):
        """One measured launch. Returns (row fields, samples, window)."""
        prog, args = V.parse_item(unit["item"])
        v = unit["version"]
        cmd = V.command(v, prog, args)
        env = dict(os.environ)
        if kind == "steady":
            env["STEADY"] = str(self.a.steady)
            env["WARMUP"] = str(unit.get("warmup", 0))
            inner = cmd
        else:
            exp = unit.get("expected")
            inner = [self.blockrun, str(unit["n"]), "-" if exp is None else str(exp), "--"] + cmd
        td = tempfile.mkdtemp(prefix="lang-")
        tf, pf = os.path.join(td, "time"), os.path.join(td, "perf")
        events = self.groups_ev[perf_group] if self.groups_ev else []
        full = self.wrapper(tf, pf, events) + inner
        r = run_proc(full, env=env, timeout=timeout, pin=self.pin(), sample=self.energy)
        self.raw.write("$ %s\n%s%s\n" % (" ".join(full), r["out"], r["err"][-2000:]))
        row = {"status": "ok"}
        f = kv(r["out"])
        if r["timed_out"]:
            row["status"] = "timeout"
        elif kind == "steady":
            want = unit.get("expected")
            got = f.get("result")
            if r["rc"] != 0 or got is None or (want is not None and int(got) != int(want)):
                raise Stop("WRONG ANSWER or failure in STEADY: %s %s printed %r (expected %s), exit %s"
                           % (v, unit["item"], r["out"][-200:], want, r["rc"]))
            row.update(reps=f.get("reps"), warmup=f.get("warmup"), result=got, n=f.get("reps"))
        else:
            if r["rc"] != 0 or f.get("ok") != f.get("n"):
                raise Stop("WRONG ANSWER or failure: %s %s: %s %s (exit %s). Refusing it."
                           % (v, unit["item"], r["out"][-300:], r["err"][-300:], r["rc"]))
            row.update(result=f.get("result"), max_rss_kb=f.get("max_rss_kb"), n=f.get("n"))
        row.update(parse_time(tf))
        if events:
            pr = parse_perf(pf)
            row["perf_group"] = perf_group
            row["perf_events"] = ";".join(events)
            mux = False
            for e in events:
                val, pct = pr.get(e, (None, ""))
                col = "perf_" + next((w.split("|")[0] for w in WANTED if e in w.split("|")), e)
                row[col] = val or ""
                if pct and float(pct) < 99.9:
                    mux = True
            row["perf_multiplexed"] = "yes" if mux else "no"
        shutil.rmtree(td, ignore_errors=True)
        window = None
        if "t_start" in f and "t_end" in f:
            window = (float(f["t_start"]), float(f["t_end"]))
            row["seconds"] = "%.6f" % (window[1] - window[0])
            nn = int(row.get("n") or 1)
            row["seconds_per_run"] = "%.9f" % ((window[1] - window[0]) / max(nn, 1))
        else:
            row["seconds"] = "%.6f" % r["secs"]
        if r["samples"]:
            ss = r["samples"]
            row["samples"] = len(ss)
            row["sample_ms"] = "%.2f" % (1000 * (ss[-1][0] - ss[0][0]) / max(len(ss) - 1, 1))
        return row, r["samples"], window

    def idle(self, job, batch, when):
        if not self.energy:
            return None
        self.log("  idle %s: settle %g s, measure %g s" % (when, self.a.settle, self.a.idle))
        means, n = rails.idle(self.a.idle, self.a.settle)
        rows = [{"job": job, "batch": batch, "when": when, "rail": r, "watts": "%.5f" % means[r], "samples": n}
                for r in sorted(means)]
        rows += [{"job": job, "batch": batch, "when": when, "rail": "SUM_" + k, "watts": fmt(v, ".5f"), "samples": n}
                 for k, v in self.groups.sums(means).items()]
        self.append("idle.csv", ["job", "batch", "when", "rail", "watts", "samples"], rows)
        return means

    # jobs
    def predicted(self, unit, kind):
        if kind == "steady":
            return self.a.steady + float(unit.get("warmup", 0)) + max(unit.get("t", 0), 0) + 0.5
        return unit["n"] * unit["t"] + 0.05

    def estimate(self, job):
        done = self.done_keys()
        pend = [(r, i) for r, i in job["order"] if self.key(job["name"], r, job["units"][i]) not in done]
        run_s = sum(self.predicted(job["units"][i], job["kind"]) + self.a.gap for _, i in pend)
        # count batches the way execute() forms them: close one at --batch-minutes
        batches, acc = 0, 0.0
        for _, i in pend:
            acc += self.predicted(job["units"][i], job["kind"]) + self.a.gap
            if acc >= self.a.batch_minutes * 60:
                batches, acc = batches + 1, 0.0
        batches += 1 if acc > 0 else 0
        over = batches * 2 * (self.a.settle + self.a.idle + 5) if self.energy else batches * 5
        return run_s + over, len(pend), batches

    def key(self, job, rnd, unit):
        return "%s|%s|%s|%s" % (job, rnd, unit["item"], unit["version"])

    def done_keys(self):
        path = os.path.join(self.out, "runs.csv")
        if not os.path.exists(path):
            return set()
        return {"%s|%s|%s|%s" % (r["job"], r["round"], r["item"], r["version"])
                for r in csv.DictReader(open(path)) if r["status"] == "ok"}

    def add_job(self, name, cond, kind, units, rounds):
        order = []
        rng = random.Random("%s/%s/%s" % (self.session, self.script, name))
        for r in range(1, rounds + 1):
            idx = list(range(len(units)))
            rng.shuffle(idx)
            order += [(r, i) for i in idx]
        job = {"name": name, "condition": cond, "kind": kind, "units": units, "order": order, "rounds": rounds}
        self.plan.setdefault("jobs", {})[name] = job
        self.save_plan()
        self.append("order.csv", ["job", "condition", "round", "position", "item", "version", "n"],
                    [{"job": name, "condition": cond, "round": r, "position": p, "item": units[i]["item"],
                      "version": units[i]["version"], "n": units[i].get("n", "")}
                     for p, (r, i) in enumerate(order)])
        return job

    def execute(self, job):
        """Run the job's pending launches in batches. False if stopped by --max-minutes."""
        a, name, cond, kind = self.a, job["name"], job["condition"], job["kind"]
        done = self.done_keys()
        pend = [(p, r, i) for p, (r, i) in enumerate(job["order"])
                if self.key(name, r, job["units"][i]) not in done]
        if not pend:
            return True
        self.cond.ensure(cond)
        batches, cur, acc = [], [], 0.0
        for x in pend:
            u = job["units"][x[2]]
            cur.append(x)
            acc += self.predicted(u, kind) + a.gap
            if acc >= a.batch_minutes * 60:
                batches.append(cur)
                cur, acc = [], 0.0
        if cur:
            batches.append(cur)
        nb = len(self.plan.setdefault("batches", {}).get(name, []))
        started = 0
        for b in batches:
            over = 2 * (a.settle + a.idle + 5) if self.energy else 5
            pred = sum(self.predicted(job["units"][i], kind) + a.gap for _, _, i in b) + over
            if started and self.elapsed() + pred > a.max_minutes * 60:
                self.log("--max-minutes %g reached: stopping here. Run the same command again to resume." % a.max_minutes)
                return False
            started += 1
            nb += 1
            bid = "%s-%d" % (name, nb)
            self.plan["batches"].setdefault(name, []).append(bid)
            self.save_plan()
            self.log("batch %s: %d launches, about %.0f s (%.0f min elapsed)" % (bid, len(b), pred, self.elapsed() / 60))
            self.cond.verify(cond)
            sb = self.cond.snapshot(cond)
            ib = self.idle(name, bid, "before")
            results = []
            for p, r, i in b:
                u = job["units"][i]
                self.warm(u["version"], u["item"])
                group = ((r - 1) % len(self.groups_ev)) if self.groups_ev else 0
                timeout = max(60.0, 5 * self.predicted(u, kind) + 30)
                row, samples, window = self.measure(u, kind, group, timeout)
                row.update(started=datetime.datetime.now().isoformat(" ", "seconds"))
                results.append((p, r, u, row, samples, window))
                self.log("  %s r%d %-9s %-22s %s s%s" % (kind, r, u["version"], u["item"], row.get("seconds"),
                                                        "" if row["status"] == "ok" else " " + row["status"]))
                time.sleep(a.gap)
            ia = self.idle(name, bid, "after")
            sa = self.cond.snapshot(cond)
            changed = ""
            try:
                self.cond.verify(cond)
            except Stop as e:
                changed = str(e)
            tflags = throttle_flags(sb, sa, cond)
            rows = []
            for p, r, u, row, samples, window in results:
                prog, args = V.parse_item(u["item"])
                row.update(session=self.session, script=self.script, job=name, condition=sb["condition"], round=r,
                           position=p, batch=bid, item=u["item"], prog=prog, args=" ".join(map(str, args)),
                           version=u["version"], kind=kind, expected=u.get("expected", ""),
                           governor=sb.get("governor"), freq_before_khz=sb.get("freq_khz"),
                           freq_after_khz=sa.get("freq_khz"), temp_before_c=sb.get("temp_c"),
                           temp_after_c=sa.get("temp_c"), throttled_before=sb.get("throttled"),
                           throttled_after=sa.get("throttled"))
                flags = list(tflags)
                if changed:
                    flags.append("condition_changed")
                if row["status"] == "ok" and row.get("seconds") and float(row["seconds"]) < a.min_run:
                    flags.append("under_%gs" % a.min_run)
                if row.get("perf_multiplexed") == "yes":
                    flags.append("perf_multiplexed")
                if self.energy and row["status"] == "ok":
                    rail_idle = {k: (ib.get(k, 0.0) + ia.get(k, 0.0)) / 2 for k in set(ib) | set(ia)}
                    idle_w = self.groups.sums(rail_idle)
                    res, used = rails.energies(self.groups, samples, idle_w, window)
                    drift = self.groups.sums(ia)["total"] - self.groups.sums(ib)["total"]
                    row.update(window=used, idle_before_w="%.4f" % self.groups.sums(ib)["total"],
                               idle_after_w="%.4f" % self.groups.sums(ia)["total"], drift_w="%.4f" % drift)
                    if abs(drift) > 0.15:
                        flags.append("idle_drift")
                    if used != "program":
                        flags.append("window_span")
                    nn = int(row.get("n") or 1)
                    for k in rails.SUMS:
                        mw, e = res[k]
                        row["%s_j" % k] = fmt(e)
                        row["%s_j_per_run" % k] = fmt(None if e is None else e / nn)
                        row["%s_mean_w" % k] = fmt(mw, ".5f")
                        row["%s_idle_w" % k] = fmt(idle_w[k], ".5f")
                    if self.a.traces:
                        os.makedirs(os.path.join(self.out, "traces"), exist_ok=True)
                        rails.save_trace(os.path.join(self.out, "traces", "%s-r%d-%s-%s.csv" % (
                            name, r, u["version"], u["item"])), samples)
                row["flags"] = ";".join(flags)
                rows.append(row)
            self.append("runs.csv", RUN_COLS, rows)
            self.append("state.csv", ["job", "batch", "when", "condition", "governor", "freq_khz", "freq_max_khz",
                                      "temp_c", "throttled", "flags"],
                        [dict(sb, job=name, batch=bid, when="before"),
                         dict(sa, job=name, batch=bid, when="after", flags=";".join(tflags))])
            if tflags:
                self.log("  FLAG: " + "; ".join(tflags))
            if changed:
                raise Stop(changed)
        return True

    # --- planning experiment A: pilots ---------------------------------------------

    def predict_time(self, version, item):
        """(seconds per run, how) for an item from --predict-from result
        directories: the measured mean if the item was measured, else
        extrapolated from the two largest inputs below it (the same program
        with the last argument smaller), geometrically. None if no data."""
        if not self.a.predict_from:
            return None
        if not hasattr(self, "_known"):
            self._known = {}
            for d in self.a.predict_from.split(","):
                path = os.path.join(d, "runs.csv")
                if not os.path.exists(path):
                    raise Stop("--predict-from: no runs.csv in " + d)
                for r in csv.DictReader(open(path)):
                    if r["status"] == "ok" and r.get("seconds_per_run"):
                        self._known.setdefault((r["version"], r["item"]), []).append(float(r["seconds_per_run"]))
        if (version, item) in self._known:
            xs = self._known[(version, item)]
            return sum(xs) / len(xs), "measured mean of %d" % len(xs)
        parts = item.rsplit("-", 1)
        if len(parts) != 2 or not parts[1].isdigit():
            return None
        stem, n = parts[0], int(parts[1])
        below = sorted(int(i.rsplit("-", 1)[1]) for v, i in self._known
                       if v == version and i.rsplit("-", 1)[0] == stem and i.rsplit("-", 1)[1].isdigit()
                       and int(i.rsplit("-", 1)[1]) < n)
        if len(below) < 2:
            return None
        n0, n1 = below[-2], below[-1]
        t0 = sum(self._known[(version, "%s-%d" % (stem, n0))]) / len(self._known[(version, "%s-%d" % (stem, n0))])
        t1 = sum(self._known[(version, "%s-%d" % (stem, n1))]) / len(self._known[(version, "%s-%d" % (stem, n1))])
        g = (t1 / t0) ** (1.0 / (n1 - n0))
        return t1 * g ** (n - n1), "x%.2f per step from %s-%d..%d" % (g, stem, n0, n1)

    def plan_blocks(self, name, cond, items):
        """Pilot every version of every item; choose N; drop the items whose
        slowest block would not fit --block-budget. Returns the units."""
        a = self.a
        self.cond.ensure(cond)
        self.log("planning %s (%s): pilots of %d items" % (name, cond, len(items)))
        units, excluded, info = [], [], {}
        answers = {}       # (BYTES, K) -> answer: store and stream must agree
        slow_series = {}   # (prog, k, version) -> seconds at the last size
        for item in items:
            prog, args = V.parse_item(item)
            vs = [v for v in self.versions if V.runs_on(v, prog)]
            if not vs:
                self.skip(name, cond, item, "*", "no version available here has this program")
                continue
            want = V.expected(prog, args)
            t, why = {}, {}
            for v in vs:
                if (v, item) in INFEASIBLE:
                    t[v], why[v] = None, INFEASIBLE[(v, item)]
                    continue
                if a.fixed_n:
                    # no pilot: the time per run is predicted from earlier
                    # results (--predict-from); blockrun still checks every answer
                    p = self.predict_time(v, item)
                    if p is not None:
                        t[v] = p[0]
                        why[v] = "predicted: " + p[1]
                        self.log("  %-9s %-14s predicted %.0f s per run (%s)" % (v, item, p[0], p[1]))
                        continue
                if prog.startswith(("store", "stream")):
                    prev = slow_series.get((prog, args[1], v))
                    if prev is not None and prev * 4 * 0.8 > a.block_budget:
                        t[v], why[v] = None, "predicted over %g s from the size below (%.1f s)" % (a.block_budget, prev)
                        slow_series[(prog, args[1], v)] = prev * 4
                        continue
                t1, ans = self.single(v, item, want, timeout=a.block_budget)      # the file-cache launch
                if t1 is None:
                    t[v], why[v] = None, "single run " + ans
                    continue
                if prog.startswith(("store", "stream")):
                    k = (args[0], args[1])
                    if k in answers and answers[k][0] != ans:
                        raise Stop("WRONG ANSWER: %s %s gave %s but %s gave %s for the same BYTES and K"
                                   % (v, item, ans, answers[k][1], answers[k][0]))
                    answers.setdefault(k, (ans, "%s %s" % (v, item)))
                if t1 < 0.5:
                    npil = min(20000, max(2, math.ceil(0.5 / max(t1, 1e-4))))
                    t1, _ = self.single(v, item, want if want is not None else ans, n=npil, timeout=a.block_budget)
                t[v] = t1
                if prog.startswith(("store", "stream")):
                    slow_series[(prog, args[1], v)] = t1
            ok = {v: x for v, x in t.items() if x is not None}
            if prog.startswith(("store", "stream")):
                want = answers.get((args[0], args[1]), (None,))[0]
            rec = {"item": item, "times": t, "why": why, "expected": want}
            if a.fixed_n:
                rec["fixed_n"] = a.fixed_n
            if len(ok) < len(t):
                rec["status"] = "to B: " + "; ".join("%s %s" % (v, why[v]) for v in t if t[v] is None)
            else:
                n = a.fixed_n or nice_ceil(a.target / min(ok.values()))
                if a.fixed_n and n * min(ok.values()) < a.target:
                    self.log("  WARNING: --fixed-n %d: the fastest block of %s lasts %.2g s, under %g s"
                             % (n, item, n * min(ok.values()), a.target))
                slow = max(ok, key=ok.get)
                rec.update(n=n, fastest=min(ok, key=ok.get), slowest=slow, slowest_block_s=n * ok[slow])
                if n * ok[slow] > a.block_budget:
                    rec["status"] = "to B: slowest block %s %.0f s > %g s" % (slow, n * ok[slow], a.block_budget)
                else:
                    rec["status"] = "A"
                    units += [{"item": item, "version": v, "n": n, "t": ok[v], "expected": want} for v in vs]
            info[item] = rec
            if rec["status"] != "A":
                excluded.append(item)
                for v in vs:
                    self.skip(name, cond, item, v, rec["status"])
            self.log("  %-24s %s%s" % (item, rec["status"], "" if rec["status"] != "A" else
                                       "  N=%d (fastest %s %.3g s; slowest %s block %.0f s)" % (
                                           rec["n"], rec["fastest"], ok[rec["fastest"]], rec["slowest"],
                                           rec["slowest_block_s"])))
        self.plan.setdefault("pilots", {})[name] = info
        if a.fixed_n:
            self.plan.setdefault("predicted_from", {})[name] = a.predict_from
        self.plan.setdefault("excluded", {})[name] = excluded
        self.save_plan()
        return units


# --- scripts --------------------------------------------------------------------

def load_calibration(h, need=True):
    path = h.a.calibration or (os.path.join(V.BUILD, "calibration-quick.json") if h.a.quick else CALIBRATION)
    if not os.path.exists(path):
        if need:
            raise Stop("no calibration at %s: run `python3 bench/lang/run.py calibrate%s` first"
                       % (path, " --quick" if h.a.quick else ""))
        return None
    cal = json.load(open(path))
    if cal.get("host") != platform.node() and not h.a.quick:
        h.log("WARNING: calibration.json was made on %s, this is %s" % (cal.get("host"), platform.node()))
    return cal


def script_calibrate(h):
    a = h.a
    path = a.calibration or (os.path.join(V.BUILD, "calibration-quick.json") if a.quick else CALIBRATION)
    cal = json.load(open(path)) if os.path.exists(path) else {}
    if cal.get("host") not in (None, platform.node()):
        cal = {}
    cal.update(host=platform.node(), date=datetime.date.today().isoformat(), targets=list(a.targets),
               condition=a.condition)
    cal.setdefault("families", {})
    h.cond.ensure(a.condition)
    cap = a.cal_cap
    h.log("calibrate: %d versions x %d families; each climbs its input until a run takes %g s "
          "(or %g s would be passed); about %.0f min" % (len(h.versions), len(FAMILIES), max(a.targets), cap,
                                                           len(h.versions) * len(FAMILIES) * max(a.targets) * 2.5 / 60))
    if a.estimate_only:
        return True
    # church 23 and 24: one goi-rev church 22 run under 3 s, and memory for them
    if "church_big" not in cal and "goi-rev" in h.versions:
        h.warm("goi-rev", "church-22")
        t22, _ = h.single("goi-rev", "church-22", 2 ** 22, timeout=120)
        avail = mem_available()
        need = 2 * ((1 << 24) + 4096) * 8 * 4      # s stack of goi-rev church 24, with room
        cal["goi_rev_church22_s"] = t22
        cal["church_big"] = bool(t22 is not None and t22 < 3.0 and (avail is None or avail > need))
        cal["church_big_why"] = "goi-rev church 22 %s s; MemAvailable %s" % (
            "over 120" if t22 is None else "%.2f" % t22, avail)
        h.log("church 23, 24: %s (%s)" % ("included" if cal["church_big"] else "not included", cal["church_big_why"]))
        json.dump(cal, open(path, "w"), indent=1)
    for fam, F in FAMILIES.items():
        grid = F["grid"]()
        if fam == "church" and not cal.get("church_big"):
            grid = [k for k in grid if k <= 22]
        for v in h.versions:
            entry = cal["families"].setdefault(fam, {}).get(v)
            if entry and entry.get("complete"):
                continue
            if h.elapsed() > a.max_minutes * 60:
                h.log("--max-minutes reached: run the same command again to resume.")
                json.dump(cal, open(path, "w"), indent=1)
                return False
            lim = CAL_LIMIT.get((v, fam))
            pts, note = [], ""
            i = 0
            h.warm(v, family_item(fam, grid[0]))
            while i < len(grid):
                p = grid[i]
                if lim and p > lim[0]:
                    note = lim[1]
                    break
                forced = FORCE_CAL.get((v, fam)) == p
                if len(pts) >= 2 and pts[-1][1] > 0.05 and pts[-2][1] > 0 and not forced:
                    (p1, t1), (p2, t2) = pts[-2], pts[-1]
                    slope = math.log(max(t2, 1e-6) / max(t1, 1e-6)) / math.log(p2 / p1) if p2 != p1 else 1
                    guess = t2 * (p / p2) ** max(slope, 0.5)
                    if guess > cap:
                        note = "next input %s predicted %.0f s > %g s" % (p, guess, cap)
                        break
                item = family_item(fam, p)
                prog, args = V.parse_item(item)
                t, ans = h.single(v, item, V.expected(prog, args), timeout=max(cap, a.max_run) if forced else cap)
                if t is None:
                    note = "%s: %s" % (item, ans)
                    break
                pts.append((p, t))
                h.log("  calibrate %-9s %-16s %.3f s" % (v, item, t))
                if t >= max(a.targets):
                    break
                i += 3 if (fam == "ack2" and t < 0.05) else 1
            pred = predict(pts, grid, max(a.targets) * 1.6)
            inputs = []
            for T in a.targets:
                c = [(abs(math.log(pt / T)), p) for p, pt in pred.items() if pt >= a.min_run]
                if c:
                    inputs.append(min(c)[1])
            inputs = sorted(set(inputs))
            cal["families"][fam][v] = {"points": pts, "pred": {str(p): t for p, t in pred.items()},
                                       "inputs": inputs, "note": note, "complete": True}
            h.log("  -> %s %s inputs %s%s" % (v, fam, inputs, ("  (" + note + ")") if note else ""))
            json.dump(cal, open(path, "w"), indent=1)
    h.log("calibration saved in " + path)
    shutil.copy(path, os.path.join(h.out, "calibration.json"))
    return True


def predict(pts, grid, upto):
    """Seconds per run for the grid points: measured, interpolated log-log
    between measured points, or extrapolated one step past the last."""
    pts = sorted(p for p in pts if p[1] > 0)
    if not pts:
        return {}
    meas = dict(pts)
    out = {}
    for g in grid:
        if g in meas:
            out[g] = meas[g]
            continue
        lo = [p for p in pts if p[0] < g]
        hi = [p for p in pts if p[0] > g]
        if lo and hi:
            (p1, t1), (p2, t2) = lo[-1], hi[0]
            out[g] = math.exp(math.log(t1) + (math.log(t2) - math.log(t1)) * (math.log(g) - math.log(p1)) /
                              (math.log(p2) - math.log(p1)))
        elif lo and len(pts) >= 2 and g == min(x for x in grid if x > pts[-1][0]):
            (p1, t1), (p2, t2) = pts[-2], pts[-1]
            s = math.log(t2 / t1) / math.log(p2 / p1) if p2 != p1 else 1
            out[g] = t2 * (g / p2) ** max(s, 0.5)
    return {g: t for g, t in out.items() if t <= upto * 4}


def mem_available():
    try:
        for l in open("/proc/meminfo"):
            if l.startswith("MemAvailable"):
                return int(l.split()[1]) * 1024
    except OSError:
        pass
    return None


def a_items(h, which):
    q = h.a.quick
    if which == "a-core":
        if q:
            return ["ack-2-3", "ack-3-2", "church-16", "empty"]
        cal = load_calibration(h, need=False)
        ks = list(range(16, 23))
        if cal and cal.get("church_big"):
            ks += [23, 24]
        else:
            h.log("church 23, 24: not included (%s)" % (cal.get("church_big_why") if cal else "no calibration yet"))
        return ["ack-2-3", "ack-3-2", "ack-3-3", "ack-2-24"] + ["church-%d" % k for k in ks] + ["empty"]
    if which == "a-store":
        if q:
            return ["store-16384-16", "stream-16384-16", "store-uarray-16384-16", "store-vector-16384-16",
                    "store-65536-16", "stream-65536-16"]
        return [V.item_name(p, [b, k]) for k in KS for b in SIZES
                for p in ("store", "stream", "store-uarray", "store-vector")]
    if which == "subset":
        return ["ack-3-2", "empty"] if q else SUBSET
    raise ValueError(which)


def blocks_script(h, which, conds):
    """a-core, a-store, sweep, default-gov: plan every condition, then run."""
    jobs = []
    for cond in conds:
        name = "%s@%s" % (h.script, cond)
        job = h.plan.get("jobs", {}).get(name)
        if job is None:
            items = a_items(h, which)
            if h.a.items:
                # the listed items, in the order given; items outside the
                # script's own list (e.g. ack-3-14 for the same-n follow-up)
                # are allowed
                items = [i.strip() for i in h.a.items.split(",") if i.strip()]
            units = h.plan_blocks(name, cond, items)
            job = h.add_job(name, cond, "block", units, h.a.repeats)
        jobs.append(job)
    return run_jobs(h, jobs)


def run_jobs(h, jobs):
    total = 0
    for job in jobs:
        s, n, b = h.estimate(job)
        total += s
        h.log("estimate %s: %d launches left in about %d batches, %.0f min" % (job["name"], n, b, s / 60))
    h.log("ESTIMATE: %.0f min in all (%.1f h); --max-minutes %g per invocation, so about %d invocation(s)"
          % (total / 60, total / 3600, h.a.max_minutes, max(1, math.ceil(total / 60 / h.a.max_minutes))))
    if h.a.estimate_only:
        return False
    for job in jobs:
        if not h.execute(job):
            return False
    return True


def b_script(h, fam):
    a = h.a
    name = "%s@%s" % (h.script, a.condition)
    job = h.plan.get("jobs", {}).get(name)
    if job is None:
        units = []
        cal = load_calibration(h)
        if fam == "store":
            units = b_store_units(h, name)
        else:
            fc = cal["families"].get(fam, {})
            # the like-for-like input: the grid point most versions can run
            runnable = {}
            for v in h.versions:
                pred = {int(p): t for p, t in fc.get(v, {}).get("pred", {}).items()}
                runnable[v] = {p: t for p, t in pred.items() if a.min_run <= t <= a.max_run}
            count = {}
            for v, r in runnable.items():
                for p in r:
                    count[p] = count.get(p, 0) + 1
            common = []
            if count:
                best = max(count.values())
                if best > 1:
                    common = [min((p for p in count if count[p] == best),
                                  key=lambda p: sum(runnable[v].get(p, 0) for v in runnable))]
            # the items expected to leave A (ack 2 24, ack 3 3) are shared inputs too
            for item in {"ack2": ["ack-2-24"], "ack3": ["ack-3-3"]}.get(fam, []):
                p = V.parse_item(item)[1][-1]
                if p not in common:
                    common.append(p)
            h.log("%s: like-for-like inputs %s" % (fam, common))
            for v in h.versions:
                ent = fc.get(v)
                if ent is None:
                    h.skip(name, a.condition, fam, v, "not calibrated")
                    continue
                pred = {int(p): t for p, t in ent["pred"].items()}
                mine = set(ent["inputs"])
                for p in sorted(mine | set(common)):
                    item = family_item(fam, p)
                    t = pred.get(p)
                    if (v, item) in INFEASIBLE:
                        h.skip(name, a.condition, item, v, INFEASIBLE[(v, item)])
                    elif t is None:
                        h.skip(name, a.condition, item, v, "no calibration for this input (%s)" % (ent.get("note") or "beyond the points measured"))
                    elif t < a.min_run:
                        h.skip(name, a.condition, item, v, "single run %.3g s is under %g s: no runs under %g s in B" % (t, a.min_run, a.min_run))
                    elif t > a.max_run:
                        h.skip(name, a.condition, item, v, "single run predicted %.0f s > --max-run %g s" % (t, a.max_run))
                    else:
                        prog, args = V.parse_item(item)
                        units.append({"item": item, "version": v, "n": 1, "t": t, "expected": V.expected(prog, args),
                                      "shared": p in common})
                if not ent["inputs"]:
                    h.skip(name, a.condition, fam, v, "no input of %g s or more (%s)" % (a.min_run, ent.get("note") or "grid ends"))
        h.cond.ensure(a.condition)
        job = h.add_job(name, a.condition, "single", units, a.repeats)
    return run_jobs(h, [job])


def latest_plan(script, quick):
    suffix = "lang-" + script + ("-quick" if quick else "")
    for d in sorted(glob.glob(os.path.join(BENCH, "results-*-" + suffix)), reverse=True):
        p = os.path.join(d, "plan.json")
        if os.path.exists(p):
            return json.load(open(p)), d
    return None, None


def b_store_units(h, name):
    a = h.a
    plan, d = latest_plan("a-store", a.quick)
    if not plan:
        raise Stop("b-store measures the store/stream items that left a-store: run a-store first (its planning "
                   "is enough: `run.py a-store --estimate-only`)")
    units = []
    for jname, info in plan.get("pilots", {}).items():
        if not jname.endswith("@" + a.condition):
            continue
        for item, rec in info.items():
            if rec["status"] == "A":
                continue
            prog, args = V.parse_item(item)
            for v, t in rec["times"].items():
                if v not in h.versions:
                    continue
                if t is None:
                    h.skip(name, a.condition, item, v, "a-store: " + rec["why"].get(v, ""))
                elif t < a.min_run:
                    h.skip(name, a.condition, item, v, "single run %.3g s is under %g s (left A because %s)"
                           % (t, a.min_run, rec["status"]))
                elif t > a.max_run:
                    h.skip(name, a.condition, item, v, "single run %.0f s > --max-run %g s" % (t, a.max_run))
                else:
                    units.append({"item": item, "version": v, "n": 1, "t": t, "expected": rec["expected"]})
    h.log("b-store: %d units from %s" % (len(units), d))
    return units


def script_steady(h):
    a = h.a
    name = "steady@" + a.condition
    job = h.plan.get("jobs", {}).get(name)
    if job is None:
        h.cond.ensure(a.condition)
        items = ["ack-3-2", "church-16", "store-16384-16"] if a.quick else STEADY_ITEMS
        units, answers = [], {}
        for item in items:
            prog, args = V.parse_item(item)
            want = V.expected(prog, args)
            for v in h.versions:
                if not V.runs_on(v, prog):
                    continue
                if (v, item) in INFEASIBLE:
                    h.skip(name, a.condition, item, v, INFEASIBLE[(v, item)])
                    continue
                t, ans = h.single(v, item, want, timeout=a.max_run)     # unmeasured first launch
                if t is None:
                    h.skip(name, a.condition, item, v, "single run " + ans)
                    continue
                if want is None:
                    k = tuple(args)
                    if k in answers and answers[k] != ans:
                        raise Stop("WRONG ANSWER: %s %s gave %s, others %s" % (v, item, ans, answers[k]))
                    answers[k] = ans
                warm = a.steady_warmup if v in ("java", "pypy") else 0
                units.append({"item": item, "version": v, "t": t, "warmup": warm,
                              "expected": want if want is not None else ans})
        job = h.add_job(name, a.condition, "steady", units, a.steady_repeats)
    return run_jobs(h, [job])


def script_memory(h):
    """One instrumented run of each item; nothing timed."""
    a = h.a
    h.cond.ensure(a.condition)
    items = a_items(h, "a-core") + (["store-16384-16", "stream-16384-16"] if a.quick else
                                    [V.item_name(p, [b, 16]) for b in (1 << 24, 1 << 28)
                                     for p in ("store", "stream", "store-uarray", "store-vector")])
    cal = load_calibration(h, need=False)
    per_version = {}
    if a.items:     # only the items named, without the calibrated B inputs
        items = [i.strip() for i in a.items.split(",") if i.strip()]
        cal = None
    if cal:
        for fam, fc in cal["families"].items():
            for v, ent in fc.items():
                if ent["inputs"]:
                    per_version.setdefault(v, []).append(family_item(fam, ent["inputs"][0]))
    done = set()
    path = os.path.join(h.out, "memory.csv")
    if os.path.exists(path):
        done = {(r["item"], r["version"]) for r in csv.DictReader(open(path))}
    work = [(i, v) for v in h.versions for i in items + per_version.get(v, [])]
    h.log("memory: %d instrumented runs" % len(work))
    if a.estimate_only:
        return False
    for item, v in work:
        if (item, v) in done:
            continue
        done.add((item, v))
        prog, args = V.parse_item(item)
        if not V.runs_on(v, prog):
            continue
        if (v, item) in INFEASIBLE or (v, item) in MEMORY_INFEASIBLE:
            h.skip("memory", a.condition, item, v, INFEASIBLE.get((v, item)) or MEMORY_INFEASIBLE[(v, item)])
            continue
        if h.elapsed() > a.max_minutes * 60:
            h.log("--max-minutes reached: run the same command again to resume.")
            return False
        env = dict(os.environ)
        td = tempfile.mkdtemp(prefix="langmem-")
        tool = "rss"
        if V.goi_base(v) == "goi-rev":
            cmd = V.command(v, prog, args, extra=("-DMEMSTATS", "-DSTACKSPLIT", "-DWRITESTATS"))
            tool = "MEMSTATS+STACKSPLIT+WRITESTATS"
        elif V.goi_base(v) == "goi-jump":
            cmd = V.command(v, prog, args, extra=("-DMEMSTATS", "-DWRITESTATS"))
            tool = "MEMSTATS+WRITESTATS (records, %s)" % ("undo log" if v.endswith("-opt") else "arena")
        elif v == "haskell":
            cmd = V.command(v, prog, args) + ["+RTS", "-s", "-RTS"]
            tool = "+RTS -s"
        elif v == "java":
            c = V.command(v, prog, args)
            cmd = [c[0], "-Xlog:gc:file=%s" % os.path.join(td, "gc.log")] + c[1:]
            tool = "-Xlog:gc"
        elif v in ("python", "pypy"):
            cmd = V.command(v, prog, args)
            env["TRACEMALLOC"] = "1"
            tool = "tracemalloc"
        else:
            cmd = V.command(v, prog, args)
        tf = os.path.join(td, "time")
        r = run_proc(["/usr/bin/time", h.time_style, "-o", tf] + cmd, env=env, timeout=a.memory_timeout, pin=h.pin())
        h.raw.write("$ %s\n%s%s\n" % (" ".join(cmd), r["out"], r["err"][-4000:]))
        metrics = {}
        status = "ok"
        if r["timed_out"]:
            status = "timeout %g s" % a.memory_timeout
        elif r["rc"] != 0:
            status = "exit %s" % r["rc"]
        else:
            want = V.expected(prog, args)
            got = V.parse_result(r["out"])
            if want is not None and got != want:
                raise Stop("WRONG ANSWER in the memory pass: %s %s gave %s, expected %s" % (v, item, got, want))
            metrics["result"] = got
        metrics.update({k: v2 for k, v2 in parse_time(tf).items()})
        metrics.update(memory_metrics(v, r["err"], os.path.join(td, "gc.log")))
        shutil.rmtree(td, ignore_errors=True)
        h.append("memory.csv", ["item", "version", "tool", "status", "metric", "value"],
                 [{"item": item, "version": v, "tool": tool, "status": status, "metric": k, "value": val}
                  for k, val in sorted(metrics.items())] or
                 [{"item": item, "version": v, "tool": tool, "status": status, "metric": "", "value": ""}])
        h.log("  memory %-9s %-22s %s max RSS %s kB%s" % (v, item, status, metrics.get("time_max_rss_kb"),
                                                          "".join("  %s=%s" % (k, metrics[k]) for k in sorted(metrics)
                                                                  if k.startswith(("memstats.peak_token_bytes", "ghc.max", "java.max", "py.tracemalloc_peak", "memstats.peak_arena")))))
    return True


def memory_metrics(version, err, gclog):
    m = {}
    if version in V.GOI:
        for line in err.splitlines():
            w = line.split()
            if not w:
                continue
            for k, val in re.findall(r"(\w+)=(\S+)", line):
                m["%s.%s" % (w[0], k)] = val
    elif version == "haskell":
        pats = {"ghc.bytes_allocated": r"([\d,]+) bytes allocated in the heap",
                "ghc.bytes_copied": r"([\d,]+) bytes copied during GC",
                "ghc.max_residency_bytes": r"([\d,]+) bytes maximum residency",
                "ghc.max_slop_bytes": r"([\d,]+) bytes maximum slop",
                "ghc.total_memory_mb": r"(\d+) Mi?B total memory in use",
                "ghc.gc_elapsed_s": r"GC\s+time\s+[\d.]+s\s+\(\s*([\d.]+)s elapsed\)",
                "ghc.gen0_collections": r"Gen\s+0\s+(\d+) colls",
                "ghc.gen1_collections": r"Gen\s+1\s+(\d+) colls"}
        for k, rx in pats.items():
            x = re.search(rx, err)
            if x:
                m[k] = x.group(1).replace(",", "")
    elif version == "java":
        try:
            text = open(gclog).read()
        except OSError:
            text = ""
        pauses = re.findall(r"Pause.*?(\d+)M->(\d+)M\((\d+)M\)\s+([\d.]+)ms", text)
        m["java.gc_pauses"] = len(pauses)
        if pauses:
            m["java.max_heap_before_gc_mb"] = max(int(p[0]) for p in pauses)
            m["java.max_heap_after_gc_mb"] = max(int(p[1]) for p in pauses)
            m["java.max_committed_mb"] = max(int(p[2]) for p in pauses)
            m["java.pause_ms_total"] = "%.3f" % sum(float(p[3]) for p in pauses)
    elif version in ("python", "pypy"):
        for k, val in re.findall(r"(tracemalloc\w*)=(\S+)", err):
            m["py." + k] = val
    return m


# --- main -----------------------------------------------------------------------

SCRIPTS = ["calibrate", "a-core", "a-store", "b-ack2", "b-ack3", "b-church", "b-store", "memory", "steady",
           "sweep", "default-gov"]


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("script", choices=SCRIPTS)
    ap.add_argument("--quick", action="store_true",
                    help="small items, 2 repeats, short targets and idles: a test of the harness, not results")
    ap.add_argument("--out", help="output directory (default bench/results-DATE-lang-SCRIPT, resumed if unfinished)")
    ap.add_argument("--versions", default=",".join(V.VERSIONS))
    ap.add_argument("--condition", default="performance",
                    help="performance (default), default (boot governor), or userspace-KHZ")
    ap.add_argument("--freqs", help="sweep: comma-separated kHz (default 4 spread over the available ones)")
    ap.add_argument("--no-governor", action="store_true", help="allow running with no cpufreq control (tests only)")
    ap.add_argument("--no-energy", action="store_true")
    ap.add_argument("--no-perf", action="store_true")
    ap.add_argument("--traces", action="store_true", help="save every power trace")
    ap.add_argument("--estimate-only", action="store_true", help="plan (pilots included), print the estimate, stop")
    ap.add_argument("--repeats", type=int, default=10)
    ap.add_argument("--target", type=float, default=3.0, help="A: the fastest version's block lasts this long")
    ap.add_argument("--block-budget", type=float, default=1800.0,
                    help="A: an item is in A only if its slowest version's block takes at most this (s); "
                         "the default lets one block and its idles fit one 45-minute invocation")
    ap.add_argument("--min-run", type=float, default=3.0, help="B: no single run shorter than this (s)")
    ap.add_argument("--fixed-n", type=int, default=0,
                    help="A: use this N for every item and skip the timing pilots; the time per run, for the "
                         "estimate, budget and timeouts, comes from --predict-from (a pilot runs where it has no data)")
    ap.add_argument("--predict-from", help="A with --fixed-n: comma-separated result directories whose runs.csv "
                                           "give the time per run (extrapolated to larger inputs)")
    ap.add_argument("--items", help="A and memory: only these items (comma-separated, e.g. empty,ack-3-2)")
    ap.add_argument("--max-run", type=float, default=120.0, help="B: no single run longer than this (s)")
    ap.add_argument("--cal-cap", type=float, default=90.0, help="calibrate: never start a run predicted past this")
    ap.add_argument("--calibration", help="calibration file (default bench/lang/calibration.json)")
    ap.add_argument("--steady", type=float, default=10.0, help="STEADY seconds")
    ap.add_argument("--steady-warmup", type=float, default=2.0, help="STEADY warm-up for java and pypy (s)")
    ap.add_argument("--steady-repeats", type=int, default=5)
    ap.add_argument("--memory-timeout", type=float, default=600.0)
    ap.add_argument("--settle", type=float, default=30.0)
    ap.add_argument("--idle", type=float, default=10.0)
    ap.add_argument("--gap", type=float, default=1.0, help="seconds between launches")
    ap.add_argument("--batch-minutes", type=float, default=10.0)
    ap.add_argument("--max-minutes", type=float, default=45.0)
    ap.add_argument("--cpu", type=int, default=3, help="core for the programs (the sampler is on core 0)")
    a = ap.parse_args()
    a.targets = TARGETS
    if a.quick:
        a.repeats = min(a.repeats, 2)
        a.steady_repeats = min(a.steady_repeats, 2)
        a.target, a.block_budget, a.min_run, a.max_run, a.cal_cap = 0.3, 10.0, 0.2, 5.0, 5.0
        a.targets = (0.2, 0.5, 1.0)
        a.steady, a.steady_warmup = 0.5, 0.3
        a.settle, a.idle, a.gap, a.batch_minutes = 0.0, 0.3, 0.0, 0.5
        a.memory_timeout = 60.0
    h = H(a, a.script)
    status = 1
    try:
        h.setup()
        s = a.script
        if s == "calibrate":
            fin = script_calibrate(h)
        elif s in ("a-core", "a-store"):
            fin = blocks_script(h, s, [a.condition])
        elif s == "sweep":
            freqs = [int(x) for x in a.freqs.split(",")] if a.freqs else None
            if freqs is None:
                av = h.cond.available_freqs() if h.cond.ok else []
                if not av:
                    if not a.no_governor:
                        raise Stop("no cpufreq frequencies here: the sweep needs the userspace governor")
                    freqs = []
                else:
                    pick = sorted({av[round(i * (len(av) - 1) / 3)] for i in range(4)})
                    freqs = pick
            conds = ["userspace-%d" % f for f in freqs] or ["uncontrolled"]
            if conds == ["uncontrolled"]:
                conds = [a.condition]
            h.log("sweep frequencies: %s" % ", ".join(conds))
            fin = blocks_script(h, "subset", conds)
        elif s == "default-gov":
            fin = blocks_script(h, "subset", ["default"])
        elif s.startswith("b-"):
            fin = b_script(h, s[2:])
        elif s == "steady":
            fin = script_steady(h)
        elif s == "memory":
            fin = script_memory(h)
        if fin and not a.estimate_only:
            open(os.path.join(h.out, "DONE"), "w").write(datetime.datetime.now().isoformat() + "\n")
            h.log("finished: %s. Summarise with: python3 bench/lang/summarise.py %s" % (h.out, h.out))
        status = 0 if (fin or a.estimate_only) else 75     # 75: stopped by --max-minutes, more to do
        if status == 75:
            h.log("more to do: run the same command again (exit status 75)")
    except Stop as e:
        h.log("\nSTOPPED: %s" % e)
        status = 2
    except KeyboardInterrupt:
        h.log("\ninterrupted: the batch in progress is not saved; run the same command to resume")
        status = 130
    finally:
        h.cond.restore()
    sys.exit(status)


if __name__ == "__main__":
    main()
