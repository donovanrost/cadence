#!/usr/bin/env python3 -I
"""W1: rename Applications.HostContext -> Applications.ConsoleContext and
Applications.JSONBoundary -> Cadence.JSONBoundary. Run from the repo root."""
import pathlib, re, subprocess

root = pathlib.Path(subprocess.check_output(["git", "rev-parse", "--show-toplevel"], text=True).strip())

def git_mv(a, b):
    if (root / a).exists():
        subprocess.check_call(["git", "mv", a, b], cwd=root)

git_mv("apps/cadence/lib/cadence/applications/host_context.ex", "apps/cadence/lib/cadence/applications/console_context.ex")
git_mv("apps/cadence/test/cadence/applications/host_context_test.exs", "apps/cadence/test/cadence/applications/console_context_test.exs")
git_mv("apps/cadence/lib/cadence/applications/json_boundary.ex", "apps/cadence/lib/cadence/json_boundary.ex")
git_mv("apps/cadence/test/cadence/applications/json_boundary_test.exs", "apps/cadence/test/cadence/json_boundary_test.exs")

rules = [
    ("unsupported_application_host_context", "unsupported_application_context"),
    ("HostContext", "ConsoleContext"),
    ("host_context", "console_context"),
    ("lib/cadence/applications/json_boundary.ex", "lib/cadence/json_boundary.ex"),
    ("Cadence.Applications.JSONBoundary", "Cadence.JSONBoundary"),
]
files = subprocess.check_output(["git", "ls-files", "apps", "packages", "config", "dev", "scripts"], cwd=root, text=True).split("\n")
for f in files:
    p = root / f
    if not f.endswith((".ex", ".exs")) or not p.is_file():
        continue
    s = p.read_text()
    n = s
    for a, b in rules:
        n = n.replace(a, b)
    # grouped alias: alias Cadence.Applications.{..., JSONBoundary, ...} or single-line forms
    n = re.sub(r"alias Cadence\.Applications\.JSONBoundary\b", "alias Cadence.JSONBoundary", n)
    if n != s:
        p.write_text(n)
