# `import { type A, type B } from "x"` keeps a side-effect import under verbatimModuleSyntax, which
# can close an import cycle at run time. Rewrite an import whose specifiers are all types as
# `import type { A, B } from "x"`. Usage: fix-type-imports.py <files...>
import re, sys
pat = re.compile(r'import\s*\{([^}]*)\}\s*from\s*("[^"]+");')
for f in sys.argv[1:]:
    t = open(f).read()
    def fix(m):
        items = [x.strip() for x in m.group(1).split(",") if x.strip()]
        if items and all(x.startswith("type ") for x in items):
            return "import type { %s } from %s;" % (", ".join(x[5:] for x in items), m.group(2))
        return m.group(0)
    n = pat.sub(fix, t)
    if n != t:
        open(f, "w").write(n)
        print("fixed", f)
