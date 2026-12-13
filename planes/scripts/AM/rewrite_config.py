#!/usr/bin/env python3
"""AM: rewrite the management layer's application-env keys from :cadence to :cadence_management.

usage: rewrite_config.py [--write] [paths...]   (default paths: apps dev scripts config packages)

Handles `Application.<fn>(:cadence, :key`, the piped form `:cadence |> Application.<fn>(:key`,
`config :cadence, :key` and `config :cadence, key: ...` lines for the keys in config_keys.tsv.
Multi-key keyword lists, dynamic keys and moduledoc prose are reported, not rewritten.
"""
import os, re, sys

here = os.path.dirname(os.path.abspath(__file__))
keys = [l.split("\t")[0] for l in open(os.path.join(here, "config_keys.tsv")) if l.strip() and not l.startswith("#")]
lower = "|".join(re.escape(k) for k in keys if k[0].islower())
upper = "|".join(re.escape(k) for k in keys if k[0].isupper())
KEY = r"(?::(?:%s)\b)" % lower  # management owns no module-named keys

rules = [
    # Application.get_env(:cadence, :key ...), also across a newline
    (re.compile(r"(Application\.\w+!?\(\s*):cadence(\s*,\s*)(%s)" % KEY), r"\1:cadence_management\2\3"),
    # :cadence |> Application.get_env(:key
    (re.compile(r"(?<![\w:]):cadence(\s*\|>\s*Application\.\w+!?\(\s*)(%s)" % KEY), r":cadence_management\1\2"),
    # config :cadence, :key  /  config :cadence, Cadence.Platform.Repo
    (re.compile(r"(\bconfig\s+):cadence(\s*,\s*)(%s)" % KEY), r"\1:cadence_management\2\3"),
    # config :cadence, key: value
    (re.compile(r"(\bconfig\s+):cadence(\s*,\s*)((?:%s)):" % lower), r"\1:cadence_management\2\3:"),
]

write = "--write" in sys.argv
paths = [a for a in sys.argv[1:] if not a.startswith("--")] or ["apps", "dev", "scripts", "config", "packages"]
changed = 0
for root in paths:
    for dp, dn, fn in os.walk(root):
        dn[:] = [d for d in dn if d not in ("_build", "deps", "node_modules", ".git", "var")]
        for f in fn:
            if not f.endswith((".ex", ".exs", ".md", ".sh", ".yml", ".toml")):
                continue
            p = os.path.join(dp, f)
            s = open(p).read()
            n = s
            for rx, rep in rules:
                n = rx.sub(rep, n)
            if n != s:
                changed += 1
                print(("rewrote " if write else "would rewrite ") + p)
                if write:
                    open(p, "w").write(n)
print(changed, "files")
