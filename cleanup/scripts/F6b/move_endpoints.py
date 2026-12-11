#!/usr/bin/env python3 -I
"""F6b: move endpoint functions into each feature's api entry (api.ts or api/ folder).

Run from the repo root, on a tree where the F6a base is checked out:

    python3 -I cleanup/scripts/F6b/move_endpoints.py

Steps (spec at the bottom, MOVES / FILE_MOVES / INDEXES / ENTRY):
  1. symbol moves: cut a top-level declaration (with its leading comment) out of a source module
     and append it to a destination module, deriving the destination's imports from the source's.
     Helpers the moved code needs stay in the source and are exported from it.
  2. file moves: git mv, with every import path rewritten.
  3. every import / re-export of a moved symbol is retargeted to the feature's api entry.
  4. api/index.ts files (re-exports only) are written.
Formatting and unused-import clean-up are left to `vp fmt` / `vp lint --fix` afterwards.
"""
import os
import re
import subprocess
import sys

ROOT = os.getcwd()
SRC = os.path.join(ROOT, "frontend/apps/console/src")


def rd(p):
    with open(p, encoding="utf-8") as f:
        return f.read()


def wr(p, s):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w", encoding="utf-8") as f:
        f.write(s)


# ---------------------------------------------------------------- scanning
def strip_noise(code):
    """Blank out comments and string literals so identifiers can be counted."""
    out = []
    i, n = 0, len(code)
    while i < n:
        c = code[i]
        if code.startswith("//", i):
            j = code.find("\n", i)
            i = n if j < 0 else j
        elif code.startswith("/*", i):
            j = code.find("*/", i + 2)
            i = n if j < 0 else j + 2
        elif c in "\"'":
            j = i + 1
            while j < n and code[j] != c:
                j += 2 if code[j] == "\\" else 1
            i = j + 1
        elif c == "`":
            j = i + 1
            while j < n and code[j] != "`":
                if code.startswith("${", j):
                    depth, k = 1, j + 2
                    while k < n and depth:
                        depth += {"{": 1, "}": -1}.get(code[k], 0)
                        k += 1
                    out.append(" " + strip_noise(code[j + 2 : k - 1]) + " ")
                    j = k
                else:
                    j += 2 if code[j] == "\\" else 1
            i = j + 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


IDENT = re.compile(r"(?<![\w$.])[A-Za-z_$][\w$]*")


def idents(code):
    s = strip_noise(code)
    # `...x` is a use; `.x` is a property
    s = s.replace("...", " ")
    return set(IDENT.findall(s))


# ------------------------------------------------------------ import parse
STMT = re.compile(
    r"^(?P<kw>import|export)\s+(?P<type>type\s+)?(?:(?P<default>[A-Za-z_$][\w$]*)\s*,?\s*)?"
    r"(?:\{(?P<specs>[^}]*)\}|\*(?:\s+as\s+(?P<ns>[\w$]+))?)?\s*from\s*(?P<q>[\"'])(?P<mod>[^\"']+)(?P=q);?[ \t]*\n?",
    re.M,
)


class Spec:
    def __init__(self, name, alias, is_type):
        self.name, self.alias, self.is_type = name, alias, is_type

    @property
    def local(self):
        return self.alias or self.name

    def text(self, whole_type):
        t = "type " if self.is_type and not whole_type else ""
        return f"{t}{self.name}" + (f" as {self.alias}" if self.alias else "")


def parse_specs(s):
    out = []
    for part in s.split(","):
        part = part.strip()
        if not part:
            continue
        is_type = False
        if part.startswith("type "):
            is_type, part = True, part[5:].strip()
        m = re.match(r"([\w$]+)(?:\s+as\s+([\w$]+))?$", part)
        out.append(Spec(m.group(1), m.group(2), is_type))
    return out


def resolve(frm_file, mod):
    """Module specifier -> absolute path under SRC (or None for packages)."""
    if mod.startswith("@/"):
        return os.path.normpath(os.path.join(SRC, mod[2:]))
    if mod.startswith("."):
        return os.path.normpath(os.path.join(os.path.dirname(frm_file), mod))
    return None


def spec_for(frm_file, target_abs, style_alias):
    if style_alias:
        return "@/" + os.path.relpath(target_abs, SRC)
    r = os.path.relpath(target_abs, os.path.dirname(frm_file))
    return r if r.startswith(".") else "./" + r


def emit(kw, whole_type, specs, mod):
    body = ", ".join(s.text(whole_type) for s in specs)
    return f'{kw} {"type " if whole_type else ""}{{ {body} }} from "{mod}";\n'


