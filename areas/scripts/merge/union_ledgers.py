#!/usr/bin/env python3
"""Resolve merge conflicts in the append-only ledgers (DECISIONS.md, BUGS.md) by keeping both
sides, ours first. Run from the integration worktree during an open merge; stages what it fixed."""
import re
import subprocess

LEDGERS = ["areas/DECISIONS.md", "areas/BUGS.md"]
unmerged = subprocess.run(["git", "diff", "--name-only", "--diff-filter=U"], capture_output=True, text=True).stdout.split()
for path in LEDGERS:
    if path not in unmerged:
        continue
    text = open(path).read()
    def keep_both(m):
        ours, theirs = m.group(1), m.group(2)
        sep = "" if ours.endswith("\n\n") or not ours else "\n"
        return ours + sep + theirs
    text = re.sub(r"<<<<<<< [^\n]*\n(.*?)=======\n(.*?)>>>>>>> [^\n]*\n", keep_both, text, flags=re.S)
    open(path, "w").write(text)
    subprocess.run(["git", "add", path], check=True)
    print(f"resolved {path}")
