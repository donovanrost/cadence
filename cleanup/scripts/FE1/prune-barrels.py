"""FE1: remove names from features/*/index.ts that no file outside the feature imports.

Run from the repo root. Prints every removal. A name counts as used when any file outside the
feature dir (console src, e2e, other frontend packages) that references the feature's index
mentions it as a word. Run `vp fmt` afterwards.
"""
import re, pathlib, sys

console = pathlib.Path("frontend/apps/console")
src = console / "src"
files = [p for base in (src, console / "e2e") for p in base.rglob("*") if p.suffix in (".ts", ".vue", ".mjs")]
texts = {p: p.read_text() for p in files}
EXP = re.compile(r'(?P<doc>(?:[ \t]*(?://[^\n]*|/\*\*.*?\*/)[ \t]*\n)*)export\s+(?P<type>type\s+)?\{(?P<body>[^}]*)\}(?P<from>\s*from\s*"[^"]+")?;[ \t]*\n', re.S)
removed = []
for idx in sorted((src / "features").glob("*/index.ts")):
    feat = idx.parent
    name = feat.name
    users = [t for p, t in texts.items() if feat not in p.parents and re.search(rf'features/{re.escape(name)}(/index\.ts)?"', t)]
    def used(n):
        return any(re.search(rf'\b{re.escape(n)}\b', t) for t in users)
    s = idx.read_text()
    def fix(m):
        items = [i.strip() for i in m.group("body").split(",") if i.strip()]
        keep = []
        for it in items:
            exported = re.split(r'\s+as\s+', re.sub(r'^type\s+', '', it))[-1]
            if used(exported): keep.append(it)
            else: removed.append(f"{name}: {exported}")
        if len(keep) == len(items): return m.group(0)
        if not keep: return ""
        t = m.group("type") or ""
        return f'{m.group("doc")}export {t}{{ {", ".join(keep)} }}{m.group("from") or ""};\n'
    new = EXP.sub(fix, s)
    if new != s: idx.write_text(new)
print("\n".join(removed)); print(len(removed), "names removed", file=sys.stderr)