# ----------------------------------------------------------- declarations
def balanced(code):
    s = strip_noise(code)
    return sum(s.count(c) for c in "({[") == sum(s.count(c) for c in ")}]")


def find_decl(text, name):
    """(start, end) char offsets of the top-level declaration of `name`, with leading comment."""
    lines = text.split("\n")
    pat = re.compile(rf"^(export\s+)?(async\s+)?(function|const|type)\s+{re.escape(name)}\b")
    for i, ln in enumerate(lines):
        if not pat.match(ln):
            continue
        kind = pat.match(ln).group(3)
        j = i
        if kind == "function":
            while not re.match(r"^\}", lines[j]) and not (j == i and ln.rstrip().endswith(";")):
                j += 1
        else:
            while True:
                if lines[j].rstrip().endswith(";") and balanced("\n".join(lines[i : j + 1])) and (j + 1 >= len(lines) or not lines[j + 1][:1].isspace()):
                    break
                j += 1
        s = i
        while s > 0 and (lines[s - 1].lstrip().startswith(("//", "/**", "*", "*/"))):
            s -= 1
        off = lambda k: sum(len(x) + 1 for x in lines[:k])
        return off(s), off(j + 1)
    raise SystemExit(f"declaration {name} not found")


def top_level_names(text):
    names = {}
    for m in re.finditer(r"^(export\s+)?(?:async\s+)?(?:function|const|let|type|class)\s+([\w$]+)", text, re.M):
        names[m.group(2)] = bool(m.group(1))
    return names


PRIVATE = {"base", "decide"}
DESTRUCT = re.compile(r"^const \{([^}]*)\} = decoders;\n", re.M)

# ------------------------------------------------------------------ moves
files_cache = {}


def src_path(rel):
    return os.path.join(SRC, "features", rel)


def do_symbol_moves(moves):
    # global map: name -> (dest abs) per (src abs, name)
    dest_of = {}
    for mv in moves:
        for n in mv["names"]:
            dest_of[(src_path(mv["src"]), n)] = src_path(mv["dest"])
    moved_text = {}  # dest -> [(src, text)]
    for mv in moves:
        s = src_path(mv["src"])
        text = rd(s)
        for n in mv["names"]:
            a, b = find_decl(text, n)
            chunk = text[a:b]
            text = text[:a] + text[b:]
            moved_text.setdefault(src_path(mv["dest"]), []).append((s, n, chunk))
        wr(s, text)
    # build dests
    for dest, items in moved_text.items():
        imports = {}  # (mod, whole_type) -> {local: Spec}
        body_parts = []
        destructs = set()
        for s, n, chunk in items:
            if n not in PRIVATE:
                chunk = re.sub(rf"^((?:async\s+)?(?:function|const|type)\s+{re.escape(n)}\b)", r"export \1", chunk, count=1, flags=re.M)
            body_parts.append(chunk.rstrip("\n") + "\n")
        body = "\n".join(body_parts)
        used = idents(body)
        srcs = {}
        for s, n, chunk in items:
            srcs.setdefault(s, None)
        decl_here = {n for _, n, _ in items}
        for s in srcs:
            # the ORIGINAL imports of the source (read from git HEAD copy)
            orig = subprocess.run(["git", "show", "HEAD:" + os.path.relpath(s, ROOT)], capture_output=True, text=True, check=True).stdout
            orig_names = top_level_names(orig)
            for m in STMT.finditer(orig):
                if m.group("kw") != "import" or m.group("specs") is None:
                    continue
                for sp in parse_specs(m.group("specs")):
                    if sp.local in used and sp.local not in decl_here:
                        mod = m.group("mod")
                        tgt = resolve(s, mod)
                        if tgt is None:
                            nm = mod
                        else:
                            # moved elsewhere in this run?
                            moved_to = dest_of.get((tgt + "", sp.name))
                            nm = spec_for(dest, tgt, mod.startswith("@/")) if tgt else mod
                        key = (nm, bool(m.group("type")))
                        imports.setdefault(key, {})[sp.local] = sp
            for dm in DESTRUCT.finditer(orig):
                for part in dm.group(1).split(","):
                    part = part.strip()
                    if part and part in used:
                        destructs.add(part)
            # source-local top-level names (not moved) used by the moved code
            for nm_, exported in orig_names.items():
                if nm_ in used and nm_ not in decl_here and nm_ not in destructs:
                    # moved to another dest?
                    other = [d for (ss, nn), d in dest_of.items() if ss == s and nn == nm_]
                    tgt = other[0] if other else s
                    if tgt == dest:
                        continue
                    mod = spec_for(dest, tgt, False)
                    is_type = bool(re.search(rf"^(export\s+)?type\s+{re.escape(nm_)}\b", orig, re.M))
                    imports.setdefault((mod, False), {})[nm_] = Spec(nm_, None, is_type)
                    if not other:
                        add_export(s, nm_)
        head = []
        for (mod, whole_type), specs in imports.items():
            head.append(emit("import", whole_type, list(specs.values()), mod))
        if destructs:
            imports.setdefault(("@/api", False), {})["decoders"] = Spec("decoders", None, False)
            head = [emit("import", False, list(sp.values()), m) for (m, wt), sp in imports.items() if not wt] + [
                emit("import", True, list(sp.values()), m) for (m, wt), sp in imports.items() if wt
            ]
            head.append("\nconst { " + ", ".join(sorted(destructs)) + " } = decoders;\n")
        existing = rd(dest) if os.path.exists(dest) else ""
        if existing:
            raise SystemExit(f"{dest} exists; merge by hand")
        wr(dest, "".join(head) + "\n" + body)
    return dest_of


