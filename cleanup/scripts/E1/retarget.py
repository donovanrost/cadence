#!/usr/bin/env python3 -I
"""E1: retarget callers of the removed `Cadence` root facade to the owning contexts.

Run from the repo root: python3 -I cleanup/scripts/E1/retarget.py
Organisation-scoped facade forms (extra leading organization_id) drop that argument: the facade only
used it to check the mission belonged to the organisation before calling the runtime.
Run `mix format` on the touched files afterwards, then fix alias order with credo.
"""
import re, subprocess, sys

# facade fn -> (module, alias-needed-module, new fn name)
M = {
 "process_telemetry_ingress": ("Cadence.IngressTestSupport", "process_telemetry_ingress"),
 "process_and_persist_telemetry_ingress": ("Cadence.IngressTestSupport", "process_and_persist_telemetry_ingress"),
 "fetch_background_job": ("Cadence.Jobs", "fetch_job"),
 "list_ops_telemetry_points": ("Cadence.Ops.PointCatalog", "list_points"),
 "dashboard_source_capability_posture_events": ("Cadence.Dashboards.Diagnostics", "source_capability_posture_events"),
 "record_dashboard_source_capability_postures": ("Cadence.Dashboards.Diagnostics", "record_source_capability_postures"),
 "list_dashboard_source_capability_posture_events": ("Cadence.Dashboards.Diagnostics", "list_source_capability_posture_events"),
 "realized_contact_snapshot": ("Cadence.Runtime", "realized_contact_snapshot"),
 "path_runtime_snapshot": ("Cadence.Runtime", "path_runtime_snapshot"),
 "handle_path_transport_event": ("Cadence.Runtime", "handle_path_transport_event"),
 "handle_path_control_input": ("Cadence.Runtime", "handle_path_control_input"),
 "advance_realized_contact_time": ("Cadence.Runtime", "advance_realized_contact_time"),
}
# arity at which the facade form carries a leading organization_id
ORG_ARITY = {"realized_contact_snapshot": 3, "path_runtime_snapshot": 4,
             "handle_path_transport_event": 7, "handle_path_control_input": 7,
             "advance_realized_contact_time": 4}
# default-opts arities: fill `[]`
FILL_OPTS = {"list_dashboard_source_capability_posture_events": 3}

names = "|".join(sorted(M, key=len, reverse=True))
use = re.compile(r"(?<![\w.])Cadence\.(" + names + r")\(")

def split_args(s, start):
    """s[start] is just after '('; return (args, end_index_of_close_paren)."""
    depth, args, cur, i, q = 0, [], start, start, None
    while True:
        c = s[i]
        if q:
            if c == "\\": i += 1
            elif c == q: q = None
        elif c in "\"'": q = c
        elif c in "([{": depth += 1
        elif c in ")]}":
            if depth == 0:
                args.append(s[cur:i]); return args, i
            depth -= 1
        elif c == "," and depth == 0:
            args.append(s[cur:i]); cur = i + 1
        i += 1

files = subprocess.check_output(
    ["git", "ls-files", "apps", "packages", "dev", "scripts", "config"], text=True).split()
files = [f for f in files if f.endswith((".ex", ".exs")) and f != "apps/cadence/lib/cadence.ex"]
for f in files:
    src = open(f).read()
    if "Cadence." not in src or not use.search(src):
        continue
    needed = []
    out, pos = [], 0
    for m in use.finditer(src):
        if m.start() < pos:
            continue
        fn = m.group(1)
        mod, new_fn = M[fn]
        args, end = split_args(src, m.end())
        # bare trailing keyword options (`a: 1, b: 2`) are one argument
        kw = [i for i, a in enumerate(args) if re.match(r"\s*[a-z_]+:\s", a)]
        n = len([a for a in args if a.strip()]) - max(0, len(kw) - 1)
        if ORG_ARITY.get(fn) == n:
            args = args[1:]
            args[0] = args[0].lstrip()
        elif fn in ORG_ARITY and n not in (ORG_ARITY[fn] - 1, ORG_ARITY[fn] - 2):
            sys.exit(f"unexpected arity {n} for {fn} in {f}")
        if FILL_OPTS.get(fn) == n + 1:
            args.append(" []")
        last = mod.split(".")[-1]
        if mod not in needed and mod != "Cadence.IngressTestSupport":
            needed.append(mod)
        ref = mod if mod == "Cadence.IngressTestSupport" else last
        out.append(src[pos:m.start()])
        out.append(f"{ref}.{new_fn}(" + ",".join(args) + ")")
        pos = end + 1
    out.append(src[pos:])
    new = "".join(out)
    lines = new.split("\n")
    for mod in needed:
        last = mod.split(".")[-1]
        alias_ls = [l for l in lines if re.match(r"\s*alias ", l)]
        exact = any(re.match(r"\s*alias %s(\s*$|,)" % re.escape(mod), l) for l in alias_ls)
        parent = mod.rsplit(".", 1)[0]
        grouped = any(re.match(r"\s*alias %s\.\{[^}]*\b%s\b" % (re.escape(parent), last), l) for l in alias_ls)
        if exact or grouped:
            continue
        if any(re.search(r"[\s.{,]%s(?:\s*$|\s*,|\s*\})" % last, l) for l in alias_ls):
            sys.exit(f"alias clash for {last} in {f}")
        whole = re.compile(r"\s*alias [\w.]+(, as: \w+)?\s*$|\s*alias [\w.]+\.\{[^}]*\}\s*$")
        idx = [i for i, l in enumerate(lines) if whole.match(l)]
        if not idx:
            print("NO ALIAS ANCHOR", f, mod); continue
        i0 = idx[0]
        indent = re.match(r"\s*", lines[i0]).group(0)
        j = i0
        while j < len(lines) and whole.match(lines[j]) and lines[j].startswith(indent + "alias "):
            j += 1
        pos_ins = j
        for k in range(i0, j):
            if lines[k].strip().split()[1] > mod:
                pos_ins = k; break
        lines.insert(pos_ins, f"{indent}alias {mod}")
    open(f, "w").write("\n".join(lines))
    print("updated", f)
