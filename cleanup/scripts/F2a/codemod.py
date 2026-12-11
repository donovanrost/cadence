#!/usr/bin/env python3 -I
"""F2a codemod: regular hand-rolled time formatting -> @/ui formatters.

Run from the repo root: python3 -I cleanup/scripts/F2a/codemod.py
Handles the regular shapes only; irregular sites (day labels, `today ? "" : ...`,
optional chaining, local helpers with other bodies) were edited by hand.
"""
import re
import pathlib
import sys

ROOT = pathlib.Path("frontend/apps/console/src/features")
BATCH = ["now", "contacts", "scheduling", "replan", "resolutions", "planning", "review"]
E = r"[\w.]+"
NAMES = [
    "formatHourMinuteRange", "formatHourMinute", "formatIsoDay", "formatMonthDay", "formatWhen", "formatClock",
    "formatCount", "formatWeekdayDayMonth", "formatWeekdayDay", "formatDayMonth", "formatSpan", "isSameUtcDay",
]

HHMM_DEF = re.compile(r"^const hhmm = \(iso: string\) => `\$\{iso\.slice\(11, 16\)\}Z`;\n", re.M)
RULES = [
    (re.compile(r"\$\{(%s)\.slice\(11, 16\)\}[–-]\$\{(%s)\.slice\(11, 16\)\}Z" % (E, E)),
     r"${formatHourMinuteRange(\1, \2)}"),
    (re.compile(r"\$\{(%s)\.slice\(11, 16\)\}Z" % E), r"${formatHourMinute(\1)}"),
    (re.compile(r"(new Date\((?:[^()]|\([^()]*\))*\)|%s)\.toISOString\(\)\.slice\(0, 10\)" % E),
     r"formatIsoDay(\1)"),
    (re.compile(r"(?<![\w.?])(%s)\.slice\(5, 10\)" % E), r"formatMonthDay(\1)"),
    (re.compile(r"(?<![\w.?])(%s)\.slice\(0, 10\)" % E), r"formatIsoDay(\1)"),
]


def add_imports(src: str) -> str:
    used = [n for n in NAMES if re.search(r"\b%s\(" % n, src)]
    have = set()
    for m in re.finditer(r"import (?!type)\{([^}]*)\} from \"[^\"]+\";", src):
        have |= {x.strip() for x in m.group(1).split(",")}
    need = [n for n in used if n not in have and not re.search(r"(function|const) %s\b" % n, src)]
    if not need:
        return src
    m = re.search(r"import \{([^}]*)\} from \"@/ui\";", src)
    if m:
        return src[: m.start(1)] + m.group(1).rstrip().rstrip(",") + ", " + ", ".join(need) + " " + src[m.end(1):]
    line = 'import { %s } from "@/ui";\n' % ", ".join(need)
    imports = list(re.finditer(r"^import .*?;\n", src, re.M | re.S))
    if not imports:
        return line + src
    pos = imports[0].start()
    return src[:pos] + line + src[pos:]


def main() -> int:
    changed = []
    for d in BATCH:
        for p in sorted((ROOT / d).rglob("*")):
            if p.suffix not in (".ts", ".vue") or p.name.endswith(".test.ts"):
                continue
            src = p.read_text()
            out = src
            if HHMM_DEF.search(out):
                out = HHMM_DEF.sub("", out)
                out = re.sub(r"\bhhmm\(", "formatHourMinute(", out)
            for rx, rep in RULES:
                out = rx.sub(rep, out)
            out = add_imports(out)
            if out != src:
                p.write_text(out)
                changed.append(str(p))
    print("\n".join(changed))
    return 0


sys.exit(main())
