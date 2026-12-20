#!/usr/bin/env python3
"""Summarise bench/lang results: statistics, ratios, flags, plots, RESULTS.md.

    python3 bench/lang/summarise.py [DIR ...] [--out OUT] [--quick] [--boot 2000]

DIR are result directories of bench/lang/run.py (default: every
bench/results-*-lang-* except calibrate and --quick ones; with --quick, only
the quick ones). OUT defaults to DIR/summary for one DIR, else
bench/results-DATE-lang-summary.

Writes to OUT:
  summary.csv   for every (script, condition, kind, item, version, figure):
                n, mean, SD, CV and a bootstrap 95% CI of the mean. The
                figures: seconds_per_run, {total,ddr,core}_j_per_run,
                total_mean_w, max_rss_kb, perf_* per run, and
                {total,ddr,core}_j_minus_empty (A and B: energy per run less
                the same version's EMPTY energy per run, same condition).
  ratios.csv    ratios of means with bootstrap 95% CIs: every version / c;
                goi-rev / goi-jump; goi-*-nokb / goi-* (no known-base over
                known-base, the old default over the new); goi-jump-opt /
                goi-jump (--opt=heights,regs,fuse over the default C); store / stream (and the Haskell UArray
                and Vector stores / stream), per version.
  flags.csv     CV > 10%; rows flagged by run.py (throttling, idle drift,
                a window under the minimum, energy not cut to the program's
                window, multiplexed counters); everything skipped.
  memory.csv    the memory pass, one row per item, version and figure.
  plots/*.png   (needs matplotlib) energy and time per program (A), energy
                and time against input (B), store/stream ratios, the
                frequency sweep, STEADY.
  RESULTS.md    bench/lang/RESULTS-TEMPLATE.md with its {{...}} filled in.

The bootstrap resamples the runs of each group (and, for a ratio, of each
of its two groups independently) --boot times with a fixed seed and takes
the 2.5 and 97.5 percentiles.
"""
import argparse
import csv
import datetime
import glob
import math
import os
import random
import re
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
BENCH = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import versions as V  # noqa: E402

SUMS = ("total", "ddr", "core")
PERF = ["cycles", "instructions", "l1d_cache", "l1d_cache_refill", "l1d_cache_wb", "l2d_cache",
        "l2d_cache_refill", "l2d_cache_wb", "ll_cache_miss_rd", "mem_access", "mem_access_wr",
        "bus_access"]
# categorical slots in fixed order, one per version (validated default palette)
COLOURS = dict(zip(V.VERSIONS, ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17",
                                "#6a4ce2", "#ec4647"]))
MARKERS = dict(zip(V.VERSIONS, ["o", "s", "^", "D", "v", "P", "X", "*"]))
# the GoI versions without known-base keep their sibling's hue (no ninth
# categorical colour): their own marker and a hatch on bars tell them apart
for _v in V.EXTRA:
    COLOURS[_v] = COLOURS[V.goi_base(_v)]
    MARKERS[_v] = {"goi-rev": "h", "goi-jump": "p"}[V.goi_base(_v)]
HATCH = {v: "//" for v in V.EXTRA}
CV_LIMIT = 0.10


def num(x):
    try:
        v = float(x)
        return v if math.isfinite(v) else None
    except (TypeError, ValueError):
        return None


def fmt(v, spec=".4g"):
    return "" if v is None else format(v, spec)


class Boot:
    def __init__(self, n, seed=1):
        self.n = n
        self.rng = random.Random(seed)

    def mean_ci(self, xs):
        if len(xs) < 2:
            return None, None
        ms = sorted(statistics.fmean(self.rng.choices(xs, k=len(xs))) for _ in range(self.n))
        return ms[int(0.025 * self.n)], ms[int(0.975 * self.n) - 1]

    def ratio_ci(self, xs, ys):
        if len(xs) < 2 or len(ys) < 2:
            return None, None
        rs = []
        for _ in range(self.n):
            d = statistics.fmean(self.rng.choices(ys, k=len(ys)))
            if d:
                rs.append(statistics.fmean(self.rng.choices(xs, k=len(xs))) / d)
        if len(rs) < self.n * 0.9:
            return None, None
        rs.sort()
        return rs[int(0.025 * len(rs))], rs[int(0.975 * len(rs)) - 1]

    def diff_ci(self, xs, ys):
        if len(xs) < 2 or len(ys) < 2:
            return None, None
        ds = sorted(statistics.fmean(self.rng.choices(xs, k=len(xs))) - statistics.fmean(self.rng.choices(ys, k=len(ys)))
                    for _ in range(self.n))
        return ds[int(0.025 * self.n)], ds[int(0.975 * self.n) - 1]


