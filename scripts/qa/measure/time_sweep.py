#!/usr/bin/env python3
"""Timed read sweep of the console API: one route list, one timing method.

Route lines are `route|query|class` (query tokens {now}, {now+24h}, {now-30d}, {day}, {day+7}); the class (detail,
list_page, aggregate, data) picks the target in docs/qa/targets.json `endpoint.p95_ms`. The script signs in once,
resolves every path parameter from live data (including a pass id), then for each GET route takes `--warmup`
discarded requests and `--n` measured ones (`--slow-n` when the warm-up median is over 1 s). Per request it records
the client wall time and the server's own cost header (x-cadence-db: queries, db_ms, wall_ms, rows, repeated; dev and
test builds only). Raw rows go to $QA_ARTIFACTS/<label>/raw.jsonl (default ~/qa-artifacts/measure), a summary to
summary.json and summary.md, graded against docs/qa/targets.json.

usage: time_sweep.py --label ref500 [--n 30] [--warmup 3] [--slow-n 10] [--only SUBSTR] [--profile reference|stress]
Needs the dev/stack env (E2E_ORG_ID, E2E_MISSION_ID, E2E_PERSONA_PASSWORD, BASE_URL):  mise exec -- ...
"""
import argparse, datetime, json, math, os, pathlib, re, statistics, sys, time
from client import Client, cost

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent.parent
ART = pathlib.Path(os.environ.get("QA_ARTIFACTS", str(pathlib.Path.home() / "qa-artifacts" / "measure")))

# parameter -> (list path under the mission, key path to the items, id keys)
RESOLVERS = {
    "spacecraft_id": ("/spacecraft", ["spacecraft"], ["id"]),
    "source_endpoint_id": ("/source-endpoints", [], ["source_endpoint_id"]),
    "dashboard_id": ("/dashboards", ["dashboards"], ["id"]),
    "playlist_id": ("/dashboard-playlists", ["playlists"], ["id"]),
    "item_id": ("/dashboard-library", ["items"], ["id"]),
    "command_group_id": ("/command-groups", ["groups"], ["id", "command_group_id"]),
    "command_id": ("/commands", ["commands"], ["id"]),
    "provider_id": ("/providers", ["providers"], ["id"]),
    "transport_id": ("/transports", ["transports"], ["id"]),
    "station_id": ("/ground-stations", ["stations"], ["id"]),
    "data_source_id": ("/data-sources", ["sources"], ["id"]),
    "binding_id": ("/data-source-bindings", ["bindings"], ["id"]),
    "profile_id": ("/profiles", ["profiles"], ["id"]),
    "template_id": ("/contact-planning/templates", ["templates"], ["id"]),
    "requirement_id": ("/contact-planning/requirements", ["requirements"], ["id"]),
    "revision": ("/config/revisions", ["revisions"], ["revision"]),
    "change_set_id": ("/config/revisions", ["revisions"], ["change_set_id"]),
    "request_id": ("/activations", ["requests"], ["id", "request_id"]),
    "plan_id": ("/contact-plans", ["plans"], ["id", "plan_id"]),
    "episode_id": ("/alarm-episodes", ["episodes"], ["id", "episode_id"]),
    "event_id": ("/events", ["events"], ["id", "event_id"]),
    "point_id": ("/telemetry/points", ["points"], ["id"]),
    "share_id": ("/dashboard-shares", [], ["id"]),
    "pass_id": ("/passes", [], ["id"]),
}
FIXED = {"kind": "spacecraft", "source_id": None}

# query strings some endpoints need to answer 200 instead of 422
def expand(q, ctx=None):
    q = q.replace("{spacecraft_id}", (ctx or {}).get("spacecraft_id", "")).replace("{req_cursor}", (ctx or {}).get("req_cursor", ""))
    now = datetime.datetime.now(datetime.timezone.utc)
    iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
    return (q.replace("{now+24h}", iso(now + datetime.timedelta(hours=24))).replace("{now-30d}", iso(now - datetime.timedelta(days=30))).replace("{now-7d}", iso(now - datetime.timedelta(days=7)))
            .replace("{now}", iso(now)).replace("{day+7}", (now + datetime.timedelta(days=7)).strftime("%Y-%m-%d"))
            .replace("{day}", now.strftime("%Y-%m-%d")))


def query_for(path, ctx):
    now = datetime.datetime.now(datetime.timezone.utc)
    iso = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
    day = now.strftime("%Y-%m-%d")
    if path.endswith("predicted-passes"):
        return f"from={iso(now)}&to={iso(now + datetime.timedelta(hours=24))}"
    if path.endswith("/contact-plans/days"):
        return f"from={day}&to={(now + datetime.timedelta(days=7)).strftime('%Y-%m-%d')}"
    if path.endswith("/contact-plans/demand"):
        return f"day={day}"
    if path.endswith("/single-bookings/routes"):
        return f"spacecraft_id={ctx.get('spacecraft_id', '')}"
    if path.endswith("/config/compare") or path.endswith("/config/rollback"):
        return "revision=1"
    return ""

