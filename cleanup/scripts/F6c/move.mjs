// F6c codemod: move endpoint functions (and what they need) from one console file into another,
// and re-route every importer. Usage: node cleanup/scripts/F6c/move.mjs <spec.json>
// spec: [{ "from": "features/x/a.ts", "to": "features/x/api.ts", "names": ["extra"], "all": false }]
// Paths are relative to frontend/apps/console/src. Default selection: every top-level statement
// that calls request/requestPage/requestPageMeta/requestWithMeta, plus what they depend on in the
// same file. "all" moves every statement. "names" adds names (and their dependencies).
// Also: { "rename": { "from": "features/x/api.ts", "to": "features/x/api/y.ts" } } moves a whole
// file and rewrites every importer path (used when a feature's api.ts becomes an api/ folder).
import fs from "node:fs";
import path from "node:path";
import { createRequire } from "node:module";
import { execFileSync } from "node:child_process";

const root = path.resolve(new URL("../../..", import.meta.url).pathname);
const src = path.join(root, "frontend/apps/console/src");
const require = createRequire(path.join(root, "frontend/package.json"));
const ts = require("typescript");

const REQ = new Set(["request", "requestPage", "requestPageMeta", "requestWithMeta"]);

function walk(dir, out = []) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walk(p, out);
    else if (/\.(ts|vue|mjs)$/.test(e.name)) out.push(p);
  }
  return out;
}

function resolveSpec(spec, fromFile) {
  let base;
  if (spec.startsWith("@/")) base = path.join(src, spec.slice(2));
  else if (spec.startsWith(".")) base = path.resolve(path.dirname(fromFile), spec);
  else return null;
  for (const c of [base, base + ".ts", path.join(base, "index.ts")]) {
    if (fs.existsSync(c) && fs.statSync(c).isFile()) return c;
  }
  return base;
}

function specFor(importerFile, targetFile, like) {
  if (like.startsWith("@/")) return "@/" + path.relative(src, targetFile);
  let r = path.relative(path.dirname(importerFile), targetFile);
  if (!r.startsWith(".")) r = "./" + r;
  return r;
}

