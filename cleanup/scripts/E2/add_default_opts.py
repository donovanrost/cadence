#!/usr/bin/env python3 -I
"""E2: the facade defaulted `opts \\\\ []`; add the explicit `[]` at call sites flagged by the compiler.

Usage: add_default_opts.py <compiler-log>   (run from the repo root; paths in the log are relative to
the project dir given as the second argument, e.g. apps/cadence)
"""
import re, sys
log = open(sys.argv[1]).read()
proj = sys.argv[2]
pat = re.compile(r"warning: Cadence\.Dashboards\.\w+\.(\w+)/(\d+) is undefined or private\. Did you mean:\s+\* \w+/(\d+)\n((?:.*\n)*?)\n", re.M)
loc = re.compile(r"└─ ([^:\n]+):(\d+):(\d+)")
edits = {}
for m in pat.finditer(log):
    fn, have, want, rest = m.groups()
    if int(want) != int(have) + 1:
        print("SKIP (not +1)", m.group(0)[:120]); continue
    for path, line, col in loc.findall(rest):
        edits.setdefault(f"{proj}/{path}", set()).add((int(line), int(col), fn))
for path, es in edits.items():
    lines = open(path).read().split("\n")
    # apply bottom-up so earlier offsets stay valid
    for line, col, fn in sorted(es, reverse=True):
        # find the `(` after the function name at/after this position
        text = "\n".join(lines)
        off = sum(len(l) + 1 for l in lines[:line - 1]) + col - 1
        i = text.index(fn, off) + len(fn)
        if text[i] != "(":
            print("NO PAREN", path, line, fn); continue
        depth = 0
        j = i
        while True:
            c = text[j]
            if c in "([{": depth += 1
            elif c in ")]}":
                depth -= 1
                if depth == 0: break
            elif c == '"':
                j += 1
                while text[j] != '"':
                    if text[j] == "\\": j += 1
                    j += 1
            j += 1
        inner = text[i + 1:j].rstrip()
        text = text[:i + 1] + inner + ", []" + text[j:]
        lines = text.split("\n")
    open(path, "w").write("\n".join(lines))
    print("fixed", path, len(es))
