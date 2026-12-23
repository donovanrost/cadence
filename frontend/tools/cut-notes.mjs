// QA-2416 (R133): a list read with `cut` keeps the count of what it left out (`omittedOf`), and a
// screen must say so ("first N of M"); otherwise the thinned list reads as the whole. This check
// fails for a `cut` whose key no view of its feature reads the omitted count of.
//
// What counts as "read": a non-test source file (the reader's own included) that names the list by
// property (`.key`) and also calls a count consumer (`omittedOf`, `withOmitted`, `joinCut`,
// `cutTotal`, `firstOfText`, or draws `<OmittedNote`). That is a floor, not a proof: the file may
// read another list's count; the component tests are the proof, this check catches a list nobody reads. A cut whose count is deliberately not drawn says
// why on its line or the two above: `// omitted: <where the whole count comes from> (<path:line>)`.
//
// Usage: node tools/cut-notes.mjs   (exit 1 and a list when a cut list has no reader of its count)
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const src = join(root, "apps/console/src");
const CONSUMER =
  /\b(omittedOf|withOmitted|joinCut|cutTotal|cutSuffix|firstOfText)\b|<OmittedNote\b/;
const EXEMPT = /\/\/\s*omitted:\s*\S.{4,}/;

/** @param {string} dir @param {string[]} [out] @returns {string[]} */
function sources(dir, out = []) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) sources(path, out);
    else if (/\.(ts|vue)$/.test(entry.name) && !/\.(test|cap\.test|d)\.ts$/.test(entry.name))
      out.push(path);
  }
  return out;
}

/** @param {string} path */
function textOf(path) {
  const text = readFileSync(path, "utf8");
  return text;
}

/** @param {string} path */
function scriptOf(path) {
  const text = textOf(path);
  if (!path.endsWith(".vue")) return text;
  const m = text.match(/<script[^>]*>([\s\S]*?)<\/script>/);
  return m ? (m[1] ?? "") : "";
}

/**
 * The `cut` calls in one source text, with the key each is read under.
 * @param {string} text @param {string} file
 * @returns {{ file: string; line: number; key: string; exempt: boolean }[]}
 */
export function cutSites(text, file = "source.ts") {
  const lines = text.split("\n");
  const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true);
  /** @type {{ file: string; line: number; key: string; exempt: boolean }[]} */
  const sites = [];
  /** @param {ts.Node} node */
  const keyOf = (node) => {
    for (let n = node.parent; n; n = n.parent) {
      if (ts.isPropertyAssignment(n) || ts.isShorthandPropertyAssignment(n)) {
        const name = n.name;
        if (ts.isIdentifier(name) || ts.isStringLiteral(name)) return name.text;
      }
    }
    return "";
  };
  /** @param {ts.Node} node */
  const visit = (node) => {
    if (ts.isCallExpression(node)) {
      const callee = node.expression;
      const name = ts.isIdentifier(callee)
        ? callee.text
        : ts.isPropertyAccessExpression(callee)
          ? callee.name.text
          : "";
      if (name === "cut" && node.arguments.length >= 2) {
        const line = sf.getLineAndCharacterOfPosition(node.getStart(sf)).line;
        const window = lines.slice(Math.max(0, line - 2), line + 1).join("\n");
        sites.push({ file, line: line + 1, key: keyOf(node), exempt: EXEMPT.test(window) });
      }
    }
    ts.forEachChild(node, visit);
  };
  visit(sf);
  return sites;
}

/** True when a view file reads the list by property (`.key`) and also reads an omitted count. */
const readsCount = (/** @type {string} */ text, /** @type {string} */ key) =>
  CONSUMER.test(text) && new RegExp(`[.?]${key}\\b`).test(text);

/**
 * Every `cut` in the console whose omitted count no view reads: no source file other than the
 * reader's own names the list (`.key`) and also reads an omitted count.
 * @returns {{ file: string; line: number; key: string }[]}
 */
export function unreadCuts() {
  const files = sources(src)
    .filter((p) => !p.endsWith("api/decode.ts"))
    .map((p) => ({ rel: relative(src, p), script: scriptOf(p), full: textOf(p) }));
  /** @type {{ file: string; line: number; key: string }[]} */
  const hits = [];
  for (const f of files) {
    for (const site of cutSites(f.script, f.rel)) {
      if (site.exempt) continue;
      const read = files.some((g) => readsCount(g.full, site.key));
      if (!read) hits.push({ file: f.rel, line: site.line, key: site.key });
    }
  }
  return hits;
}

/**
 * Cut lists whose count no view reads yet, each registered under the finding that tracks it
 * (docs/qa/AUDIT.md, QA-13301). Strict: an entry that is read now, or no longer cut, fails until
 * it is removed, so the list only shrinks. Key: `<file>::<key>`.
 */
export const KNOWN = {};

/**
 * What the check reports: cut lists nobody reads that are not registered, and registered ones
 * that are read now (or gone), which must leave the list.
 * @returns {{ unregistered: { file: string; line: number; key: string }[]; stale: string[] }}
 */
export function cutNoteProblems() {
  const unread = unreadCuts();
  const seen = new Set(unread.map((h) => `${h.file}::${h.key}`));
  return {
    unregistered: unread.filter((h) => !Object.hasOwn(KNOWN, `${h.file}::${h.key}`)),
    stale: Object.keys(KNOWN).filter((k) => !seen.has(k)),
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { unregistered, stale } = cutNoteProblems();
  for (const h of unregistered)
    console.error(`${h.file}:${h.line} cut list "${h.key}": no view reads its omitted count`);
  for (const k of stale) console.error(`${k} is registered but its count is read now: remove it`);
  process.exit(unregistered.length + stale.length === 0 ? 0 : 1);
}
