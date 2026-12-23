// QA-2416 (R127): a strict `array(reader, max)` throws when the server sends more than `max`, and
// the screen then reads "The server sent data this console does not understand". A strict cap is
// only safe when something bounds the list, so every one names its bound:
//
//   // bound: the page limit, at most 200 (apps/cadence_web/.../controller.ex:42)
//   rows: d.array(row, 200),
//
// A list that grows with the fleet or with history is read with `cut` / `capped` / `perItem`
// instead, which degrade past their cap. A call with no explicit cap (default 10 000) or with a
// literal cap above 20 needs the comment on one of the two lines above the call (or on its line).
// Small literal caps (20 or fewer) are fixed vocabularies and tuples and need none.
//
// Usage: node tools/strict-caps.mjs   (exit 1 and a list when a cap has no bound comment)
import { readdirSync, readFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import ts from "typescript";

const root = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const BOUND = /\/\/\s*bound:\s*\S.{4,}/;
const SMALL = 20;

/**
 * Strict caps in one source text that carry no bound comment.
 * @param {string} text
 * @param {string} file
 * @returns {{ file: string; line: number; cap: string }[]}
 */
export function unboundedCaps(text, file = "source.ts") {
  const lines = text.split("\n");
  const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true);
  /** @type {{ file: string; line: number; cap: string }[]} */
  const hits = [];
  /** @param {ts.Node} node */
  const visit = (node) => {
    if (ts.isCallExpression(node)) {
      const callee = node.expression;
      const name = ts.isIdentifier(callee)
        ? callee.text
        : ts.isPropertyAccessExpression(callee)
          ? callee.name.text
          : "";
      if (name === "array" && node.arguments.length >= 1) {
        const capArg = node.arguments[1];
        const cap = capArg ? capArg.getText(sf) : "default";
        const small =
          capArg && ts.isNumericLiteral(capArg) && Number(capArg.text.replace(/_/g, "")) <= SMALL;
        const line = sf.getLineAndCharacterOfPosition(node.getStart(sf)).line;
        const window = lines.slice(Math.max(0, line - 2), line + 1).join("\n");
        if (!small && !BOUND.test(window)) hits.push({ file, line: line + 1, cap });
        // A list nobody has bounded yet must say which registered finding tracks it.
        else if (/bound:\s*UNBOUNDED/.test(window) && !/QA-\d+/.test(window))
          hits.push({ file, line: line + 1, cap: `${cap} (UNBOUNDED without a QA id)` });
      }
    }
    ts.forEachChild(node, visit);
  };
  visit(sf);
  return hits;
}

/**
 * @param {string} dir
 * @param {string[]} [out]
 * @returns {string[]}
 */
function sources(dir, out = []) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) sources(path, out);
    else if (/\.(ts|vue)$/.test(entry.name) && !/\.(test|d)\.ts$/.test(entry.name)) out.push(path);
  }
  return out;
}

/** Every unbound strict cap in the console's non-test sources. */
export function consoleUnboundedCaps() {
  const src = join(root, "apps/console/src");
  /** @type {{ file: string; line: number; cap: string }[]} */
  const hits = [];
  for (const path of sources(src)) {
    if (path.endsWith("api/decode.ts")) continue;
    let text = readFileSync(path, "utf8");
    if (path.endsWith(".vue")) {
      const m = text.match(/<script[^>]*>([\s\S]*?)<\/script>/);
      if (!m) continue;
      text = m[1] ?? "";
    }
    hits.push(...unboundedCaps(text, relative(root, path)));
  }
  return hits;
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const hits = consoleUnboundedCaps();
  for (const h of hits)
    console.error(`${h.file}:${h.line} array cap ${h.cap} has no "// bound:" comment`);
  process.exit(hits.length === 0 ? 0 : 1);
}