def read_csv(path):
    if not os.path.exists(path):
        return []
    with open(path) as f:
        return list(csv.DictReader(f))


def figures(row):
    """{figure: value} for one measured launch."""
    n = num(row.get("n")) or 1
    f = {"seconds_per_run": num(row.get("seconds_per_run")) or ((num(row.get("seconds")) or 0) / n or None)}
    for k in SUMS:
        f["%s_j_per_run" % k] = num(row.get("%s_j_per_run" % k))
    f["total_mean_w"] = num(row.get("total_mean_w"))
    f["max_rss_kb"] = num(row.get("time_max_rss_kb")) or num(row.get("max_rss_kb"))
    for p in PERF:
        v = num(row.get("perf_" + p))
        f["perf_%s_per_run" % p] = None if v is None else v / n
    return {k: v for k, v in f.items() if v is not None}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("dirs", nargs="*")
    ap.add_argument("--out")
    ap.add_argument("--quick", action="store_true")
    ap.add_argument("--boot", type=int, default=2000)
    ap.add_argument("--no-plots", action="store_true")
    a = ap.parse_args()
    dirs = a.dirs
    if not dirs:
        dirs = [d for d in sorted(glob.glob(os.path.join(BENCH, "results-*-lang-*")))
                if "-lang-calibrate" not in d and "-lang-summary" not in d and d.endswith("-quick") == a.quick]
    dirs = [os.path.abspath(d) for d in dirs]
    if not dirs:
        sys.exit("no result directories")
    out = a.out or (os.path.join(dirs[0], "summary") if len(dirs) == 1 else
                    os.path.join(BENCH, "results-%s-lang-summary%s" % (datetime.date.today().isoformat(),
                                                                     "-quick" if a.quick else "")))
    os.makedirs(out, exist_ok=True)
    boot = Boot(a.boot)

    runs, skipped, memory, machine = [], [], [], []
    for d in dirs:
        for r in read_csv(os.path.join(d, "runs.csv")):
            if r.get("status") == "ok":
                r["dir"] = os.path.basename(d)
                runs.append(r)
        for r in read_csv(os.path.join(d, "skipped.csv")):
            r["dir"] = os.path.basename(d)
            skipped.append(r)
        for r in read_csv(os.path.join(d, "memory.csv")):
            r["dir"] = os.path.basename(d)
            memory.append(r)
        if os.path.exists(os.path.join(d, "machine.txt")):
            machine.append((os.path.basename(d), open(os.path.join(d, "machine.txt")).read()))

    # groups: (script, condition, kind, item, version) -> {figure: [values]}, flags
    groups, gflags = {}, {}
    for r in runs:
        key = (r["script"], r["condition"], r["kind"], r["item"], r["version"])
        g = groups.setdefault(key, {})
        for k, v in figures(r).items():
            g.setdefault(k, []).append(v)
        for fl in filter(None, (r.get("flags") or "").split(";")):
            gflags.setdefault(key, {}).setdefault(fl.split("(")[0], 0)
            gflags[key][fl.split("(")[0]] += 1

    # EMPTY energy per run, per (condition, version): from any A job
    empty = {}
    for (script, cond, kind, item, v), g in groups.items():
        if item == "empty" and kind == "block":
            for k in SUMS:
                xs = g.get("%s_j_per_run" % k)
                if xs:
                    empty.setdefault((cond, v, k), []).extend(xs)
    for key, g in groups.items():
        script, cond, kind, item, v = key
        if item == "empty" or kind == "steady":
            continue
        for k in SUMS:
            e = empty.get((cond, v, k))
            xs = g.get("%s_j_per_run" % k)
            if e and xs:
                m = statistics.fmean(e)
                g["%s_j_minus_empty" % k] = [x - m for x in xs]
                g["_empty_%s" % k] = e

    # summary.csv
    srows = []
    for key in sorted(groups):
        g = groups[key]
        for fig in sorted(x for x in g if not x.startswith("_")):
            xs = g[fig]
            m = statistics.fmean(xs)
            sd = statistics.stdev(xs) if len(xs) > 1 else None
            cv = sd / abs(m) if sd is not None and m else None
            if fig.endswith("_minus_empty"):
                k = fig.split("_")[0]
                raw = g["%s_j_per_run" % k]
                lo, hi = boot.diff_ci(raw, g["_empty_%s" % k])
            else:
                lo, hi = boot.mean_ci(xs)
            fl = gflags.get(key, {})
            srows.append({"script": key[0], "condition": key[1], "kind": key[2], "item": key[3], "version": key[4],
                          "figure": fig, "n": len(xs), "mean": fmt(m, ".6g"), "sd": fmt(sd, ".4g"),
                          "cv": fmt(cv, ".4f"), "ci_lo": fmt(lo, ".6g"), "ci_hi": fmt(hi, ".6g"),
                          "flags": ";".join("%s x%d" % (k2, c) for k2, c in sorted(fl.items()))})
    write(os.path.join(out, "summary.csv"), srows)
    S = {(r["script"], r["condition"], r["kind"], r["item"], r["version"], r["figure"]): r for r in srows}

    # ratios.csv
    rrows = []

    def ratio(comp, k1, k2, fig, label_a, label_b):
        x, y = groups.get(k1, {}).get(fig), groups.get(k2, {}).get(fig)
        if not x or not y:
            return
        my = statistics.fmean(y)
        if not my:
            return
        lo, hi = boot.ratio_ci(x, y)
        rrows.append({"comparison": comp, "script": k1[0], "condition": k1[1], "kind": k1[2],
                      "item": k1[3], "a": label_a, "b": label_b, "figure": fig,
                      "ratio": fmt(statistics.fmean(x) / my, ".5g"), "ci_lo": fmt(lo, ".5g"),
                      "ci_hi": fmt(hi, ".5g"), "n_a": len(x), "n_b": len(y)})

    rfigs = ["seconds_per_run", "total_j_per_run", "ddr_j_per_run", "core_j_per_run", "total_j_minus_empty"]
    for key in sorted(groups):
        script, cond, kind, item, v = key
        ck = (script, cond, kind, item, "c")
        for fig in rfigs:
            if v != "c" and ck in groups:
                ratio("vs c", key, ck, fig, v, "c")
            if v in V.EXTRA:       # the old network over the new (known-base) one, or the options' C over the default's
                nk = (script, cond, kind, item, V.goi_base(v))
                if nk in groups:
                    ratio("opt vs default C" if v.endswith("-opt") else "no known-base vs known-base",
                          key, nk, fig, v, V.goi_base(v))
            if v == "goi-rev":
                jk = (script, cond, kind, item, "goi-jump")
                if jk in groups:
                    ratio("goi-rev vs goi-jump", key, jk, fig, "goi-rev", "goi-jump")
            prog, args = V.parse_item(item)
            if prog in ("store", "store-uarray", "store-vector"):
                sk = (script, cond, kind, V.item_name("stream", args), "haskell" if prog != "store" else v)
                if prog != "store" and v != "haskell":
                    continue
                if sk in groups:
                    ratio("%s vs stream" % prog, key, sk, fig, "%s %s" % (v, item), "%s %s" % (sk[4], sk[3]))
    write(os.path.join(out, "ratios.csv"), rrows)

    # flags.csv
    frows = []
    for r in srows:
        if r["cv"] and float(r["cv"]) > CV_LIMIT and r["figure"] in ("seconds_per_run", "total_j_per_run",
                                                                       "ddr_j_per_run", "core_j_per_run"):
            frows.append({"what": "cv>10%", "script": r["script"], "condition": r["condition"], "item": r["item"],
                          "version": r["version"], "detail": "%s CV %.1f%% (n=%s)" % (r["figure"], 100 * float(r["cv"]), r["n"])})
    for key, fl in sorted(gflags.items()):
        for k2, c in sorted(fl.items()):
            frows.append({"what": k2, "script": key[0], "condition": key[1], "item": key[3], "version": key[4],
                          "detail": "%d launch(es)" % c})
    for s in skipped:
        frows.append({"what": "skipped", "script": s.get("script"), "condition": s.get("condition"),
                      "item": s.get("item"), "version": s.get("version"), "detail": s.get("reason")})
    write(os.path.join(out, "flags.csv"), frows)
    write(os.path.join(out, "memory.csv"), memory)

    plots = [] if a.no_plots else make_plots(out, groups, S)
    fill_template(out, dirs, machine, srows, S, rrows, frows, memory, plots, empty)
    print("wrote %s (summary.csv %d rows, ratios.csv %d, flags.csv %d, %d plots)"
          % (out, len(srows), len(rrows), len(frows), len(plots)))


