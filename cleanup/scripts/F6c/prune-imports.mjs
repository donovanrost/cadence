// Remove import specifiers nothing in the file uses (the codemod over-approximates by name).
// Usage: node prune-imports.mjs <files...>   (only .ts files; .vue is left to the type checker)
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
const root = path.resolve(new URL("../../..", import.meta.url).pathname);
const ts = createRequire(path.join(root, "frontend/package.json"))("typescript");

function usedNames(sf) {
  const used = new Set();
  const visit = (n) => {
    if (ts.isImportDeclaration(n)) return;
    if (ts.isExportDeclaration(n) && n.moduleSpecifier) return;
    if (ts.isIdentifier(n)) {
      const p = n.parent;
      const prop =
        (ts.isPropertyAccessExpression(p) && p.name === n) ||
        (ts.isPropertyAssignment(p) && p.name === n) ||
        (ts.isPropertySignature(p) && p.name === n) ||
        (ts.isQualifiedName(p) && p.right === n);
      if (!prop) used.add(n.text);
    }
    ts.forEachChild(n, visit);
  };
  visit(sf);
  return used;
}

for (const f of process.argv.slice(2)) {
  if (!f.endsWith(".ts") || !fs.existsSync(f)) continue;
  const text = fs.readFileSync(f, "utf8");
  const sf = ts.createSourceFile(f, text, ts.ScriptTarget.Latest, true);
  const used = usedNames(sf);
  const edits = [];
  for (const st of sf.statements) {
    if (!ts.isImportDeclaration(st) || !st.importClause) continue;
    const c = st.importClause;
    const nb = c.namedBindings;
    const keepDef = c.name && used.has(c.name.text);
    let keep = [];
    let total = 0;
    let nsUsed = false;
    if (nb && ts.isNamedImports(nb)) {
      total = nb.elements.length;
      keep = nb.elements.filter((e) => used.has(e.name.text));
    } else if (nb && ts.isNamespaceImport(nb)) nsUsed = used.has(nb.name.text);
    if (!keepDef && !keep.length && !nsUsed) edits.push({ s: st.getFullStart(), e: st.end, t: "" });
    else if (nb && ts.isNamedImports(nb) && keep.length !== total)
      edits.push({
        s: nb.getStart(),
        e: nb.end,
        t: keep.length ? `{ ${keep.map((e) => e.getText()).join(", ")} }` : "",
      });
  }
  if (!edits.length) continue;
  let out = text;
  for (const e of edits.sort((a, b) => b.s - a.s)) out = out.slice(0, e.s) + e.t + out.slice(e.e);
  fs.writeFileSync(f, out);
  console.log("pruned", path.relative(root, f));
}