# endpoint class (docs/qa/targets.json endpoint.p95_ms), by rule; the list is reviewed in docs/qa/strategy.md
DATA = ("telemetry", "history", "observations", "intervals", "/events", "/alarms", "alarm-episodes",
        "/passes", "predicted-passes", "audit", "diagnostics", "pass-review", "verifier-series",
        "protocol-anomalies", "contact-findings", "density")
AGGREGATE = ("/counts", "/action-queue", "/readiness", "/fleet", "/uplink", "/configuration/workspace",
             "/contact-planning", "/summary", "station-availability", "/contact-plans/days", "/contact-plans/demand",
             "/dashboards/:dashboard_id")


def klass(path):
    p = path
    if any(s in p for s in DATA):
        return "data"
    if any(p.endswith(s) or s + "/" in p for s in AGGREGATE) and not p.endswith("/settings"):
        return "aggregate"
    last = p.rstrip("/").split("/")[-1]
    if last.startswith(":") or re.search(r"/(session|settings|current|config)$", p):
        return "detail"
    return "list_page"


def dig(data, keys):
    for k in keys:
        if isinstance(data, dict):
            data = data.get(k)
    return data


def first_id(body, keys, idkeys):
    try:
        d = json.loads(body)
    except Exception:
        return None
    d = d.get("data", d) if isinstance(d, dict) else d
    items = dig(d, keys)
    if isinstance(items, list) and items and isinstance(items[0], dict):
        for k in idkeys:
            if k in items[0] and items[0][k] is not None:
                return str(items[0][k])
    return None


def pct(xs, q):
    xs = sorted(xs)
    if not xs:
        return None
    i = max(0, math.ceil(q * len(xs)) - 1)
    return xs[i]


