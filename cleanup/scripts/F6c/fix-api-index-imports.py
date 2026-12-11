# Inside an api/ folder, a sibling must not import "./index.ts" (a cycle through the barrel):
# point each name at the sibling file that declares it.
import re, sys, pathlib
root = pathlib.Path(sys.argv[1])
for d in root.rglob("api"):
    if not d.is_dir(): continue
    files = [f for f in d.glob("*.ts") if f.name != "index.ts" and not f.name.endswith(".test.ts")]
    decl = {}
    for f in files:
        for m in re.finditer(r"^export\s+(?:declare\s+)?(?:async\s+)?(?:const|let|function|type|interface|class|enum)\s+([A-Za-z_$][\w$]*)", f.read_text(), re.M):
            decl[m.group(1)] = f.name
    for f in files:
        t = f.read_text()
        def fix(m):
            kw, tk, inner = m.group(1), m.group(2) or "", m.group(3)
            groups = {}
            for it in [x.strip() for x in inner.split(",") if x.strip()]:
                name = re.sub(r"^type\s+", "", it).split(" as ")[0]
                groups.setdefault(decl.get(name, "index.ts"), []).append(it)
            return ";\n".join(
                f'{kw}{tk} {{ {", ".join(v)} }} from "./{k}"' for k, v in groups.items() if k != f.name)
        nt = re.sub(r'(import)(\s+type)?\s*\{([^}]*)\}\s*from\s*"\./index\.ts"', fix, t)
        if nt != t: f.write_text(nt)
