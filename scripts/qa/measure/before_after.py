#!/usr/bin/env python3
"""MS3: before/after per route against MS2, plus the p95 of the samples that did not overlap a background statement.
usage: before_after.py --dirs aged500-s1 aged500-s2 aged500-s3 --ms2 ms2-before-after-routes.md --ms2-col aged|fresh|stress
       [--bg bgwatch.log --bg-date 2026-12-19 --bg-tz -7] --out FILE.md
Raw rows carry `t` (epoch). The background log lines are `HH:MM:SS|pid|seconds so far|query` (local time, written every 2 s by
bgwatch.sh); a sample is `overlapped` when its time falls in [line time - seconds so far - 1, line time + 2]."""
import argparse, datetime, json, math, os, pathlib, re
ART = pathlib.Path(os.environ.get("QA_ARTIFACTS", str(pathlib.Path.home() / "qa-artifacts" / "measure")))
ROOT = pathlib.Path(__file__).resolve().parents[3]

def p95(xs):
    xs = sorted(xs); return xs[max(0, math.ceil(0.95 * len(xs)) - 1)] if xs else None

def norm(route):
    r = route.strip().strip("`")
    r = re.sub(r"^/missions/:mission_id", "", r)
    return r or "/"

ap = argparse.ArgumentParser()
ap.add_argument("--dirs", nargs="+", required=True)
ap.add_argument("--ms2")
ap.add_argument("--ms2-col", default="aged")
ap.add_argument("--bg")
ap.add_argument("--bg-date")
ap.add_argument("--bg-tz", type=float, default=-7)
ap.add_argument("--out", required=True)
a = ap.parse_args()

before = {}
if a.ms2:
    colname = {"aged": 7, "fresh": 9, "stress": 10}[a.ms2_col]
    for line in open(a.ms2):
        c = [x.strip() for x in line.split("|")]
        if len(c) > 10 and c[1].startswith(("`/", "/")):
            m = re.search(r"[\d.]+", c[colname].replace("*", "")) if c[colname] not in ("-", "") else None
            if m and c[1].startswith("`") or (m and "|" not in c[1]):
                before.setdefault(norm(c[1]), float(m.group(0)) if m else None)

windows = []
if a.bg and pathlib.Path(a.bg).exists():
    tz = datetime.timezone(datetime.timedelta(hours=a.bg_tz))
    d = datetime.date.fromisoformat(a.bg_date)
    for line in open(a.bg):
        p = line.rstrip("\n").split("|")
        if len(p) < 3:
            continue
        try:
            h, m, s = map(int, p[0].split(":")); secs = float(p[2])
        except ValueError:
            continue
        t = datetime.datetime(d.year, d.month, d.day, h, m, s, tzinfo=tz).timestamp()
        windows.append((t - secs - 1, t + 2))

def overlapped(t):
    return any(lo <= t <= hi for lo, hi in windows)

raw, meta, order = {}, {}, []
for d in a.dirs:
    summ = json.load(open(ART / d / "summary.json"))
    for r in summ["results"]:
        meta[r["route"]] = r
    for line in open(ART / d / "raw.jsonl"):
        r = json.loads(line)
        if r["route"] not in raw:
            order.append(r["route"])
        raw.setdefault(r["route"], []).append(r)

rows = []
for route in order:
    rs = raw[route]; m = meta.get(route, {})
    w = [r["wall_ms"] for r in rs if r.get("wall_ms") is not None]
    gap = [r["wall_ms"] for r in rs if r.get("wall_ms") is not None and r.get("t") and not overlapped(r["t"])]
    ov = sum(1 for r in rs if r.get("t") and overlapped(r["t"]))
    key = norm(route.split("?")[0]) + (("?" + route.split("?", 1)[1]) if "?" in route else "")
    b = before.get(key) if key in before else before.get(norm(route.split("?")[0]))
    target = m.get("target_p95")
    new = p95(w)
    rows.append((route, m.get("class"), m.get("status"), len(w), b, new, p95(gap), ov, target, m.get("queries"), m.get("rows")))

with open(a.out, "w") as f:
    f.write("| route | class | status | n | MS2 p95 | MS3 p95 | MS3 p95 (no bg overlap) | samples overlapped | target | result | queries | rows |\n|---|---|---|---|---|---|---|---|---|---|---|---|\n")
    for route, cl, st, n, b, new, g, ov, tg, q, rw in sorted(rows, key=lambda r: -(r[5] or 0)):
        res = "n/a" if new is None or tg is None else ("pass" if new <= tg else ("pass (gap)" if g is not None and g <= tg else "MISS"))
        f.write(f"| {route} | {cl} | {st} | {n} | {b if b is not None else '-'} | {new} | {g} | {ov} | {tg} | {res} | {q} | {rw} |\n")
print(len(rows), "routes;", sum(1 for r in rows if r[5] is not None and r[8] is not None and r[5] > r[8]), "over target")
