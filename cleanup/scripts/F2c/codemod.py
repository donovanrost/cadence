#!/usr/bin/env python3 -I
"""F2c: replace hand-rolled time/number/byte formatting in the remaining console folders with the
@/ui formatters, delete catalog formatBytes/formatMiB copies, and drop F2c entries from the F1 rule's
ignores and migration-baselines.json. Run from the repo root; a second run fails on missing text."""
import json, re, sys
from pathlib import Path

SRC = Path("frontend/apps/console/src/features")

def ensure_import(src, names):
    m = re.search(r'import \{([^}]*)\} from "@/ui";', src)
    if m:
        have = [n.strip() for n in m.group(1).split(",") if n.strip()]
        for n in names:
            if n not in have:
                have.append(n)
        return src[: m.start()] + 'import { ' + ", ".join(have) + ' } from "@/ui";' + src[m.end():]
    line = f'import {{ {", ".join(sorted(names))} }} from "@/ui";\n'
    # after the last top-level import line (single-line imports only)
    idx = [mm.end() for mm in re.finditer(r'^import [^\n]*;\n', src, re.M)]
    if idx:
        return src[: idx[-1]] + line + src[idx[-1]:]
    return line + src

def sub(src, old, new, path):
    if old not in src:
        sys.exit(f"{path}: missing {old!r}")
    return src.replace(old, new)

TL = '.toLocaleString("en-US")'
EDITS = {
 "audit/export.ts": (["formatIsoDay"], [
   ("new Date(to - query.days * 86_400_000).toISOString().slice(0, 10)", "formatIsoDay(to - query.days * 86_400_000)"),
   ("new Date(to - 1).toISOString().slice(0, 10)", "formatIsoDay(to - 1)"),
 ]),
 "audit/useAuditExport.ts": (["formatCount"], [
   ('${exportCap.toLocaleString("en-US")}', "${formatCount(exportCap)}"),
 ]),
 "auth/words.ts": (["formatMonthDay"], [
   ('/** MM-DD (§4 short date). */\nconst day = (iso: string) => iso.slice(5, 10);\n\n', ""),
   ("${day(i.invited_at)}", "${formatMonthDay(i.invited_at)}"),
   ("${day(i.expires_at)}", "${formatMonthDay(i.expires_at)}"),
 ]),
 "catalog/approval/RejectSheet.vue": (["formatCount"], [
   ('${reason.value.length.toLocaleString("en-US")} / ${REASON_MAX.toLocaleString("en-US")}', "${formatCount(reason.value.length)} / ${formatCount(REASON_MAX)}"),
 ]),
 "catalog/approval/WithdrawSheet.vue": (["formatCount"], [
   ('${reason.value.length.toLocaleString("en-US")} / ${REASON_MAX.toLocaleString("en-US")}', "${formatCount(reason.value.length)} / ${formatCount(REASON_MAX)}"),
 ]),
 "catalog/approval/withdraw-words.ts": (["formatCount"], [
   ('${REASON_MAX.toLocaleString("en-US")}', "${formatCount(REASON_MAX)}"),
 ]),
 "catalog/approval/words.ts": (["formatCount"], [
   ('${REASON_MAX.toLocaleString("en-US")}', "${formatCount(REASON_MAX)}"),
 ]),
 "changes/api.ts": (["formatCount"], [
   ('value.toLocaleString("en-US")', "formatCount(value)"),
 ]),
 "changes/itemLines.ts": (["formatCount"], [
   ('v.toLocaleString("en-US")', "formatCount(v)"),
 ]),
 "kit/KitScreen.vue": (["formatIsoDay"], [
   ("now.value.toISOString().slice(0, 10)", "formatIsoDay(now.value)"),
 ]),
 "sources/platform.ts": (["formatWhen"], [
   ("/** §4: a time today is `03:10Z`; another day `11-13 23:58Z`. */\nconst when = (aos: string, now: Date) => {\n  const at = new Date(aos);\n  return at.toISOString().slice(0, 10) === now.toISOString().slice(0, 10)\n    ? formatHourMinute(at)\n    : formatShort(at);\n};\n\n", ""),
   ("when(p.aos, now)", "formatWhen(p.aos, now)"),
   ("import { formatCount, formatHourMinute, formatShort, plural } from", "import { formatCount, plural } from"),
 ]),
 "spacecraft/configuration/words.ts": (["formatCount"], [
   ('${n.toLocaleString("en-US")}', "${formatCount(n)}"),
   ('${p.frame_size.toLocaleString("en-US")}', "${formatCount(p.frame_size)}"),
 ]),
}

