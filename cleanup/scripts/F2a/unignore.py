#!/usr/bin/env python3 -I
"""Drop F2a's feature folders from the F1 rule's ignores and the baseline (line filter, order kept).
Run from frontend/."""
import re
rx = re.compile(r'apps/console/src/features/(now|contacts|scheduling|replan|resolutions|planning|review)/')
for p in ("ast-grep/rules/hand-rolled-time-format.yml", "ast-grep/migration-baselines.json"):
    lines = open(p).read().split("\n")
    out = [l for l in lines if not rx.search(l)]
    open(p, "w").write("\n".join(out))
    print(p, len(lines) - len(out))
