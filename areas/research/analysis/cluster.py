"""Louvain communities over the plane features (Platform excluded as substrate).
Usage: python cluster.py [resolution] [include_reads 0|1]
"""
import json
import os
import sys

import networkx as nx

here = os.path.dirname(__file__)
g = json.load(open(os.path.join(here, "graph.json")))
res = float(sys.argv[1]) if len(sys.argv) > 1 else 1.0
with_reads = (sys.argv[2] if len(sys.argv) > 2 else "1") == "1"

def keep(n):
    layer = n.split(".")[0]
    return layer != "platform" and (with_reads or layer != "reads")

G = nx.Graph()
for n, a in g["nodes"].items():
    if keep(n):
        G.add_node(n, loc=a["loc"])
for e in g["edges"]:
    s, d = e["src"], e["dst"]
    if keep(s) and keep(d):
        w = G[s][d]["weight"] + e["w"] if G.has_edge(s, d) else e["w"]
        G.add_edge(s, d, weight=w)

comms = nx.community.louvain_communities(G, weight="weight", resolution=res, seed=7)
comms = sorted(comms, key=lambda c: -sum(G.nodes[n]["loc"] for n in c))
total_w = G.size(weight="weight")
cut = sum(d["weight"] for u, v, d in G.edges(data=True) if not any(u in c and v in c for c in comms))
print(f"resolution={res} reads={with_reads} communities={len(comms)} cross-community weight={cut}/{total_w:.0f} ({100*cut/total_w:.0f}%)")
for i, c in enumerate(comms):
    loc = sum(G.nodes[n]["loc"] for n in c)
    if loc < 1500:
        continue
    by_layer = {}
    for n in c:
        by_layer.setdefault(n.split(".")[0], []).append((G.nodes[n]["loc"], n.split(".")[1]))
    print(f"\n[{i}] {loc} lines, {len(c)} features")
    for layer in ["management", "control", "data", "reads"]:
        if layer in by_layer:
            items = sorted(by_layer[layer], reverse=True)
            print(f"  {layer:10} " + " ".join(f"{name}({l//1000 if l >= 1000 else '<1'}k)" for l, name in items[:14]) + (" …" if len(items) > 14 else ""))
small = [c for c in comms if sum(G.nodes[n]["loc"] for n in c) < 1500]
print(f"\n+ {len(small)} small communities ({sum(len(c) for c in small)} features)")
