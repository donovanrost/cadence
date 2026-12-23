#!/usr/bin/env python3
"""Pool the raw.jsonl of several sweeps of one condition: per route the pooled server p95 (wall_ms), median, max,
status, queries, rows, against docs/qa/targets.json and, with --before, an earlier pooled table.
usage: pool.py --dirs aged500-s1 aged500-s2 aged500-s3 [--before EARLIER.md] [--out FILE.md]
Dirs are under $QA_ARTIFACTS (default ~/qa-artifacts/measure). Class and target come from each dir's summary.json (written by time_sweep.py)."""
import argparse, json, math, pathlib, re, statistics
ROOT = pathlib.Path(__file__).resolve().parents[3]
import os
ART = pathlib.Path(os.environ.get("QA_ARTIFACTS", str(pathlib.Path.home() / "qa-artifacts" / "measure")))

def p95(xs):
    xs = sorted(xs); return xs[max(0, math.ceil(0.95 * len(xs)) - 1)]

ap = argparse.ArgumentParser()
ap.add_argument("--dirs", nargs="+", required=True)
ap.add_argument("--before", default=None, help="an earlier pooled table (| route | class | status | n | before | ...) to compare against")
ap.add_argument("--out")
a = ap.parse_args()
before = {}
if a.before and pathlib.Path(a.before).exists():
    for line in open(a.before):
        c = [x.strip() for x in line.split("|")]
        if len(c) > 6 and c[1].startswith("/") and re.match(r"[\d.]+$", c[5] or ""):
            before[c[1]] = float(c[5])
raw, meta, order = {}, {}, []
for d in a.dirs:
    for line in open(ART / d / "raw.jsonl"):
        r = json.loads(line)
        if r["route"] not in raw:
            order.append(r["route"])
        raw.setdefault(r["route"], []).append(r)
    for s in json.load(open(ART / d / "summary.json"))["results"]:
        meta[s["route"]] = s
out = ["| route | class | status | n | before p95 | new p95 | median | max | target | result | queries | rows |", "|---|---|---|---|---|---|---|---|---|---|---|---|"]
for route in order:
    rs = raw[route]; m = meta[route]
    w = [r["wall_ms"] for r in rs if r["wall_ms"] is not None]
    if not w:
        continue
    p = p95(w); tgt = m["target_p95"]
    ok = p <= tgt and all(r["status"] == m["status"] for r in rs)
    b = before.get(route.split("?")[0])
    out.append(f"| {route} | {m['class']} | {m['status']} | {len(w)} | {b if b is not None else 'n/a'} | {p:.1f} | {statistics.median(w):.1f} | {max(w):.1f} | {tgt} | {'pass' if ok else 'FAIL'} | {rs[-1]['queries']} | {rs[-1]['rows']} |")
text = "\n".join(out) + "\n"
if a.out:
    open(a.out, "w").write(text)
print(text)
