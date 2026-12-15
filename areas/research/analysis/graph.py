"""Feature dependency graph across the five layer apps.

A feature is Cadence.<Layer>.<Feature> (first segment after the layer). Edge weight = number of
distinct source files in feature A that reference feature B. Writes graph.json next to this file.
Usage: python graph.py <repo>
"""
import json
import os
import re
import sys
from collections import defaultdict

repo = sys.argv[1]
LAYERS = ["platform", "management", "control", "data", "reads"]
CAP = {l: l.capitalize() for l in LAYERS}
REF = re.compile(r"Cadence\.(Platform|Management|Control|Data|Reads)\.([A-Z]\w*)")
MULTI = re.compile(r"Cadence\.(Platform|Management|Control|Data|Reads)\.\{([^}]*)\}", re.S)
DEFMOD = re.compile(r"^\s*defmodule\s+Cadence\.(Platform|Management|Control|Data|Reads)\.([A-Z]\w*)", re.M)

loc = defaultdict(int)
files = defaultdict(set)
edges = defaultdict(lambda: defaultdict(set))
web = defaultdict(set)


def refs(text):
    out = set()
    for layer, feat in REF.findall(text):
        out.add(f"{layer.lower()}.{feat}")
    for layer, body in MULTI.findall(text):
        for part in body.split(","):
            name = part.strip().split(".")[0]
            if re.match(r"^[A-Z]\w*$", name):
                out.add(f"{layer.lower()}.{name}")
    return out


for layer in LAYERS:
    base = os.path.join(repo, f"apps/cadence_{layer}/lib")
    for root, _, fs in os.walk(base):
        for f in fs:
            if not f.endswith(".ex"):
                continue
            p = os.path.join(root, f)
            text = open(p, encoding="utf-8", errors="replace").read()
            m = DEFMOD.search(text)
            if not m:
                continue
            src = f"{m.group(1).lower()}.{m.group(2)}"
            loc[src] += text.count("\n")
            files[src].add(p)
            for dst in refs(text):
                if dst != src:
                    edges[src][dst].add(p)

wbase = os.path.join(repo, "apps/cadence_web/lib")
for root, _, fs in os.walk(wbase):
    for f in fs:
        if f.endswith(".ex"):
            p = os.path.join(root, f)
            for dst in refs(open(p, encoding="utf-8", errors="replace").read()):
                web[dst].add(os.path.relpath(p, wbase))

nodes = sorted(loc)
out = {
    "nodes": {n: {"loc": loc[n], "files": len(files[n]), "web_files": len(web.get(n, ()))} for n in nodes},
    "edges": [
        {"src": s, "dst": d, "w": len(ps)}
        for s, ds in edges.items()
        for d, ps in ds.items()
        if d in loc
    ],
}
json.dump(out, open(os.path.join(os.path.dirname(__file__), "graph.json"), "w"), indent=1)
print(f"{len(nodes)} features, {len(out['edges'])} edges, {sum(loc.values())} lines")