def summarize(vals):
    if not vals:
        return {}
    med = statistics.median(vals)
    return {"median": round(med, 1), "p95": round(pct(vals, 0.95), 1), "max": round(max(vals), 1),
            "min": round(min(vals), 1), "spread_pct": round(100 * (max(vals) - min(vals)) / med, 1) if med else None}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--label", required=True)
    ap.add_argument("--n", type=int, default=30)
    ap.add_argument("--slow-n", type=int, default=10, help="n for endpoints whose warm-up median is over 1000 ms")
    ap.add_argument("--warmup", type=int, default=3)
    ap.add_argument("--only", default="")
    ap.add_argument("--profile", default="reference", choices=["reference", "stress"])
    ap.add_argument("--routes", default=str(HERE / "routes.ms2.txt"))
    a = ap.parse_args()

    org, mission = os.environ["E2E_ORG_ID"], os.environ["E2E_MISSION_ID"]
    out = ART / a.label
    out.mkdir(parents=True, exist_ok=True)
    targets = json.load(open(ROOT / "docs" / "qa" / "targets.json"))["endpoint"]["p95_ms"]
    if os.environ.get("AU1_USER") == "admin":  # the aged snapshot has only the environment administrator
        c = Client(os.environ.get("CADENCE_ADMIN_EMAIL", "admin@example.com"), os.environ["CADENCE_ADMIN_PASSWORD"], admin_mode=True)
    else:
        c = Client("qa-org-admin@example.com", os.environ["E2E_PERSONA_PASSWORD"])
    base = f"/api/v1/missions/{mission}"

    ctx = {"mission_id": mission, "organization_id": org}
    for param, (lst, keys, idkeys) in RESOLVERS.items():
        s, b, h, ms = c.get(base + lst)
        v = first_id(b, keys, idkeys) if s == 200 else None
        if v:
            ctx[param] = v
    if "point_id" in ctx and "spacecraft_id" in ctx:
        s, b, h, ms = c.get(f"{base}/telemetry/sources")
    s, b, h, ms = c.get(f"/api/v1/organizations/{org}/provider-accounts")
    v = first_id(b, ["accounts"], ["id"]) or first_id(b, [], ["id"])
    if v:
        ctx["id_provider_account"] = v
    s, b, h, ms = c.get(base + "/catalog")
    try:
        ctx["revision_id"] = json.loads(b)["data"]["database"]["current_revision"]["id"]
    except Exception:
        pass
    if "pass_id" not in ctx:  # /passes lists forward from now by default; the aged history ended hours ago, so ask the last 3 days
        now = datetime.datetime.now(datetime.timezone.utc)
        f = lambda t: t.strftime("%Y-%m-%dT%H:%M:%SZ")
        s, b, h, ms = c.get(base + f"/passes?from={f(now - datetime.timedelta(days=3))}&to={f(now)}&limit=5")
        try:
            ctx["pass_id"] = json.loads(b)["data"]["passes"][0]["id"]
        except Exception as e:
            print("pass_id not resolved:", e)
    # MS3: the cursor of the requirements' first page of 50, for the keyset read (`after`/`cursor`)
    s, b, h, ms = c.get(base + "/contact-planning/requirements?limit=50")
    try:
        d = json.loads(b)
        cur = (d.get("meta") or {}).get("next_cursor") or (d.get("data") or {}).get("next_cursor")
        if cur:
            ctx["req_cursor"] = str(cur)
    except Exception as e:
        print("requirements cursor not resolved:", e)
    json.dump(ctx, open(out / "context.json", "w"), indent=1)

    routes = [r.strip() for r in open(a.routes) if r.strip() and not r.startswith("#")]
    # a numeric point for the over-cap window: EPS.batt_current if the mission has it
    s, b, h, ms = c.get(base + "/telemetry/points")
    try:
        pts = json.loads(b)["data"]
        pts = pts["points"] if isinstance(pts, dict) else pts
        ids = [p["id"] for p in pts]
        ctx["numeric_point_id"] = "EPS.batt_current" if "EPS.batt_current" in ids else ids[0]
    except Exception as e:
        print("numeric point not resolved:", e)
    json.dump(ctx, open(out / "context.json", "w"), indent=1)
    results, skipped = [], []
    raw = open(out / "raw.jsonl", "w")
    for line in routes:
        route, _, rest = line.partition("|")
        qraw, _, klass_override = rest.partition("|")
        if a.only and a.only not in line:
            continue
        params = re.findall(r":([a-z_]+)", route)
        path, ok = route, True
        for p in params:
            val = ctx.get(p) or (ctx.get("id_provider_account") if p == "id" and "provider-accounts" in route else None) or FIXED.get(p)
            if not val:
                ok = False
                break
            path = path.replace(":" + p, val)
        if not ok:
            skipped.append({"route": route, "reason": "no live row for :" + p}); continue
        if route.startswith("/admin") or route.startswith("/auth") or route == "/session" and False:
            skipped.append({"route": route, "reason": "not a read of the mission console"}); continue
        q = expand(qraw, ctx) if qraw else query_for(route, ctx)
        url = "/api/v1" + path + ("?" + q if q else "")
        route = route + ("?" + qraw if qraw else "")
        warm = [c.get(url) for _ in range(a.warmup)]
        status = warm[-1][0]
        wm = statistics.median(w[3] for w in warm)
        n = a.slow_n if wm > 1000 else a.n
        rows = []
        for i in range(n):
            s, body, h, ms = c.get(url)
            k = cost(h)
            r = {"i": i, "t": round(time.time(), 2), "status": s, "client_ms": round(ms, 1), "bytes": len(body), **{x: k.get(x) for x in ("wall_ms", "db_ms", "queries", "rows", "repeated")}}
            rows.append(r)
            raw.write(json.dumps({"route": route, **r}) + "\n")
        raw.flush()
        cl = klass_override or klass(route.split("?")[0])
        wall = [r["wall_ms"] for r in rows if r["wall_ms"] is not None]
        res = {"route": route, "class": cl, "status": status, "n": n, "bytes": rows[-1]["bytes"],
               "client_ms": summarize([r["client_ms"] for r in rows]), "server_ms": summarize(wall),
               "db_ms": summarize([r["db_ms"] for r in rows if r["db_ms"] is not None]),
               "queries": rows[-1]["queries"], "rows": rows[-1]["rows"], "repeated": rows[-1]["repeated"],
               "target_p95": targets[cl][a.profile]}
        res["over"] = bool(res["server_ms"] and res["server_ms"]["p95"] > res["target_p95"])
        results.append(res)
        flag = "OVER" if res["over"] else "ok"
        print(f"{flag:4} {status} {cl:9} n={n:2} p95={res['server_ms'].get('p95')}ms target={res['target_p95']} q={res['queries']} rows={res['rows']} {route}", flush=True)

    json.dump({"label": a.label, "profile": a.profile, "at": datetime.datetime.now(datetime.timezone.utc).isoformat(),
               "results": results, "skipped": skipped, "context": ctx}, open(out / "summary.json", "w"), indent=1)
    with open(out / "summary.md", "w") as f:
        f.write(f"# {a.label} ({a.profile})\n\n| route | class | status | n | server p95 | median | max | spread% | db med | queries | rows | repeated | target | over |\n|---|---|---|---|---|---|---|---|---|---|---|---|---|---|\n")
        for r in sorted(results, key=lambda r: -(r["server_ms"].get("p95") or 0)):
            s = r["server_ms"]
            f.write(f"| {r['route']} | {r['class']} | {r['status']} | {r['n']} | {s.get('p95')} | {s.get('median')} | {s.get('max')} | {s.get('spread_pct')} | {r['db_ms'].get('median')} | {r['queries']} | {r['rows']} | {r['repeated']} | {r['target_p95']} | {'OVER' if r['over'] else ''} |\n")
        f.write("\nSkipped:\n" + "\n".join(f"- {s['route']}: {s['reason']}" for s in skipped) + "\n")


if __name__ == "__main__":
    main()
