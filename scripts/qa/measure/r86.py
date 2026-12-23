#!/usr/bin/env python3
"""MS3 R86/R85 trigger: EXPLAIN and p95 (n=30) of the receipt-axis statements on the restored aged snapshot.
usage: r86.py --label aged30 --questdb http://127.0.0.1:10009 --out DIR
The statements are what `ObservationPage.query/3` (receipt axis, limit 101, 1-day window), `ObservationReader.decimated_query/3`
(time_axis: :receipt_time, timestamp_floor ... GROUP BY) and `ObservationReader.watermark_query/3` render for one point."""
import argparse, json, math, os, time, urllib.parse, urllib.request, datetime

ap = argparse.ArgumentParser()
ap.add_argument("--label", required=True); ap.add_argument("--questdb", default="http://127.0.0.1:10009")
ap.add_argument("--out", required=True); ap.add_argument("--n", type=int, default=30)
ap.add_argument("--mission", default="mission_r7krqhwxwy_1K"); ap.add_argument("--org", default="org_r7krqhwxwy_O")
ap.add_argument("--craft", default="spacecraft-earendil-006"); ap.add_argument("--point", default="HK.error_count")
a = ap.parse_args()
os.makedirs(a.out, exist_ok=True)

def q(sql):
    t = time.perf_counter()
    with urllib.request.urlopen(a.questdb + "/exec?" + urllib.parse.urlencode({"query": sql}), timeout=120) as r:
        body = json.load(r)
    return body, (time.perf_counter() - t) * 1000

def p95(xs):
    xs = sorted(xs); return xs[max(0, math.ceil(0.95 * len(xs)) - 1)]

hi = q(f"select max(receipt_time) from telemetry_observations where point_id = '{a.point}' and spacecraft_id = '{a.craft}'")[0]["dataset"][0][0]
lo = q(f"select min(receipt_time) from telemetry_observations where point_id = '{a.point}' and spacecraft_id = '{a.craft}'")[0]["dataset"][0][0]
fmt = lambda d: d.strftime("%Y-%m-%dT%H:%M:%S.%fZ")
parse = lambda s: datetime.datetime.strptime(s, "%Y-%m-%dT%H:%M:%S.%fZ")
hi_d, lo_d = parse(hi), parse(lo)
day_hi = fmt(hi_d); day_lo = fmt(hi_d - datetime.timedelta(days=1))
mid = lo_d + (hi_d - lo_d) / 2
mid_hi = fmt(mid); mid_lo = fmt(mid - datetime.timedelta(days=1))
base = f"mission_id = '{a.mission}' AND point_id = '{a.point}' AND realm = 'flight' AND organization_id = '{a.org}' AND spacecraft_id = '{a.craft}'"
cols = "sample_id, mission_id, spacecraft_id, point_id, point_name, receipt_time, observed_at, value_double, value_long, validity_state, quality_state"
val = "coalesce(value_double, value_long)"
aggs = f"min({val}) AS bucket_min, max({val}) AS bucket_max, avg({val}) AS bucket_mean, count() AS sample_count, first(quality_state) AS worst_quality_state, last({val}) AS bucket_last"
stm = {
  "page_receipt_1d_last": f"SELECT {cols} FROM telemetry_observations WHERE {base} AND receipt_time >= '{day_lo}' AND receipt_time <= '{day_hi}' ORDER BY receipt_time DESC, sample_id DESC LIMIT 101",
  "page_receipt_1d_mid": f"SELECT {cols} FROM telemetry_observations WHERE {base} AND receipt_time >= '{mid_lo}' AND receipt_time <= '{mid_hi}' ORDER BY receipt_time DESC, sample_id DESC LIMIT 101",
  "page_generation_1d_last (for contrast)": f"SELECT {cols} FROM telemetry_observations WHERE {base} AND observed_at >= '{day_lo}' AND observed_at <= '{day_hi}' ORDER BY observed_at DESC, sample_id DESC LIMIT 101",
  "aggregate_receipt_1d_5min": f"SELECT timestamp_floor('300000T', receipt_time) AS bucket_start, {aggs} FROM telemetry_observations WHERE {base} AND value_kind IN ('double', 'long') AND receipt_time >= '{day_lo}' AND receipt_time <= '{day_hi}' GROUP BY bucket_start ORDER BY bucket_start",
  "aggregate_receipt_30d_1h": f"SELECT timestamp_floor('3600000T', receipt_time) AS bucket_start, {aggs} FROM telemetry_observations WHERE {base} AND value_kind IN ('double', 'long') AND receipt_time >= '{lo}' AND receipt_time <= '{day_hi}' GROUP BY bucket_start ORDER BY bucket_start",
  "watermark_one_point_all_partitions (R85)": f"SELECT max(receipt_time) AS latest_receipt_time, min(receipt_time) AS retention_starts_at, count() AS sample_count FROM telemetry_observations WHERE {base}",
}
res = {"label": a.label, "receipt_range": [lo, hi], "statements": {}}
with open(os.path.join(a.out, f"{a.label}-explain.txt"), "w") as f:
    for name, sql in stm.items():
        f.write(f"=== {name}\n{sql}\n")
        body, _ = q("EXPLAIN " + sql)
        f.write("\n".join(r[0] for r in body["dataset"]) + "\n\n")
for name, sql in stm.items():
    for _ in range(3): q(sql)
    ts, rows = [], 0
    for _ in range(a.n):
        body, ms = q(sql); ts.append(ms); rows = body.get("count", len(body.get("dataset", [])))
    res["statements"][name] = {"rows": rows, "p95_ms": round(p95(ts), 1), "median_ms": round(sorted(ts)[len(ts)//2], 1), "max_ms": round(max(ts), 1)}
    print(f"{name:45} rows={rows:5} p95={res['statements'][name]['p95_ms']} median={res['statements'][name]['median_ms']} max={res['statements'][name]['max_ms']}", flush=True)
json.dump(res, open(os.path.join(a.out, f"{a.label}.json"), "w"), indent=1)
