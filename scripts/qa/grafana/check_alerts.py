#!/usr/bin/env python3
"""Load the generated QA alert rules into Grafana as drafts (uid prefix f3-draft-), wait for one evaluation,
print each rule's health and state, then delete them. Usage: check_alerts.py [--keep]"""
import json, sys, time, urllib.request, urllib.error, yaml

G = "http://localhost:3000"
ROOT = str(__import__("pathlib").Path(__file__).resolve().parents[3])
doc = yaml.safe_load(open(f"{ROOT}/dev/grafana/provisioning/alerting/cadence-qa-targets.yaml"))


def call(method, path, body=None):
    req = urllib.request.Request(G + path, method=method, data=json.dumps(body).encode() if body is not None else None,
                                 headers={"Content-Type": "application/json", "X-Disable-Provenance": "true"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()[:300]


drafts = []
for g in doc["groups"]:
    for r in g["rules"]:
        body = {**{k: r[k] for k in ("title", "condition", "data", "noDataState", "execErrState", "annotations", "labels")},
                "uid": "f3-draft-" + r["uid"], "ruleGroup": "f3-draft-" + g["name"], "folderUID": "cadence", "orgID": 1, "for": r["for"]}
        body["title"] = "F3 draft " + r["title"]
        s, out = call("POST", "/api/v1/provisioning/alert-rules", body)
        if s != 201:
            print("create failed", r["uid"], s, out)
        drafts.append(body["uid"])
time.sleep(75)
s, rules = call("GET", "/api/prometheus/grafana/api/v1/rules")
seen = 0
for grp in rules["data"]["groups"]:
    for r in grp["rules"]:
        if r["uid"].startswith("f3-draft-"):
            seen += 1
            print(f"{r['uid'][9:]:36} health={r['health']:4} state={r['state']:9} {r.get('lastError', '')[:100]}")
print(len(drafts), "created,", seen, "evaluated")
if "--keep" not in sys.argv:
    for u in drafts:
        call("DELETE", f"/api/v1/provisioning/alert-rules/{u}")
    print("deleted", len(drafts))
