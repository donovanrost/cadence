// Remove the unused imports tsc reports (TS6133 / TS6196 on a specifier, TS6192 on a whole import).
// Usage: node tools/typecheck-workspace.mjs 2>&1 | node cleanup/scripts/F6c/fix-unused.mjs
import fs from "node:fs";
import path from "node:path";
const root = path.resolve(new URL("../../..", import.meta.url).pathname, "frontend");
const input = fs.readFileSync(0, "utf8").split("\n");
const byFile = new Map();
for (const l of input) {
  const m = l.match(/^(\S+)\((\d+),(\d+)\): error TS(6133|6196|6192): (?:'([^']+)')?/);
  if (!m) continue;
  if (!byFile.has(m[1])) byFile.set(m[1], []);
  byFile.get(m[1]).push({ line: +m[2], col: +m[3], code: m[4], name: m[5] });
}
for (const [rel, errs] of byFile) {
  const f = path.join(root, rel);
  let text = fs.readFileSync(f, "utf8");
  const lineStart = [0];
  for (let i = 0; i < text.length; i++) if (text[i] === "\n") lineStart.push(i + 1);
  const re = /import\b[^;]*?\bfrom\s*["'][^"']+["'];?[ \t]*\n?/g;
  const imports = [...text.matchAll(re)].map((m) => ({ s: m.index, e: m.index + m[0].length, t: m[0] }));
  const edits = new Map();
  for (const e of errs) {
    const off = lineStart[e.line - 1] + e.col - 1;
    const imp = imports.find((i) => off >= i.s && off < i.e);
    if (!imp) { console.log("skip (not an import)", rel, e); continue; }
    const cur = edits.get(imp.s) ?? { imp, drop: new Set(), all: false };
    if (e.code === "6192") cur.all = true;
    else cur.drop.add(e.name);
    edits.set(imp.s, cur);
  }
  for (const { imp, drop, all } of [...edits.values()].sort((a, b) => b.imp.s - a.imp.s)) {
    let repl = "";
    if (!all) {
      const m = imp.t.match(/^import(\s+type)?\s*\{([^}]*)\}\s*from\s*(["'][^"']+["']);?/);
      if (!m) { console.log("skip (shape)", rel, imp.t); continue; }
      const keep = m[2].split(",").map((x) => x.trim()).filter(Boolean)
        .filter((x) => !drop.has(x.replace(/^type\s+/, "").split(/\s+as\s+/).pop()));
      if (keep.length) repl = `import${m[1] ?? ""} { ${keep.join(", ")} } from ${m[3]};\n`;
    }
    text = text.slice(0, imp.s) + repl + text.slice(imp.e);
  }
  fs.writeFileSync(f, text);
  console.log("fixed", rel);
}
