#!/usr/bin/env python3
"""Push the F3 dashboards to Grafana as drafts (uid prefix f3-draft-) and evaluate every panel target.

Usage: check_panels.py push|check|delete [--stack REGEX] [--grafana URL]
`check` runs each target through /api/ds/query over the last hour with the dashboard variables replaced
by --stack (default .*) and match-all values, and prints one row per target: dashboard, panel, rows or
EMPTY or ERROR. `delete` removes the drafts. Exit 1 on any ERROR.
"""
import glob, json, sys, urllib.request, urllib.error

args = sys.argv[1:]
cmd = args[0]
opt = lambda n, d: args[args.index(n) + 1] if n in args else d
STACK = opt("--stack", ".*")
G = opt("--grafana", "http://localhost:3000").rstrip("/")
ROOT = str(__import__("pathlib").Path(__file__).resolve().parents[3])
FILES = sorted(glob.glob(f"{ROOT}/dev/grafana/provisioning/dashboards/json/cadence-qa-*.json"))


def call(method, path, body=None):
    req = urllib.request.Request(G + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()[:400]


def panels(d):
    for p in d["panels"]:
        yield from ([p] + p.get("panels", []))


SUBS = {"$stack": STACK, "${stack}": STACK, "$view": ".*", "$route": ".*", "$area": "fleet", "$__rate_interval": "1m"}


def sub(s):
    for k in sorted(SUBS, key=len, reverse=True):
        s = s.replace(k, SUBS[k])
    return s


def draft(d):
    d = json.loads(json.dumps(d))
    d["uid"] = "f3-draft-" + d["uid"].replace("cadence-qa-", "")
    d["title"] = "F3 draft " + d["title"]
    return d


if cmd == "push":
    for f in FILES:
        d = draft(json.load(open(f)))
        s, r = call("POST", "/api/dashboards/db", {"dashboard": d, "overwrite": True, "folderUid": "cadence"})
        print(f.split("/")[-1], s, r if s != 200 else r.get("url"))
elif cmd == "delete":
    for f in FILES:
        d = draft(json.load(open(f)))
        print(d["uid"], call("DELETE", f"/api/dashboards/uid/{d['uid']}")[0])
elif cmd == "check":
    bad = 0
    for f in FILES:
        d = json.load(open(f))
        for p in panels(d):
            for t in p.get("targets", []):
                q = json.loads(sub(json.dumps(t)))
                q.update({"datasource": t["datasource"], "maxDataPoints": 500, "intervalMs": 15000})
                if t["datasource"]["type"] == "tempo" and "metricsQueryType" not in t:
                    # Grafana runs TraceQL search in the browser (the backend refuses it); ask Tempo itself.
                    import urllib.parse
                    with urllib.request.urlopen("http://localhost:3200/api/search?" + urllib.parse.urlencode({"q": q["query"], "limit": 20})) as resp:
                        n = len(json.load(resp)["traces"])
                    print(f"{d['uid']:22} | {p['title'][:58]:58} | {t['refId']} | {str(n) + ' traces (Tempo search API)' if n else 'EMPTY'}")
                    continue
                s, r = call("POST", "/api/ds/query", {"queries": [q], "from": "now-1h", "to": "now"})
                note = ""
                if s != 200:
                    status, bad = "ERROR", bad + 1
                    note = str(r)[:160]
                else:
                    res = r["results"].get(q["refId"], {})
                    frames = res.get("frames", [])
                    rows = sum(len((fr["data"]["values"] or [[]])[0]) for fr in frames)
                    if res.get("error"):
                        status, bad, note = "ERROR", bad + 1, res["error"][:160]
                    else:
                        status = f"{len(frames)} frames, {rows} rows" if rows else "EMPTY"
                print(f"{d['uid']:22} | {p['title'][:58]:58} | {t['refId']} | {status} {note}")
    sys.exit(1 if bad else 0)
