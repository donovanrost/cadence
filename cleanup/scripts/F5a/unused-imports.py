"""Remove imports the typechecker reports as unused (TS6133). Usage: typecheck output on stdin."""
import re, sys
todo = {}
for l in sys.stdin:
    m = re.match(r"(\S+)\(\d+,\d+\): error TS6133: '(\w+)' is declared", l)
    if m: todo.setdefault(m.group(1), set()).add(m.group(2))
for path, names in todo.items():
    t = open(path).read()
    for n in names:
        t, c = re.subn(rf"(\bimport \{{[^}}]*?)\b{n}\b,?\s*", r"\1", t, count=1)
        assert c, (path, n)
    open(path, "w").write(t)
