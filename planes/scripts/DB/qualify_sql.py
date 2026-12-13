#!/usr/bin/env python3
"""Qualifies table names in SQL strings and Ecto string sources with their owner's schema (DB node).

Reads planes/nodes/S0-schema-map.tsv. For every .ex/.exs file under the given roots it rewrites:
  * a table named after a SQL keyword (FROM, JOIN, INTO, UPDATE, TRUNCATE [TABLE], LOCK TABLE,
    REFERENCES, ALTER TABLE, ANALYZE, DROP TABLE, USING) in a non-comment line: `FROM missions` ->
    `FROM platform.missions`; the two renamed tables also get their new name;
  * `from(x in "table", ...)` / `join(q, :x, [a], b in "table", ...)` -> `prefix: "<schema>"` option;
  * `Repo.insert_all("table", rows)` / `insert_all("table", rows, opts)` -> `prefix: "<schema>"` option.
It prints what it changed; sites it cannot place (comma lists, interpolation) are left for review.
Usage: qualify_sql.py [--dry-run] ROOT...
"""
import csv, os, re, sys

MAP = os.path.join(os.path.dirname(__file__), "../../nodes/S0-schema-map.tsv")
tables = {}
for r in csv.reader(open(MAP), delimiter="\t"):
    if r[0] == "old_table" or r[4] == "drop":
        continue
    tables[r[0]] = (r[1], r[3])  # old name -> (schema, new name)
    tables[r[3]] = (r[1], r[3])
names = "|".join(sorted(map(re.escape, tables), key=len, reverse=True))

KW = r"(?:FROM|JOIN|INTO|UPDATE|TRUNCATE(?:\s+TABLE)?|LOCK\s+TABLE|REFERENCES|ALTER\s+TABLE|ANALYZE|DROP\s+TABLE|USING)"
SQL = re.compile(r"(?i)(\b" + KW + r"\s+(?:ONLY\s+)?)(\"?)(" + names + r")(?![A-Za-z0-9_.])")
IN_SRC = re.compile(r'(\bin\s+)"(' + names + r')"')
INSERT_ALL = re.compile(r'(\binsert_all\(\s*)"(' + names + r')"')


def sub_sql(line):
    def f(m):
        schema, new = tables[m.group(3)]
        return f"{m.group(1)}{m.group(2)}{schema}.{new}"
    return SQL.sub(f, line)


def match_paren(text, open_idx):
    """Index of the ')' closing the '(' at open_idx; skips strings and sigils roughly."""
    depth, i, n = 0, open_idx, len(text)
    while i < n:
        c = text[i]
        if text.startswith('"""', i):
            i = text.index('"""', i + 3) + 3
            continue
        if c == '"':
            i += 1
            while text[i] != '"':
                i += 2 if text[i] == "\\" else 1
                if text[i - 1] == "#" and text[i] == "{":
                    d = 1; i += 1
                    while d:
                        d += {"{": 1, "}": -1}.get(text[i], 0); i += 1
            i += 1
            continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


def add_prefix_opts(text, report, path):
    # insert_all(...): append `prefix:` before the closing paren
    out, pos = [], 0
    while True:
        m = INSERT_ALL.search(text, pos)
        if not m:
            out.append(text[pos:]); break
        open_idx = text.index("(", m.start())
        close = match_paren(text, open_idx)
        schema, new = tables[m.group(2)]
        inner = text[open_idx + 1:close]
        if "prefix:" in inner:
            out.append(text[pos:close]); pos = close; continue
        out.append(text[pos:close].rstrip())
        out.append(f', prefix: "{schema}"')
        pos = close
        report.append((path, "insert_all", new))
    text = "".join(out)
    # from(x in "t", ...) and join(..., x in "t", ...): add prefix to the enclosing call
    out, pos = [], 0
    while True:
        m = IN_SRC.search(text, pos)
        if not m:
            out.append(text[pos:]); break
        schema, new = tables[m.group(2)]
        # nearest enclosing call: scan back for the unmatched '(' of from( / join(
        depth, i = 0, m.start() - 1
        call = None
        while i >= 0:
            c = text[i]
            if c in ")]}":
                depth += 1
            elif c in "([{":
                if depth == 0:
                    if c == "(":
                        call = i
                    break
                depth -= 1
            i += 1 - 2
        if call is None:
            out.append(text[pos:m.end()]); pos = m.end()
            report.append((path, "UNPLACED in-source", new)); continue
        head = re.search(r"(from|join)\s*$", text[:call])
        close = match_paren(text, call)
        inner = text[call + 1:close]
        if not head:
            out.append(text[pos:m.end()]); pos = m.end()
            report.append((path, "UNPLACED in-source", new))
            continue
        after = text[m.end():m.end() + 40]
        if after.lstrip().startswith(", prefix:"):  # already placed after the source
            out.append(text[pos:m.end()]); pos = m.end()
            continue
        if head.group(1) == "from" and re.search(r',\s*prefix:\s*"\w+"\s*$', inner):
            # an earlier run appended the option at the end of the call (Ecto wants it right after the source)
            out.append(text[pos:m.end()])
            out.append(f', prefix: "{schema}"')
            tail = re.search(r',\s*prefix:\s*"\w+"\s*$', inner)
            rest = text[m.end():call + 1 + tail.start()]
            out.append(rest)
            pos = close
            report.append((path, "moved prefix", new))
            continue
        if head.group(1) == "from" and "prefix:" in inner:
            out.append(text[pos:m.end()]); pos = m.end(); continue
        out.append(text[pos:m.end()]); out.append(f', prefix: "{schema}"'); pos = m.end()
        report.append((path, "in-source", new))
    return "".join(out)


def in_doc_heredoc(lines):
    inside, flags = False, []
    for l in lines:
        s = l.strip()
        if not inside and re.match(r"@(module|type)?doc\s+(~[sS])?\"\"\"", s):
            inside = True; flags.append(True); continue
        flags.append(inside)
        if inside and s.startswith('"""'):
            inside = False
    return flags


def main():
    dry = "--dry-run" in sys.argv
    roots = [a for a in sys.argv[1:] if not a.startswith("--")]
    changed, report = 0, []
    for root in roots:
        for dp, dn, fn in os.walk(root):
            dn[:] = [d for d in dn if d not in ("_build", "deps", "node_modules", "priv", ".git")]
            for f in fn:
                if not f.endswith((".ex", ".exs")):
                    continue
                path = os.path.join(dp, f)
                text = open(path).read()
                lines = text.split("\n")
                doc = in_doc_heredoc(lines)
                new = []
                for l, d in zip(lines, doc):
                    if d or l.lstrip().startswith("#") or re.match(r'\s*schema\s*\(?\s*"', l):
                        new.append(l)
                    else:
                        n = sub_sql(l)
                        if n != l:
                            report.append((path, "sql", l.strip()[:90]))
                        new.append(n)
                text2 = add_prefix_opts("\n".join(new), report, path)
                if text2 != text:
                    changed += 1
                    if not dry:
                        open(path, "w").write(text2)
    print(f"{changed} files changed")
    for r in report:
        if r[1].startswith("UNPLACED"):
            print("  ", *r)


main()