def add_export(path, name):
    t = rd(path)
    t2 = re.sub(rf"^((?:async\s+)?(?:function|const|type)\s+{re.escape(name)}\b)", r"export \1", t, count=1, flags=re.M)
    wr(path, t2)


def all_src_files():
    for dp, _, fns in os.walk(SRC):
        for f in fns:
            if f.endswith((".ts", ".vue")):
                yield os.path.join(dp, f)


def retarget(dest_of, entry_of):
    """Point every import/export of a moved symbol at the feature's api entry."""
    by_src = {}
    for (s, n), d in dest_of.items():
        by_src.setdefault(s, {})[n] = d
    for f in all_src_files():
        t = rd(f)
        changed = False
        extra = []

        def sub(m):
            nonlocal changed
            mod = m.group("mod")
            tgt = resolve(f, mod)
            if tgt is None or m.group("specs") is None:
                return m.group(0)
            cand = tgt if tgt.endswith(".ts") else tgt + ".ts"
            moved = by_src.get(cand)
            if not moved:
                return m.group(0)
            specs = parse_specs(m.group("specs"))
            go = [s for s in specs if s.name in moved]
            if not go:
                return m.group(0)
            keep = [s for s in specs if s.name not in moved]
            whole_type = bool(m.group("type"))
            kw = m.group("kw")
            out = ""
            if keep:
                out += emit(kw, whole_type, keep, mod)
            groups = {}
            for s in go:
                groups.setdefault(entry_of(moved[s.name], f), []).append(s)
            for entry, ss in groups.items():
                if os.path.normpath(entry) == os.path.normpath(f):
                    continue
                out += emit(kw, whole_type, ss, spec_for(f, entry, mod.startswith("@/")))
            changed = True
            return out

        # skip the destination files themselves (they were built already)
        if f in {d for d in dest_of.values()}:
            continue
        t2 = STMT.sub(sub, t)
        # the source module itself may still use the moved names
        if f in by_src:
            used = idents(strip_imports(t2))
            need = [n for n in by_src[f] if n in used and n not in PRIVATE]
            groups = {}
            for n in need:
                groups.setdefault(entry_of(by_src[f][n], f), []).append(n)
            for entry, ns in groups.items():
                specs = [Spec(n, None, is_type_decl(by_src[f][n], n)) for n in ns]
                t2 = add_import(t2, emit("import", False, specs, spec_for(f, entry, False)))
                changed = True
        if changed and t2 != t:
            wr(f, t2)


def is_type_decl(dest, name):
    return bool(re.search(rf"^(export\s+)?type\s+{re.escape(name)}\b", rd(dest), re.M))


def strip_imports(t):
    return STMT.sub("", t)


def add_import(t, stmt):
    ms = list(re.finditer(r"^import[^;]*;\n", t, re.M))
    if ms:
        e = ms[-1].end()
        return t[:e] + stmt + t[e:]
    return stmt + t


def prune_unused(paths):
    for p in paths:
        t = rd(p)
        body = strip_imports(t)
        used = idents(body)
        # `export { x } from` keep; only `import` pruned
        def sub(m):
            if m.group("kw") != "import" or m.group("specs") is None or m.group("default"):
                return m.group(0)
            specs = [s for s in parse_specs(m.group("specs")) if s.local in used]
            if not specs:
                return ""
            return emit("import", bool(m.group("type")), specs, m.group("mod"))

        t2 = STMT.sub(sub, t)
        # an unused `const { ... } = decoders;`
        def dsub(m):
            names = [x.strip() for x in m.group(1).split(",") if x.strip()]
            keep = [x for x in names if x in used]
            return "" if not keep else "const { " + ", ".join(keep) + " } = decoders;\n"

        t2 = DESTRUCT.sub(dsub, t2)
        if t2 != t:
            wr(p, t2)


