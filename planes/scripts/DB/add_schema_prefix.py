#!/usr/bin/env python3
"""Adds `@schema_prefix "<layer>"` before every `schema "<table>"` of apps/*/lib and applies the two
renames in the `schema` line (DB node; S0-schema-map.tsv is the source). Idempotent."""
import csv, glob, os, re

root = os.path.join(os.path.dirname(__file__), "../../..")
m = {}
for r in csv.reader(open(os.path.join(root, "planes/nodes/S0-schema-map.tsv")), delimiter="\t"):
    if r[0] != "old_table" and r[4] != "drop":
        m[r[0]] = (r[1], r[3])
        m[r[3]] = (r[1], r[3])
n = 0
for path in glob.glob(os.path.join(root, "apps/*/lib/**/*.ex"), recursive=True):
    s = open(path).read()
    def f(mm):
        global n
        indent, table = mm.group(1), mm.group(2)
        schema, new = m[table]
        n += 1
        return f'{indent}@schema_prefix "{schema}"\n{indent}schema "{new}"'
    out = re.sub(r'^([ \t]*)schema "([a-z_0-9]+)"', f, s, flags=re.M)
    # idempotence: collapse a doubled prefix line
    out = re.sub(r'([ \t]*@schema_prefix "\w+"\n)([ \t]*@schema_prefix "\w+"\n)', r"\1", out)
    if out != s:
        open(path, "w").write(out)
print(n, "schema modules")
