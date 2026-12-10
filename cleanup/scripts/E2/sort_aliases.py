#!/usr/bin/env python3 -I
"""E2: sort the contiguous single-line alias group around each credo AliasOrder finding.

Usage: sort_aliases.py <credo-log>   (run from the repo root)
"""
import re, sys
log = open(sys.argv[1]).read()
hits = []
for m in re.finditer(r"not alphabetically", log):
    loc = re.search(r"┃\s+(\S+?):(\d+)(?::\d+)?\s+#", log[m.end():])
    hits.append((loc.group(1), loc.group(2)))
byfile = {}
for f, l in hits:
    byfile.setdefault(f, set()).add(int(l))
for f, ls in byfile.items():
    lines = open(f).read().split("\n")
    for l in ls:
        i = l - 1
        def single(s): return re.match(r"\s*alias [\w.]+(, as: \w+)?\s*$", s)
        a = i
        while a > 0 and single(lines[a - 1]): a -= 1
        b = i
        while b + 1 < len(lines) and single(lines[b + 1]): b += 1
        lines[a:b + 1] = sorted(lines[a:b + 1], key=lambda s: s.strip().split()[1].rstrip(","))
    open(f, "w").write("\n".join(lines))
    print("sorted", f)
