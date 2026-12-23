#!/usr/bin/env python3
"""Grade a crawl report at the median (DEC-ORCH-11's open statistic): per visit, the median of the warm loads
against the warm limit, and the median of the cold loads against the cold limit, for the stack's condition.
usage: median_grade.py REPORT.json [--out FILE.md] [--condition reference|stress] [--min-loads N]
Reads measured.stats.{warm,cold}.readyMs from the JSON report (the crawler's own record) and docs/qa/targets.json.
For each visit over at the median it names the slowest request of the slowest graded load (endpoint, client ms,
the server's wall_ms from x-cadence-db), so contention (a fast read that waited) can be told from a read's own cost
by comparing with the quiet sweep p95 of the same endpoint (--sweep SUMMARY.json, optional).
"""
import argparse, json, pathlib, re, statistics, sys

ROOT = pathlib.Path(__file__).resolve().parents[3]


def med(xs):
    return statistics.median(xs) if xs else None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("report")
    ap.add_argument("--out")
    ap.add_argument("--condition", default="reference")
    ap.add_argument("--sweep", help="summary.json of the quiet sweep: route -> server p95")
    ap.add_argument("--min-loads", type=int, default=1)
    ap.add_argument("--raw", help="raw dir of per-visit files (every load): medians are taken from them")
    a = ap.parse_args()
    t = json.load(open(ROOT / "docs" / "qa" / "targets.json"))["screen"]
    rep = json.load(open(a.report))
    sweep = {}
    if a.sweep:
        for r in json.load(open(a.sweep))["results"]:
            sweep[re.sub(r":[a-z_]+", ":x", r["route"].split("?")[0])] = r["server_ms"].get("p95")
    rawloads = {}
    if a.raw:
        for f in pathlib.Path(a.raw).glob("*.json"):
            r = json.load(open(f))
            if "persona" not in r:
                continue
            rawloads[(r["persona"], r["id"])] = (r.get("measured") or {}).get("loads") or []
    rows, over, tot = [], [], 0
    for v in rep["visits"]:
        m = v.get("measured")
        if not m or v["outcome"] not in ("ready", "gated"):
            if v["outcome"] not in ("ready", "gated"):
                rows.append((v, None, None, "never ready / " + v["outcome"]))
                over.append(v)
            continue
        s = m["stats"]
        w0, c0 = s.get("warm") or {}, s.get("cold") or {}
        warm = w0.get("readyMs") or []
        cold = c0.get("readyMs") or ([c0["max"]] if c0.get("max") is not None else [])
        L = rawloads.get((v["persona"], v["id"]))
        if L:
            warm = [l["readyMs"] for l in L if l["kind"] == "warm"]
            cold = [l["readyMs"] for l in L if l["kind"] == "cold"]
            w0 = {"readyMs": warm, "max": max(warm) if warm else None}
            c0 = {"readyMs": cold, "max": max(cold) if cold else None}
            s = dict(s, warm=w0, cold=c0)
        wl = t["warm_ready_p95_ms"][a.condition][v["class"]]
        cl = t["cold_ready_p95_ms"][v["class"]]
        wm, cm = med(warm), med(cold)
        bad = []
        if wm is not None and wm > wl:
            bad.append(f"warm median {wm:.0f} > {wl}")
        if cm is not None and cm > cl:
            bad.append(f"cold median {cm:.0f} > {cl}")
        tot += 1
        rows.append((v, wm, cm, "; ".join(bad)))
        if bad:
            over.append(v)
    out = [f"# {pathlib.Path(a.report).name} graded at the median ({a.condition})", "",
           f"visits graded {tot}; over at the median {len(over)}", "",
           "| persona | visit | class | warm n | warm med | warm max | warm limit | cold n | cold med | cold max | cold limit | over | slowest request (client ms / server wall) | blame |",
           "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|"]
    for v, wm, cm, bad in rows:
        if not bad:
            continue
        m = v.get("measured")
        s = (m or {}).get("stats", {})
        sl = ((s.get("requests") or {}).get("slowest")) or {}
        db = sl.get("db") or ""
        wall = re.search(r"wall_ms=([\d.]+)", db)
        endpoint = sl.get("endpoint", "")
        quiet = sweep.get(re.sub(r":[a-z_]+", ":x", endpoint.replace("/api/v1", "")))
        sreq = f"{endpoint} {sl.get('ms', '')} / {wall.group(1) if wall else '?'}" + (f" (quiet p95 {quiet})" if quiet is not None else "")
        wl = t["warm_ready_p95_ms"][a.condition][v["class"]]
        cl = t["cold_ready_p95_ms"][v["class"]]
        w, c = (s.get("warm") or {}), (s.get("cold") or {})
        out.append(f"| {v['persona']} | {v['id']} | {v['class']} | {len(w.get('readyMs') or [])} | {wm and round(wm)} | {w.get('max')} | {wl} | {len(c.get('readyMs') or [])} | {cm and round(cm)} | {c.get('max')} | {cl} | {bad} | {sreq} | {s.get('blame')} |")
    text = "\n".join(out) + "\n"
    if a.out:
        open(a.out, "w").write(text)
    print(text)


if __name__ == "__main__":
    main()