for rel, (names, subs) in EDITS.items():
    p = SRC / rel
    s = p.read_text()
    for old, new in subs:
        s = sub(s, old, new, rel)
    p.write_text(ensure_import(s, names))

# SpacecraftDetailScreen: the title label is craftLabel(sc) (identity rule, below).
p = SRC / "spacecraft/SpacecraftDetailScreen.vue"; s = p.read_text()
s = sub(s, "  const name = craftName(sc.name);\n  return sc.scid === null ? name : `${name} · SCID ${sc.scid}`;", "  return craftLabel(sc);", "SpacecraftDetailScreen")
p.write_text(sub(s, "  craftName,\n", "  craftLabel,\n", "SpacecraftDetailScreen"))

# Kit copies replace the catalog ones.
p = SRC / "catalog/importRun.ts"; s = p.read_text()
s = re.sub(r'/\*\* `4\.1 GB`.*?\n}\n\n', "", s, flags=re.S)
p.write_text(s)
p = SRC / "catalog/upload.ts"; s = p.read_text()
s = re.sub(r'\n/\*\* Limits are binary on the server.*?\n}\n', "", s, flags=re.S)
p.write_text(ensure_import(s, ["formatMiB"]))
p = SRC / "catalog/UploadPanel.vue"; s = p.read_text()
s = sub(s, "import { formatMiB, precheck,", "import { precheck,", "UploadPanel")
p.write_text(ensure_import(s, ["formatMiB"]))
p = SRC / "catalog/ImportRunBody.vue"; s = p.read_text()
s = sub(s, "import { formatBytes, rolloutTarget,", "import { rolloutTarget,", "ImportRunBody")
p.write_text(ensure_import(s, ["formatBytes"]))
p = SRC / "catalog/artifact.ts"; s = p.read_text()
s = sub(s, 'import { formatBytes } from "./importRun.ts";\n', "", "artifact")
p.write_text(ensure_import(s, ["formatBytes"]))
# now/ is F2a's folder; only the import of the deleted copy moves (smallest out-of-scope edit).
p = SRC / "now/attentionWords.ts"; s = p.read_text()
s = sub(s, 'import { formatBytes } from "@/features/catalog/importRun.ts";\n', "", "attentionWords")
p.write_text(ensure_import(s, ["formatBytes"]))

# Rule ignores and baseline: drop this batch's entries.
mine = ("audit/", "auth/", "catalog/", "changes/", "kit/", "sources/", "spacecraft/")
pre = "apps/console/src/features/"
r = Path("frontend/ast-grep/rules/hand-rolled-time-format.yml"); t = r.read_text()
t = "".join(l for l in t.splitlines(True)
            if not (l.strip().startswith(f'"{pre}') and l.strip()[len(pre) + 1:].startswith(mine)))
r.write_text(t)
b = Path("frontend/ast-grep/migration-baselines.json")
lines = [l for l in b.read_text().splitlines(True)
         if not (l.strip().startswith(f'"{pre}') and l.strip()[len(pre) + 1:].startswith(mine))]
b.write_text("".join(lines))
print("remaining baseline:", sum(1 for l in lines if l.strip().startswith(f'"{pre}')))