def do_file_moves(file_moves):
    renames = {}
    for old, new, _target in file_moves:
        o, n = src_path(old), src_path(new)
        os.makedirs(os.path.dirname(n), exist_ok=True)
        subprocess.run(["git", "mv", o, n], check=True)
        renames[o] = (n, src_path(_target))
    for f in all_src_files():
        t = rd(f)

        def sub(m):
            mod = m.group("mod")
            # resolve against the file's ORIGINAL location (a moved file keeps its own imports valid by recomputing)
            origin = next((o for o, (n, _) in renames.items() if n == f), f)
            tgt = resolve(origin, mod)
            if tgt is None or tgt not in renames:
                if origin != f and tgt is not None:
                    # file moved but its import target did not: recompute relative path only
                    return m.group(0).replace(mod, spec_for(f, tgt, mod.startswith("@/")), 1)
                return m.group(0)
            new_abs, entry = renames[tgt]
            dest_dir = os.path.dirname(new_abs)
            use = new_abs if os.path.dirname(f) == dest_dir else entry
            return m.group(0).replace(mod, spec_for(f, use, mod.startswith("@/")), 1)

        t2 = STMT.sub(sub, t)
        if t2 != t:
            wr(f, t2)


def write_index(path, files, header=""):
    lines = [header] if header else []
    for fn in files:
        lines.append(f'export * from "./{fn}.ts";\n')
    wr(path, "".join(lines))
    subprocess.run(["git", "add", path], check=True)


# ------------------------------------------------------------------ spec
def mv(src, names, dest):
    return dict(src=src, names=names, dest=dest)


MOVES = [
    # contacts
    mv("contacts/attention.ts", ["decideProviderChange"], "contacts/api/attention.ts"),
    mv("contacts/contactEnd.ts", ["stopContact"], "contacts/api/contact-end.ts"),
    mv("contacts/findings.ts", ["fetchFindings"], "contacts/api/findings.ts"),
    mv("contacts/handStarted.ts", ["fetchPassOrContact"], "contacts/api/hand-started.ts"),
    mv("contacts/readiness.ts", ["recoverUplink"], "contacts/api/readiness.ts"),
    mv("contacts/release.ts", ["releasePass"], "contacts/api/release.ts"),
    mv("contacts/routes.ts", ["fetchRoutes"], "contacts/api/routes.ts"),
    mv("contacts/records.ts", ["fetchReservation", "fetchContactRecord"], "contacts/api/records.ts"),
    mv("contacts/singleBookings.ts", ["base", "searchOffers", "reserveOffer"], "contacts/api/single-bookings.ts"),
    # planning
    mv("planning/grants.ts", ["base", "fetchGrants", "issueGrant", "revokeGrant", "decide", "approveGrant", "rejectGrant", "resumeGrant", "narrowGrant"], "planning/api/grants.ts"),
    mv("planning/policy.ts", ["base", "fetchPolicy", "savePolicy", "decidePolicy"], "planning/api/policy.ts"),
    mv("planning/requirements.ts", ["base", "fetchRequirementSchema", "fetchRequirements", "fetchRequirement", "saveRequirement", "endRequirement", "fetchByTemplate"], "planning/api/requirements.ts"),
    mv("planning/supersedes.ts", ["fetchTemplateSupersedes", "fetchRequirementSupersedes"], "planning/api/supersedes.ts"),
    mv("planning/templates.ts", ["base", "fetchTemplateSchema", "previewTemplate", "saveTemplate"], "planning/api/templates.ts"),
    # scheduling
    mv("scheduling/day-strip.ts", ["fetchPlanDays"], "scheduling/api/day-strip.ts"),
    mv("scheduling/names.ts", ["fetchNames"], "scheduling/api/names.ts"),
    mv("scheduling/plan-history.ts", ["fetchPlanHistory"], "scheduling/api/plan-history.ts"),
    # replan
    mv("replan/station.ts", ["base", "fetchAvailability", "fetchStationImpact"], "replan/api.ts"),
]

MOVES.append(mv("planning/lifecycle.ts", ["transitionTemplate"], "planning/api/templates.ts"))

