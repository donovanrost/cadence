#!/usr/bin/env python3 -I
"""E2: where a file has `alias Cadence.Dashboards.{...}` plus single `alias Cadence.Dashboards.X`
lines in the same block, merge them into the braces (credo AliasOrder compares the group).

Usage: merge_aliases.py <credo-log>
"""
import re, sys
log = open(sys.argv[1]).read()
files = set()
for m in re.finditer(r"not alphabetically", log):
    loc = re.search(r"┃\s+(\S+?):(\d+)(?::\d+)?\s+#", log[m.end():])
    files.add(loc.group(1))
for f in files:
    lines = open(f).read().split("\n")
    brace = [i for i, l in enumerate(lines) if re.match(r"\s*alias Cadence\.Dashboards\.\{[^}]*\}\s*$", l)]
    if not brace:
        continue
    bi = brace[0]
    names = set(re.findall(r"\w+", re.search(r"\{(.*)\}", lines[bi]).group(1)))
    drop = []
    # singles in the contiguous alias block around the brace line
    a = bi
    while a > 0 and lines[a - 1].strip().startswith("alias "): a -= 1
    b = bi
    while b + 1 < len(lines) and lines[b + 1].strip().startswith("alias "): b += 1
    for i in range(a, b + 1):
        m = re.match(r"\s*alias Cadence\.Dashboards\.(\w+)\s*$", lines[i])
        if m:
            names.add(m.group(1)); drop.append(i)
    indent = re.match(r"\s*", lines[bi]).group(0)
    lines[bi] = f"{indent}alias Cadence.Dashboards.{{{', '.join(sorted(names))}}}"
    for i in sorted(drop, reverse=True):
        del lines[i]
    open(f, "w").write("\n".join(lines))
    print("merged", f)
