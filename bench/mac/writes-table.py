#!/usr/bin/env python3
"""Render bench/mac/writes.csv as a markdown table (writes.md), one row per
program and implementation, in the order the CSV lists them."""
import csv
import os
import sys

here = os.path.dirname(os.path.abspath(__file__))
rows = list(csv.DictReader(open(os.path.join(here, "writes.csv"))))


def size(v):
    if v in ("", None):
        return "–"
    b = int(v)
    for unit, k in (("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("KB", 1e3)):
        if b >= k:
            return f"{b / k:.2f} {unit}"
    return f"{b} B"


def exact(v):
    return "–" if v in ("", None) else f"{int(v):,}"


names = {"goi": "GoI", "naive": "naive closure C", "hand": "hand C", "ghc": "GHC -O2"}
what = {"goi": "token writes", "naive": "heap allocated", "hand": "frames × frame size", "ghc": "heap allocated"}
out = ["| program | implementation | t nodes | written / allocated | what is counted | exact bytes | peak live |",
       "|---|---|---|---|---|---|---|"]
last = None
for r in rows:
    prog = r["program"] if r["program"] != last else ""
    last = r["program"]
    out.append(f"| {prog} | {names[r['implementation']]} | {r['placement']} | {size(r['bytes_written_or_allocated'])} "
               f"| {what[r['implementation']]} | {exact(r['bytes_written_or_allocated'])} | {size(r['peak_live_bytes'])} |")
text = "\n".join(out) + "\n"
open(os.path.join(here, "writes.md"), "w").write(text)
sys.stdout.write(text)