const STMT_RE = /(import|export)(\s+type)?\s*\{([^}]*)\}\s*from\s*(["'])([^"']+)\4/g;
function parseItems(s) {
  return s
    .split(",")
    .map((x) => x.trim())
    .filter(Boolean)
    .map((raw) => {
      const type = /^type\s+/.test(raw);
      const body = raw.replace(/^type\s+/, "");
      const [name, alias] = body.split(/\s+as\s+/);
      return { raw, type, name, alias };
    });
}

function rewriteImporters(files, mapName) {
  // mapName(importerFile, resolvedAbs, itemName) -> targetAbs | null
  for (const f of files) {
    let text = fs.readFileSync(f, "utf8");
    let changed = false;
    text = text.replace(STMT_RE, (whole, kw, typeKw, inner, q, spec) => {
      const abs = resolveSpec(spec, f);
      if (!abs) return whole;
      const items = parseItems(inner);
      const groups = new Map(); // targetAbs|"" -> items
      for (const it of items) {
        const t = mapName(f, abs, it.name) ?? abs;
        if (!groups.has(t)) groups.set(t, []);
        groups.get(t).push(it);
      }
      if (groups.size === 1 && groups.has(abs)) return whole;
      changed = true;
      const parts = [];
      for (const [t, its] of groups) {
        if (t === f) continue; // importing from itself: now local
        const newSpec = t === abs ? spec : specFor(f, t, spec);
        parts.push(
          `${kw}${typeKw ?? ""} { ${its.map((i) => i.raw).join(", ")} } from ${q}${newSpec}${q}`,
        );
      }
      return parts.join(";\n");
    });
    if (changed) fs.writeFileSync(f, text);
  }
}

function topLevel(sf) {
  const stmts = [];
  for (const st of sf.statements) {
    if (ts.isImportDeclaration(st)) continue;
    let names = [];
    if (ts.isFunctionDeclaration(st) || ts.isClassDeclaration(st) || ts.isInterfaceDeclaration(st) ||
        ts.isTypeAliasDeclaration(st) || ts.isEnumDeclaration(st)) {
      if (st.name) names = [st.name.text];
    } else if (ts.isVariableStatement(st)) {
      const bind = (n) => {
        if (ts.isIdentifier(n)) names.push(n.text);
        else if (ts.isObjectBindingPattern(n) || ts.isArrayBindingPattern(n))
          n.elements.forEach((e) => ts.isBindingElement(e) && bind(e.name));
      };
      for (const d of st.declarationList.declarations) bind(d.name);
    }
    let dup = null;
    if (ts.isVariableStatement(st) && st.declarationList.declarations.length === 1) {
      const d = st.declarationList.declarations[0];
      if (ts.isObjectBindingPattern(d.name) && d.initializer && ts.isIdentifier(d.initializer) &&
          d.name.elements.every((e) => ts.isIdentifier(e.name) && !e.propertyName && !e.initializer))
        dup = { init: d.initializer.text, kw: st.declarationList.flags & ts.NodeFlags.Const ? "const" : "let" };
    }
    stmts.push({ node: st, names, dup });
  }
  return stmts;
}

function isPropName(n) {
  const p = n.parent;
  if (!p) return false;
  if ((ts.isPropertyAssignment(p) || ts.isPropertySignature(p) || ts.isMethodSignature(p) ||
       ts.isPropertyDeclaration(p) || ts.isMethodDeclaration(p) || ts.isEnumMember(p)) && p.name === n) return true;
  if (ts.isPropertyAccessExpression(p) && p.name === n) return true;
  if (ts.isQualifiedName(p) && p.right === n) return true;
  if (ts.isBindingElement(p) && p.propertyName === n) return true;
  return false;
}

function idents(node, out = new Set()) {
  if (ts.isExportDeclaration(node) && node.moduleSpecifier) return out;
  if (ts.isIdentifier(node) && !isPropName(node)) out.add(node.text);
  ts.forEachChild(node, (c) => {
    idents(c, out);
  });
  return out;
}

function callsRequest(node) {
  let hit = false;
  const visit = (n) => {
    if (hit) return;
    if (ts.isCallExpression(n) && ts.isIdentifier(n.expression) && REQ.has(n.expression.text)) hit = true;
    else ts.forEachChild(n, visit);
  };
  visit(node);
  return hit;
}

function importsOf(sf) {
  // local name -> { module, imported, type, stmtType }
  const m = new Map();
  for (const st of sf.statements) {
    if (!ts.isImportDeclaration(st) || !st.importClause) continue;
    const mod = st.moduleSpecifier.text;
    const c = st.importClause;
    const stType = c.isTypeOnly;
    if (c.name) m.set(c.name.text, { module: mod, def: true, type: stType });
    if (c.namedBindings && ts.isNamedImports(c.namedBindings)) {
      for (const el of c.namedBindings.elements) {
        m.set(el.name.text, {
          module: mod,
          imported: (el.propertyName ?? el.name).text,
          local: el.name.text,
          type: stType || el.isTypeOnly,
        });
      }
    } else if (c.namedBindings && ts.isNamespaceImport(c.namedBindings)) {
      m.set(c.namedBindings.name.text, { module: mod, ns: true, type: stType });
    }
  }
  return m;
}

function addImports(targetText, targetFile, needs) {
  // needs: [{ absModule, like, imported, local, type, def?, ns? }]
  const sf = ts.createSourceFile(targetFile, targetText, ts.ScriptTarget.Latest, true);
  const existing = [];
  for (const st of sf.statements) {
    if (!ts.isImportDeclaration(st) || !st.importClause) continue;
    existing.push(st);
  }
  const have = importsOf(sf);
  let text = targetText;
  const adds = []; // text edits
  const fresh = new Map(); // spec -> items
  for (const n of needs) {
    if (have.has(n.local) || n.absModule === targetFile) continue;
    have.set(n.local, true);
    const spec = n.bare ? n.absModule : specFor(targetFile, n.absModule, n.like);
    const item = n.def || n.ns ? null : (n.imported === n.local ? n.local : `${n.imported} as ${n.local}`);
    const entry = n.def ? `${n.local}` : n.ns ? `* as ${n.local}` : (n.type ? `type ${item}` : item);
    // find existing named import from same module
    const ex = existing.find(
      (st) => (resolveSpec(st.moduleSpecifier.text, targetFile) ?? st.moduleSpecifier.text) === n.absModule &&
        st.importClause.namedBindings && ts.isNamedImports(st.importClause.namedBindings) &&
        !n.def && !n.ns && (!st.importClause.isTypeOnly || n.type),
    );
    if (ex) {
      const nb = ex.importClause.namedBindings;
      const e = ex.importClause.isTypeOnly ? item : entry;
      adds.push({ pos: nb.elements.length ? nb.elements[nb.elements.length - 1].end : nb.elements.end, text: (nb.elements.length ? ", " : "") + e });
    } else {
      if (!fresh.has(spec)) fresh.set(spec, []);
      fresh.get(spec).push(n.def || n.ns ? entry : entry);
    }
  }
  adds.sort((a, b) => b.pos - a.pos);
  for (const a of adds) text = text.slice(0, a.pos) + a.text + text.slice(a.pos);
  if (fresh.size) {
    const sf2 = ts.createSourceFile(targetFile, text, ts.ScriptTarget.Latest, true);
    let last = 0;
    for (const st of sf2.statements) if (ts.isImportDeclaration(st)) last = st.end;
    const lines = [...fresh].map(([spec, items]) => {
      const named = items.filter((i) => !i.startsWith("*") && !/^[A-Za-z_$][\w$]*$/.test(i) || true);
      return `import { ${named.join(", ")} } from "${spec}";`;
    });
    const ins = (last ? "\n" : "") + lines.join("\n") + (last ? "" : "\n");
    text = text.slice(0, last) + ins + text.slice(last);
  }
  return text;
}

function apiIndexFor(toFile, importer) {
  const dir = path.dirname(toFile);
  if (path.basename(dir) !== "api" || path.basename(toFile) === "index.ts") return toFile;
  const inside = path.dirname(importer) === dir || importer.startsWith(dir + path.sep);
  return inside ? toFile : path.join(dir, "index.ts");
}

function move({ from, to, names = [], all = false, only = false, keep = [], renameNames: rename = {}, dedupe = [] }) {
  const fromFile = path.join(src, from);
  const toFile = path.join(src, to);
  const text = fs.readFileSync(fromFile, "utf8");
  const sf = ts.createSourceFile(fromFile, text, ts.ScriptTarget.Latest, true);
  const stmts = topLevel(sf);
  const byName = new Map();
  stmts.forEach((s, i) => s.names.forEach((n) => byName.set(n, i)));
  const sel = new Set();
  const add = (i) => {
    if (sel.has(i)) return;
    sel.add(i);
    for (const id of idents(stmts[i].node)) {
      const j = byName.get(id);
      if (j !== undefined && !keep.includes(id) && !stmts[j].dup) add(j);
    }
  };
  stmts.forEach((s, i) => {
    if (s.dup) return;
    if (all || (!only && callsRequest(s.node))) add(i);
  });
  for (const n of names) {
    if (!byName.has(n)) throw new Error(`${from}: no top-level ${n}`);
    add(byName.get(n));
  }
  if (sel.size === 0) throw new Error(`${from}: nothing to move`);
  const imports = importsOf(sf);
  if (process.env.DRY) {
    const lines = [...sel].reduce((n, i) => n + stmts[i].node.getText().split("\n").length, 0);
    console.log(`DRY ${from} -> ${to}: ${lines} lines of ${text.split("\n").length}: ${[...sel].flatMap((i) => stmts[i].names).join(", ")}`);
    return;
  }
  const isDedupe = (i) => stmts[i].names.length > 0 && stmts[i].names.every((n) => dedupe.includes(n));
  const movedNames = new Set();
  [...sel].filter((i) => !isDedupe(i)).forEach((i) => stmts[i].names.forEach((n) => movedNames.add(n)));

  // remaining code
  const remaining = stmts.filter((s, i) => !sel.has(i) && !s.dup);
  const remIds = new Set();
  remaining.forEach((s) => idents(s.node, remIds));
  const usedByRemaining = [...movedNames].filter((n) => remIds.has(n));

  // moved text
  const ordered = [...sel].sort((a, b) => a - b);
  const movedIds = new Set();
  const chunks = ordered.filter((i) => !isDedupe(i)).map((i) => {
    const st = stmts[i].node;
    idents(st, movedIds);
    let t = text.slice(st.getFullStart(), st.end).replace(/^\s*\n/, "").replace(/^\n+/, "");
    const exported = (ts.getCombinedModifierFlags?.(st) ?? 0) & ts.ModifierFlags.Export ||
      (st.modifiers ?? []).some((m) => m.kind === ts.SyntaxKind.ExportKeyword);
    if (!exported && stmts[i].names.some((n) => usedByRemaining.includes(n))) {
      // insert `export ` before the declaration keyword (after leading comments)
      const startOff = st.getStart() - st.getFullStart();
      const lead = text.slice(st.getFullStart(), st.getStart()).replace(/^\n+/, "");
      t = lead + "export " + text.slice(st.getStart(), st.end);
      void startOff;
    }
    return t;
  });

  // destructures of an imported object (`const { a, b } = decoders;`) are copied, trimmed to use
  const dupChunks = [];
  stmts.forEach((s) => {
    if (!s.dup) return;
    const used = s.names.filter((n) => movedIds.has(n));
    if (!used.length) return;
    movedIds.add(s.dup.init);
    dupChunks.push(`${s.dup.kw} { ${used.join(", ")} } = ${s.dup.init};`);
  });
  chunks.unshift(...dupChunks);
  for (const [oldName, newName] of Object.entries(rename)) {
    if (usedByRemaining.includes(oldName)) throw new Error(`${from}: ${oldName} is used by code that stays; cannot rename`);
    const re = new RegExp(`(?<![.\\w$])${oldName}\\b(?!\\s*:)`, "g");
    chunks.forEach((c, i) => (chunks[i] = c.replace(re, newName)));
    movedNames.delete(oldName);
  }

  // target
  let tgt = fs.existsSync(toFile) ? fs.readFileSync(toFile, "utf8") : "";
  if (tgt) {
    const tsf = ts.createSourceFile(toFile, tgt, ts.ScriptTarget.Latest, true);
    const tnames = new Set(topLevel(tsf).flatMap((s) => s.names));
    for (const n of movedNames) if (tnames.has(n) && !(n in rename)) throw new Error(`${to}: already declares ${n} (moving from ${from})`);
  }
  const needs = [];
  for (const id of movedIds) {
    const imp = imports.get(id);
    if (!imp || movedNames.has(id)) continue;
    const abs = resolveSpec(imp.module, fromFile);
    if (!abs) { needs.push({ absModule: imp.module, like: imp.module, bare: true, imported: imp.imported, local: id, type: imp.type, def: imp.def, ns: imp.ns }); continue; }
    needs.push({ absModule: abs, like: imp.module, imported: imp.imported, local: id, type: imp.type, def: imp.def, ns: imp.ns });
  }
  const keptUsed = keep.filter((n) => movedIds.has(n) && byName.has(n) && !movedNames.has(n));
  for (const n of keptUsed) {
    const st = stmts[byName.get(n)].node;
    const type = ts.isTypeAliasDeclaration(st) || ts.isInterfaceDeclaration(st);
    needs.push({ absModule: fromFile, like: "./", imported: n, local: n, type });
  }
  // external (bare) modules: keep spec as is
  const bare = needs.filter((n) => n.raw);
  const rel = needs.filter((n) => !n.raw);
  let body = tgt;
  if (rel.length || bare.length) {
    // bare modules: treat as absModule = spec string; handled by custom path
    body = addImports(tgt || "", toFile, needs);
  }
  const sep = body && !body.endsWith("\n") ? "\n" : "";
  body = body + sep + (body.trim() ? "\n" : "") + chunks.join("\n\n") + "\n";
  fs.mkdirSync(path.dirname(toFile), { recursive: true });
  fs.writeFileSync(toFile, body);

  // source
  let rest = "";
  let out = text;
  // remove moved statements from the end backwards
  for (const i of [...ordered].reverse()) {
    const st = stmts[i].node;
    out = out.slice(0, st.getFullStart()) + out.slice(st.end);
  }
  const sf2 = ts.createSourceFile(fromFile, out, ts.ScriptTarget.Latest, true);
  const remainingStmts = topLevel(sf2);
  if (remainingStmts.filter((s) => !s.dup).length === 0) {
    fs.unlinkSync(fromFile);
    rest = null;
  } else {
    // kept declarations the moved code now imports must be exported
    const exportAt = [];
    for (const n of keptUsed) {
      const st = remainingStmts.find((r) => r.names.includes(n)).node;
      if (!(st.modifiers ?? []).some((m) => m.kind === ts.SyntaxKind.ExportKeyword)) exportAt.push(st.getStart());
    }
    for (const pos of [...new Set(exportAt)].sort((a, b) => b - a)) out = out.slice(0, pos) + "export " + out.slice(pos);
    let sfx = ts.createSourceFile(fromFile, out, ts.ScriptTarget.Latest, true);
    let remainingStmts2 = topLevel(sfx);
    const ids0 = new Set();
    remainingStmts2.filter((s) => !s.dup).forEach((s) => idents(s.node, ids0));
    const dupEdits = [];
    for (const s of remainingStmts2) {
      if (!s.dup) continue;
      const used = s.names.filter((n) => ids0.has(n));
      if (used.length === s.names.length) continue;
      dupEdits.push({ s: s.node.getFullStart(), e: s.node.end,
        t: used.length ? `\n${s.dup.kw} { ${used.join(", ")} } = ${s.dup.init};` : "" });
    }
    dupEdits.sort((a, b) => b.s - a.s);
    for (const e of dupEdits) out = out.slice(0, e.s) + e.t + out.slice(e.e);
    sfx = ts.createSourceFile(fromFile, out, ts.ScriptTarget.Latest, true);
    remainingStmts2 = topLevel(sfx);
    const ids = new Set();
    remainingStmts2.forEach((s) => idents(s.node, ids));
    // drop unused import specifiers
    let edited = out;
    const sf3 = ts.createSourceFile(fromFile, edited, ts.ScriptTarget.Latest, true);
    const edits = [];
    for (const st of sf3.statements) {
      if (!ts.isImportDeclaration(st) || !st.importClause) continue;
      const c = st.importClause;
      const keepDef = c.name && ids.has(c.name.text);
      let keepNamed = [];
      let ns = null;
      if (c.namedBindings && ts.isNamedImports(c.namedBindings))
        keepNamed = c.namedBindings.elements.filter((e) => ids.has(e.name.text));
      else if (c.namedBindings && ts.isNamespaceImport(c.namedBindings) && ids.has(c.namedBindings.name.text)) ns = c.namedBindings;
      const total = c.namedBindings && ts.isNamedImports(c.namedBindings) ? c.namedBindings.elements.length : 0;
      if (!keepDef && keepNamed.length === 0 && !ns) {
        edits.push({ s: st.getFullStart(), e: st.end, t: "" });
      } else if (keepNamed.length !== total) {
        const nb = c.namedBindings;
        edits.push({
          s: nb.getStart(), e: nb.end,
          t: keepNamed.length ? `{ ${keepNamed.map((e) => e.getText()).join(", ")} }` : "",
        });
        if (!keepNamed.length && c.name) {
          // `import X, {}`: strip the comma
          edits.push({ s: c.name.end, e: nb.getStart(), t: " " });
        }
      }
    }
    edits.sort((a, b) => b.s - a.s);
    for (const e of edits) edited = edited.slice(0, e.s) + e.t + edited.slice(e.e);
    // import moved names that remaining code still uses
    const need = usedByRemaining.filter((n) => remIds.has(n));
    if (need.length) {
      const sf4 = ts.createSourceFile(fromFile, edited, ts.ScriptTarget.Latest, true);
      let last = 0;
      for (const st of sf4.statements) if (ts.isImportDeclaration(st)) last = st.end;
      const isType = (n) => stmts.some((s) => s.names.includes(n) && (ts.isTypeAliasDeclaration(s.node) || ts.isInterfaceDeclaration(s.node)));
      const line = `import { ${need.map((n) => (isType(n) ? `type ${n}` : n)).join(", ")} } from "${specFor(fromFile, apiIndexFor(toFile, fromFile), "./")}";`;
      edited = edited.slice(0, last) + (last ? "\n" : "") + line + (last ? "" : "\n") + edited.slice(last);
    }
    fs.writeFileSync(fromFile, edited.replace(/^\n+/, ""));
  }

  // importers
  const files = walk(src);
  const fromAbs = fromFile;
  rewriteImporters(files, (importer, abs, name) => {
    const idx = path.basename(path.dirname(fromAbs)) === "api" ? path.join(path.dirname(fromAbs), "index.ts") : null;
    if (abs !== fromAbs && abs !== idx) return null;
    if (importer === fromFile) return null;
    if (!movedNames.has(name)) return null;
    return apiIndexFor(toFile, importer);
  });
  console.log(`moved ${movedNames.size} (${[...movedNames].join(", ")}) ${from} -> ${to}${rest === null ? " [source deleted]" : ""}`);
}

function renameFile({ from, to, asIndex }) {
  const a = path.join(src, from);
  const b = path.join(src, to);
  fs.mkdirSync(path.dirname(b), { recursive: true });
  execFileSync("git", ["mv", a, b], { cwd: root });
  // importers: any name imported from `a` now comes from `b`; `a` itself no longer resolves, so
  // resolveSpec returns the base path with .ts appended.
  const files = walk(src);
  for (const f of files) {
    let text = fs.readFileSync(f, "utf8");
    const nt = text.replace(STMT_RE, (whole, kw, tk, inner, q, spec) => {
      const abs = resolveSpec(spec, f);
      if (abs !== a) return whole;
      const dest = asIndex && !(f.startsWith(path.dirname(b) + path.sep)) ? path.join(path.dirname(b), "index.ts") : b;
      return `${kw}${tk ?? ""} { ${inner.trim()} } from ${q}${specFor(f, dest, spec)}${q}`;
    });
    // import("...") and vi.mock("...")
    const nt2 = nt.replace(/(import|vi\.mock)\((["'])([^"']+)\2/g, (whole, kw, q, spec) => {
      const abs = resolveSpec(spec, f);
      const dest = asIndex && !(f.startsWith(path.dirname(b) + path.sep)) ? path.join(path.dirname(b), "index.ts") : b;
      return abs === a ? `${kw}(${q}${specFor(f, dest, spec)}${q}` : whole;
    });
    if (nt2 !== text) fs.writeFileSync(f, nt2);
  }
  // fix relative imports inside the moved file
  let t = fs.readFileSync(b, "utf8");
  t = t.replace(STMT_RE, (whole, kw, tk, inner, q, spec) => {
    if (!spec.startsWith(".")) return whole;
    const abs = resolveSpec(spec, a);
    return `${kw}${tk ?? ""} {${inner}} from ${q}${specFor(b, abs, spec)}${q}`;
  });
  fs.writeFileSync(b, t);
  console.log(`renamed ${from} -> ${to}`);
}

function writeIndex(dir) {
  const d = path.join(src, dir);
  const files = fs.readdirSync(d).filter((f) => f.endsWith(".ts") && f !== "index.ts" && !f.endsWith(".test.ts")).sort();
  fs.writeFileSync(path.join(d, "index.ts"), files.map((f) => `export * from "./${f}";\n`).join(""));
  console.log(`index ${dir}: ${files.join(", ")}`);
}

const spec = JSON.parse(fs.readFileSync(process.argv[2], "utf8"));
for (const step of spec) {
  if (step.index) writeIndex(step.index);
  else if (step.rename) renameFile(step.rename);
  else move(step);
}