# old path, new path, module importers are retargeted to (the feature's api entry)
FILE_MOVES = [
    ("contacts/api.ts", "contacts/api/passes.ts", "contacts/api/index.ts"),
    ("contacts/passes-api.ts", "contacts/api/pass-window.ts", "contacts/api/index.ts"),
    ("planning/api.ts", "planning/api/summary.ts", "planning/api/index.ts"),
    ("scheduling/api.ts", "scheduling/api/index.ts", "scheduling/api/index.ts"),
    ("scheduling/plans-api.ts", "scheduling/api/plans.ts", "scheduling/api/index.ts"),
    ("scheduling/plan-detail-api.ts", "scheduling/api/plan-detail.ts", "scheduling/api/index.ts"),
    ("scheduling/drafting-api.ts", "scheduling/api/drafting.ts", "scheduling/api/index.ts"),
    ("scheduling/plan-actions-api.ts", "scheduling/api/plan-actions.ts", "scheduling/api/index.ts"),
    ("scheduling/availability-api.ts", "scheduling/api/availability.ts", "scheduling/api/index.ts"),
]

INDEXES = {
    "contacts/api/index.ts": ["passes", "pass-window", "attention", "contact-end", "findings",
                              "hand-started", "readiness", "release", "routes", "records", "single-bookings"],
    "planning/api/index.ts": ["summary", "grants", "policy", "requirements", "supersedes", "templates"],
    "scheduling/api/index.ts": ["plans", "plan-detail", "drafting", "plan-actions", "availability",
                                "day-strip", "names", "plan-history"],
}

SCHEDULING_INDEX_HEADER = (
    "/**\n * Contracts: docs/apogee/api/scheduling.md §4 (S3 drafts, S6 plans, plan detail with S2 demand).\n"
    " * One file per resource; this entry only re-exports.\n */\n"
)


def entry_of(dest, _importer):
    if os.path.basename(dest) == "api.ts":
        return dest
    return os.path.join(os.path.dirname(dest), "index.ts")


FIXUPS = [
    # (file, old, new): leftovers of the over-approximate identifier scan
    ("planning/api/policy.ts", "const { integer, object, string } = decoders;", "const { integer, object } = decoders;"),
    ("planning/api/requirements.ts", "const { integer, object, string, token } = decoders;", "const { integer, object, token } = decoders;"),
    ("planning/api/supersedes.ts", "\nconst { string } = decoders;\n", "\n"),
    ("planning/api/templates.ts", "const { integer, object, string, token } = decoders;", "const { integer, object, token } = decoders;"),
    ("replan/api.ts", "\nconst { string } = decoders;\n", "\n"),
    ("replan/api.ts", "type ApiResult, decoders }", "type ApiResult }"),
    ("planning/api/supersedes.ts", "type ApiResult, decoders }", "type ApiResult }"),
]
FIXUPS += [
    # tests that mock the module a moved function now lives in
    ("scheduling/review.test.ts", 'vi.mock("./plan-actions-api.ts"', 'vi.mock("./api/plan-actions.ts"'),
    ("scheduling/day-strip-cell.test.ts", 'vi.mock("./day-strip.ts", async (original) => {\n  const real = await original<typeof import("./day-strip.ts")>();',
     'vi.mock("./api/day-strip.ts", async (original) => {\n  const real = await original<typeof import("./api/day-strip.ts")>();'),
    ("scheduling/day-strip-cell.test.ts", "real.stripDays(", "stripDays("),
]
# dynamic imports in tests that named the old scheduling entry
DYNAMIC = [("scheduling/coverage.test.ts", "scheduling/errors.test.ts")]


def apply_fixups():
    for rel, old, new in FIXUPS:
        p = src_path(rel)
        t = rd(p)
        if old not in t:
            print("fixup not applied:", rel, old[:40])
            continue
        wr(p, t.replace(old, new, 1))
    for rel in DYNAMIC[0]:
        p = src_path(rel)
        wr(p, rd(p).replace('import("./api.ts")', 'import("./api/index.ts")'))


def main():
    srcs = sorted({src_path(m["src"]) for m in MOVES})
    dest_of = do_symbol_moves(MOVES)
    # retarget every importer of a moved symbol to the feature's api entry (a file move may follow)
    retarget(dest_of, entry_of)
    prune_unused(srcs)
    do_file_moves(FILE_MOVES)
    apply_fixups()
    for idx, files in INDEXES.items():
        header = SCHEDULING_INDEX_HEADER if idx.startswith("scheduling") else ""
        write_index(src_path(idx), files, header)
    print("done")


if __name__ == "__main__":
    main()