def write(path, rows):
    cols = []
    for r in rows:
        for k in r:
            if k not in cols:
                cols.append(k)
    with open(path, "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols or ["empty"])
        w.writeheader()
        w.writerows(rows)


# --- plots -------------------------------------------------------------------------

def make_plots(out, groups, S):
    try:
        import matplotlib
        matplotlib.use("Agg")
        import matplotlib.pyplot as plt
    except ImportError:
        print("matplotlib is not installed: no plots (pip install matplotlib, or apt install python3-matplotlib)")
        return []
    plt.rcParams.update({"font.size": 9, "axes.edgecolor": "#666666", "axes.labelcolor": "#191919",
                         "xtick.color": "#666666", "ytick.color": "#666666", "axes.grid": True,
                         "grid.color": "#e6e6e6", "grid.linewidth": 0.6, "axes.spines.top": False,
                         "axes.spines.right": False, "legend.frameon": False})
    pd = os.path.join(out, "plots")
    os.makedirs(pd, exist_ok=True)
    made = []

    def stat(key, fig):
        r = S.get(key + (fig,))
        if not r:
            return None
        m = float(r["mean"])
        lo = float(r["ci_lo"]) if r["ci_lo"] else m
        hi = float(r["ci_hi"]) if r["ci_hi"] else m
        return m, m - lo, hi - m

    keys = sorted(groups)
    combos = sorted({(k[0], k[1], k[2]) for k in keys})
    labels = {"seconds_per_run": "seconds per run", "total_j_per_run": "total energy per run (J above idle)",
              "ddr_j_per_run": "DDR energy per run (J)", "core_j_per_run": "VDD_CORE energy per run (J)",
              "total_j_minus_empty": "total energy per run less EMPTY (J)"}

    # A (and sweep/default-gov): grouped bars, one group per item
    for script, cond, kind in combos:
        if kind != "block":
            continue
        items = sorted({k[3] for k in keys if k[:3] == (script, cond, kind)}, key=item_order)
        vs = [v for v in V.ALL_VERSIONS if any(k[:3] == (script, cond, kind) and k[4] == v for k in keys)]
        for fig in ("seconds_per_run", "total_j_per_run", "ddr_j_per_run", "total_j_minus_empty"):
            if not any(S.get((script, cond, kind, i, v, fig)) for i in items for v in vs):
                continue
            w = max(6, 0.5 * len(items) * max(1, len(vs)) / 3)
            figo, ax = plt.subplots(figsize=(min(w, 22), 4.2))
            bw = 0.8 / max(len(vs), 1)
            for j, v in enumerate(vs):
                xs, ys, es = [], [], [[], []]
                for i, item in enumerate(items):
                    s = stat((script, cond, kind, item, v), fig)
                    if s and s[0] > 0:
                        xs.append(i + (j - (len(vs) - 1) / 2) * bw)
                        ys.append(s[0])
                        es[0].append(min(s[1], s[0] * 0.999))
                        es[1].append(s[2])
                ax.bar(xs, ys, width=bw * 0.9, color=COLOURS.get(v), label=v, yerr=es, hatch=HATCH.get(v),
                       edgecolor="#ffffff" if v in HATCH else None,
                       error_kw={"elinewidth": 0.8, "ecolor": "#191919", "capsize": 0})
            ax.set_yscale("log")
            ax.set_xticks(range(len(items)))
            ax.set_xticklabels(items, rotation=40, ha="right")
            ax.set_ylabel(labels[fig])
            ax.set_title("%s, %s: %s (mean, 95%% CI)" % (script, cond, labels[fig]), loc="left")
            ax.legend(ncol=min(len(vs), 8), loc="upper left", bbox_to_anchor=(0, -0.32))
            made.append(save(figo, pd, "%s_%s_%s.png" % (script, cond, fig)))

    # B: figures against input, one line per version
    for script, cond, kind in combos:
        if kind != "single" or script == "b-store":
            continue
        for fig in ("total_j_per_run", "seconds_per_run", "ddr_j_per_run"):
            figo, ax = plt.subplots(figsize=(6.5, 4.2))
            any_ = False
            for v in V.ALL_VERSIONS:
                pts = []
                for k in keys:
                    if k[:3] == (script, cond, kind) and k[4] == v:
                        s = stat(k, fig)
                        if s:
                            pts.append((V.parse_item(k[3])[1][-1], s))
                if not pts:
                    continue
                any_ = True
                pts.sort()
                ax.errorbar([p for p, _ in pts], [s[0] for _, s in pts],
                            yerr=[[s[1] for _, s in pts], [s[2] for _, s in pts]], color=COLOURS.get(v),
                            marker=MARKERS.get(v), markersize=6, linewidth=2, elinewidth=0.8, label=v)
            if not any_:
                plt.close(figo)
                continue
            ax.set_yscale("log")
            if script == "b-ack2":
                ax.set_xscale("log")
            ax.set_xlabel({"b-ack2": "n in ack 2 n", "b-ack3": "n in ack 3 n", "b-church": "K in church K"}.get(script, "input"))
            ax.set_ylabel(labels[fig])
            ax.set_title("%s, %s: %s against input" % (script, cond, labels[fig]), loc="left")
            ax.legend(loc="upper left", bbox_to_anchor=(1.0, 1.0))
            made.append(save(figo, pd, "%s_%s_%s.png" % (script, cond, fig)))

    # store / stream ratio against size, one panel per k
    for script, cond, kind in combos:
        sk = [k for k in keys if k[:3] == (script, cond, kind) and V.parse_item(k[3])[0] == "store"]
        if not sk:
            continue
        ks = sorted({V.parse_item(k[3])[1][1] for k in sk})
        figo, axs = plt.subplots(1, len(ks), figsize=(4.2 * len(ks), 3.8), squeeze=False, sharey=True)
        drawn = 0
        for ax, kk in zip(axs[0], ks):
            for v in V.ALL_VERSIONS:
                pts = []
                for k in sk:
                    b, k2 = V.parse_item(k[3])[1]
                    if k[4] != v or k2 != kk:
                        continue
                    s1 = stat(k, "total_j_per_run")
                    s2 = stat((script, cond, kind, V.item_name("stream", [b, k2]), v), "total_j_per_run")
                    if s1 and s2 and s2[0] > 0:
                        pts.append((b, s1[0] / s2[0]))
                if pts:
                    pts.sort()
                    drawn += 1
                    ax.plot([p for p, _ in pts], [r for _, r in pts], color=COLOURS.get(v), marker=MARKERS.get(v),
                            markersize=6, linewidth=2, label=v)
            ax.axhline(1.0, color="#666666", linewidth=0.8)
            ax.set_xscale("log", base=2)
            ax.set_xlabel("bytes (k = %d)" % kk)
        if not drawn:
            plt.close(figo)
            continue
        axs[0][0].set_ylabel("store / stream, total energy per run")
        axs[0][0].set_title("%s, %s: store over stream" % (script, cond), loc="left")
        axs[0][-1].legend(loc="upper left", bbox_to_anchor=(1.0, 1.0))
        made.append(save(figo, pd, "%s_%s_store_over_stream.png" % (script, cond)))

    # sweep: energy per run against frequency
    sweep = [k for k in keys if k[0] == "sweep" and k[1].startswith("userspace-")]
    if sweep:
        items = sorted({k[3] for k in sweep}, key=item_order)
        figo, axs = plt.subplots(1, len(items), figsize=(3.8 * len(items), 3.6), squeeze=False)
        for ax, item in zip(axs[0], items):
            for v in V.ALL_VERSIONS:
                pts = []
                for k in sweep:
                    if k[3] == item and k[4] == v and k[1].startswith("userspace-"):
                        s = stat(k, "total_j_per_run")
                        if s:
                            pts.append((int(k[1].split("-")[1]) / 1e6, s))
                if pts:
                    pts.sort()
                    ax.errorbar([p for p, _ in pts], [s[0] for _, s in pts],
                                yerr=[[s[1] for _, s in pts], [s[2] for _, s in pts]], color=COLOURS.get(v),
                                marker=MARKERS.get(v), markersize=6, linewidth=2, elinewidth=0.8, label=v)
            ax.set_yscale("log")
            ax.set_xlabel("CPU GHz")
            ax.set_title(item, loc="left")
        axs[0][0].set_ylabel("total energy per run (J)")
        axs[0][-1].legend(loc="upper left", bbox_to_anchor=(1.0, 1.0))
        made.append(save(figo, pd, "sweep_energy_vs_frequency.png"))

    # STEADY: energy per repetition
    st = [k for k in keys if k[2] == "steady"]
    if st:
        items = sorted({k[3] for k in st}, key=item_order)
        vs = [v for v in V.ALL_VERSIONS if any(k[4] == v for k in st)]
        figo, ax = plt.subplots(figsize=(max(6, len(items) * 1.6), 4))
        bw = 0.8 / max(len(vs), 1)
        for j, v in enumerate(vs):
            xs, ys, es = [], [], [[], []]
            for i, item in enumerate(items):
                k = next((k for k in st if k[3] == item and k[4] == v), None)
                s = stat(k, "total_j_per_run") if k else None
                if s and s[0] > 0:
                    xs.append(i + (j - (len(vs) - 1) / 2) * bw)
                    ys.append(s[0])
                    es[0].append(min(s[1], s[0] * 0.999))
                    es[1].append(s[2])
            ax.bar(xs, ys, width=bw * 0.9, color=COLOURS.get(v), label=v, yerr=es, hatch=HATCH.get(v),
                       edgecolor="#ffffff" if v in HATCH else None,
                   error_kw={"elinewidth": 0.8, "ecolor": "#191919", "capsize": 0})
        ax.set_yscale("log")
        ax.set_xticks(range(len(items)))
        ax.set_xticklabels(items, rotation=30, ha="right")
        ax.set_ylabel("total energy per repetition (J)")
        ax.set_title("STEADY: energy per in-process repetition", loc="left")
        ax.legend(ncol=min(len(vs), 8), loc="upper left", bbox_to_anchor=(0, -0.25))
        made.append(save(figo, pd, "steady_energy.png"))
    return made


def item_order(item):
    prog, args = V.parse_item(item)
    return (prog, args)


def save(fig, d, name):
    path = os.path.join(d, re.sub(r"[^A-Za-z0-9._-]+", "_", name))
    fig.tight_layout()
    fig.savefig(path, dpi=130, bbox_inches="tight")
    import matplotlib.pyplot as plt
    plt.close(fig)
    return path


# --- RESULTS.md --------------------------------------------------------------------

def md_table(rows, cols, heads=None):
    if not rows:
        return "_(none)_"
    heads = heads or cols
    out = ["| " + " | ".join(heads) + " |", "|" + "|".join("---" for _ in cols) + "|"]
    for r in rows:
        out.append("| " + " | ".join(str(r.get(c, "")) for c in cols) + " |")
    return "\n".join(out)


def ci(r, spec=".3g"):
    if not r:
        return ""
    m = float(r["mean"])
    if r.get("ci_lo"):
        return "%s [%s, %s]" % (format(m, spec), format(float(r["ci_lo"]), spec), format(float(r["ci_hi"]), spec))
    return format(m, spec)


def fill_template(out, dirs, machine, srows, S, rrows, frows, memory, plots, empty):
    tpl = os.path.join(HERE, "RESULTS-TEMPLATE.md")
    text = open(tpl).read() if os.path.exists(tpl) else "{{TABLES}}"
    combos = sorted({(r["script"], r["condition"], r["kind"]) for r in srows})
    fills = {"DATE": datetime.date.today().isoformat(),
             "DIRS": "\n".join("- `%s`" % (os.path.relpath(d, os.path.dirname(BENCH)) if d.startswith(BENCH) else d)
                                for d in dirs),
             "MACHINE": "\n\n".join("`%s`:\n\n```\n%s```" % (d, t.split("\n\n")[0] + "\n") for d, t in machine[:1]) or "_(none)_"}

    def per_version_table(kinds, scripts=None, figs=("seconds_per_run", "total_j_per_run", "ddr_j_per_run",
                                                       "core_j_per_run", "total_j_minus_empty", "max_rss_kb")):
        parts = []
        for script, cond, kind in combos:
            if kind not in kinds or (scripts and script not in scripts) or (not scripts and script in ("sweep", "default-gov")):
                continue
            items = sorted({r["item"] for r in srows if (r["script"], r["condition"], r["kind"]) == (script, cond, kind)},
                           key=item_order)
            rows = []
            for item in items:
                for v in V.ALL_VERSIONS:
                    if not S.get((script, cond, kind, item, v, "seconds_per_run")):
                        continue
                    base = S[(script, cond, kind, item, v, "seconds_per_run")]
                    row = {"item": item, "version": v, "n": base["n"], "flags": base["flags"]}
                    for f in figs:
                        row[f] = ci(S.get((script, cond, kind, item, v, f)))
                    rows.append(row)
            parts.append("**%s, condition %s** (mean [bootstrap 95%% CI])\n\n" % (script, cond) +
                         md_table(rows, ["item", "version", "n"] + list(figs) + ["flags"]))
        return "\n\n".join(parts) or "_(no runs)_"

    fills["A_TABLE"] = per_version_table(("block",), ["a-core", "a-store"])
    fills["B_TABLE"] = per_version_table(("single",))
    fills["STEADY_TABLE"] = per_version_table(("steady",), ["steady"], ("seconds_per_run", "total_j_per_run",
                                                                       "ddr_j_per_run", "core_j_per_run"))
    fills["SWEEP_TABLE"] = per_version_table(("block",), ["sweep", "default-gov"],
                                             ("seconds_per_run", "total_j_per_run", "ddr_j_per_run"))
    erows = []
    for (cond, v, k), xs in sorted(empty.items()):
        if k == "total":
            erows.append({"condition": cond, "version": v, "n": len(xs),
                          "EMPTY total J per run": "%.4g" % statistics.fmean(xs)})
    fills["EMPTY_TABLE"] = md_table(erows, ["condition", "version", "n", "EMPTY total J per run"])

    def rtable(comp_prefix, figs=("seconds_per_run", "total_j_per_run", "total_j_minus_empty")):
        rows = [r for r in rrows if r["comparison"].startswith(comp_prefix) and r["figure"] in figs]
        rows = [dict(r, value="%s [%s, %s]" % (r["ratio"], r["ci_lo"], r["ci_hi"])) for r in rows]
        return md_table(rows, ["script", "condition", "item", "a", "b", "figure", "value"],
                        ["script", "condition", "item", "a", "b", "figure", "ratio [95% CI]"])

    fills["RATIOS_C"] = rtable("vs c")
    fills["RATIOS_GOI"] = rtable("goi-rev vs goi-jump")
    fills["RATIOS_KB"] = rtable("no known-base")
    fills["RATIOS_STORE"] = rtable("store")
    keep = ("time_max_rss_kb", "memstats.peak_token_bytes", "memstats.peak_rss_kb", "memstats.peak_records",
            "memstats.peak_arena_bytes", "writestats.total_bytes", "ghc.max_residency_bytes", "ghc.bytes_allocated",
            "java.max_heap_before_gc_mb", "java.gc_pauses", "py.tracemalloc_peak")
    mrows = [r for r in memory if r.get("metric") in keep or r.get("metric", "").startswith(("memstats.", "jump"))]
    fills["MEMORY_TABLE"] = md_table(mrows, ["item", "version", "tool", "status", "metric", "value"])
    counts = {}
    for f in frows:
        counts[f["what"]] = counts.get(f["what"], 0) + 1
    fills["FLAGS"] = (", ".join("%s: %d" % kv for kv in sorted(counts.items())) or "none") + \
        "\n\nEvery flag is listed in `flags.csv`."
    fills["SKIPPED"] = md_table([f for f in frows if f["what"] == "skipped"],
                                ["script", "condition", "item", "version", "detail"])
    fills["PLOTS"] = "\n".join("![%s](plots/%s)" % (os.path.basename(p), os.path.basename(p)) for p in plots) or "_(no plots)_"
    fills["TABLES"] = "\n\n".join(fills[k] for k in ("A_TABLE", "B_TABLE"))
    for k, v in fills.items():
        text = text.replace("{{%s}}" % k, v)
    left = re.findall(r"\{\{(\w+)\}\}", text)
    for k in left:
        text = text.replace("{{%s}}" % k, "_(not available)_")
    open(os.path.join(out, "RESULTS.md"), "w").write(text)


if __name__ == "__main__":
    main()
