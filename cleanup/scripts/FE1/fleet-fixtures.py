"""FE1: move fleet fixtures to test support and repoint importers. Run from the repo root."""
import re, subprocess, pathlib
root = pathlib.Path("frontend/apps/console/src")
subprocess.check_call(["git", "mv", str(root/"features/fleet/fixtures.ts"), str(root/"features/fleet/fixtures.test-support.ts")])
idx = root/"features/fleet/index.ts"
s = idx.read_text()
s = s.replace('/** Typed test builders for fleet snapshots (used by other features\' tests). */\nexport { fleetOf, spacecraftRow } from "./fixtures.ts";\n', '')
idx.write_text(s)
for f in root.rglob("*.test.ts"):
    t = f.read_text(); o = t
    t = t.replace('@/features/fleet/fixtures.ts', '@/features/fleet/fixtures.test-support.ts')
    if f.parent.name == "fleet" and f.parent.parent.name == "features":
        t = t.replace('"./fixtures.ts"', '"./fixtures.test-support.ts"')
    # `import { spacecraftRow, ... } from "@/features/fleet/index.ts"`
    def fix(m):
        names = [n.strip() for n in m.group(1).split(",") if n.strip()]
        fx = [n for n in names if n in ("fleetOf", "spacecraftRow")]
        rest = [n for n in names if n not in fx]
        if not fx: return m.group(0)
        out = f'import {{ {", ".join(fx)} }} from "@/features/fleet/fixtures.test-support.ts";'
        if rest: out += f'\nimport {{ {", ".join(rest)} }} from "@/features/fleet/index.ts";'
        return out
    t = re.sub(r'import \{([^}]*)\} from "@/features/fleet/index\.ts";', fix, t)
    if t != o: f.write_text(t)
