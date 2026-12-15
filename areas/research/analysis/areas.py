"""Assign every feature to a candidate area and report the area-level dependency graph.

Plane features: Louvain at resolution 1.0 (seed 7), then named. Reads and Platform features go to the
area they depend on most (Platform features nothing in the planes depends on stay 'platform').
Writes assignment.tsv. Usage: python areas.py
"""
import json
import os
from collections import Counter, defaultdict

import networkx as nx

here = os.path.dirname(__file__)
g = json.load(open(os.path.join(here, "graph.json")))
nodes = g["nodes"]
out_w = defaultdict(Counter)
in_w = defaultdict(Counter)
for e in g["edges"]:
    out_w[e["src"]][e["dst"]] += e["w"]
    in_w[e["dst"]][e["src"]] += e["w"]

G = nx.Graph()
plane = [n for n in nodes if n.split(".")[0] in ("management", "control", "data")]
G.add_nodes_from(plane)
for e in g["edges"]:
    if e["src"] in G and e["dst"] in G:
        w = G[e["src"]][e["dst"]]["weight"] + e["w"] if G.has_edge(e["src"], e["dst"]) else e["w"]
        G.add_edge(e["src"], e["dst"], weight=w)
comms = nx.community.louvain_communities(G, weight="weight", resolution=1.0, seed=7)

NAMES = {
    "data.Runtime": "telemetry",
    "management.MissionModels": "fleet",
    "control.Contacts": "ground_network",
    "control.ContactPlanning": "contact_planning",
    "control.Commanding": "commanding",
    "control.DataSources": "data_sources",
    "control.Missions": "mission_runtime",
}
area = {}
for c in comms:
    name = next((v for k, v in NAMES.items() if k in c), None) or "unnamed_" + sorted(c)[0]
    for n in c:
        area[n] = name

# Dashboards is a consumer; give it its own provisional area to see its edges.
for n in list(area):
    if n.endswith(".Dashboards"):
        area[n] = "workspace"

def vote(n, table):
    c = Counter()
    for m, w in table[n].items():
        if m in area and area[m] != "platform":
            c[area[m]] += w
    return c

for n in nodes:
    layer = n.split(".")[0]
    if layer == "reads":
        c = vote(n, out_w)
        area[n] = c.most_common(1)[0][0] if c else "workspace"
for n in nodes:
    if n.split(".")[0] == "platform":
        c = vote(n, out_w)  # platform depending on a plane area would be a smell; none should
        area[n] = "platform" if not c else "platform?" + c.most_common(1)[0][0]
# Reads dashboards engine and screen-composition modules: workspace.
for n in nodes:
    if n.split(".")[0] == "reads" and n.split(".")[1] in ("Dashboards", "Attention", "ActionQueue", "EventLog"):
        area[n] = "workspace"

with open(os.path.join(here, "assignment.tsv"), "w") as f:
    for n in sorted(nodes):
        f.write(f"{n}\t{area[n]}\t{nodes[n]['loc']}\n")

loc = Counter()
for n, a in area.items():
    loc[a] += nodes[n]["loc"]
print("== lines per area (all layers)")
for a, l in loc.most_common():
    layers = Counter()
    for n in nodes:
        if area[n] == a:
            layers[n.split(".")[0]] += nodes[n]["loc"]
    print(f"  {a:18} {l:>7}  " + " ".join(f"{k}={v}" for k, v in layers.most_common()))

aw = Counter()
for e in g["edges"]:
    a, b = area[e["src"]], area[e["dst"]]
    if a != b and not b.startswith("platform") :
        aw[(a, b)] += e["w"]
print("\n== area -> area dependency weight (to Platform excluded)")
for (a, b), w in aw.most_common(40):
    rev = aw.get((b, a), 0)
    print(f"  {a:18} -> {b:18} {w:>4}" + (f"   (reverse {rev})" if rev else ""))
