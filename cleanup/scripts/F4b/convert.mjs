// F4b step 1: `X.name ?? "Unknown spacecraft"` and `X.name?.trim() || "Unknown spacecraft"` -> craftName(X.name).
// Usage: node convert.mjs <console src dir>. Skips tests and files B2 is rewriting. Idempotent.
import { readFileSync, writeFileSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";

const SKIP = [/\.test\./, /commands\/request\/(ValueChanges|RequestBrief)\.vue$/];
const RULES = [
  [/(?<![\w$.?!\[\]])([\w$][\w$.?!\[\]]*\.name)\s*\?\?\s*(["'])Unknown spacecraft\2/g, "craftName($1)"],
  [/(?<![\w$.?!\[\]])([\w$][\w$.?!\[\]]*\.name)\??\.trim\(\)\s*\|\|\s*(["'])Unknown spacecraft\2/g, "craftName($1)"],
];

function walk(d, out = []) {
  for (const f of readdirSync(d)) {
    const p = join(d, f);
    if (statSync(p).isDirectory()) walk(p, out);
    else if (/\.(ts|vue)$/.test(f)) out.push(p);
  }
  return out;
}

export function addImport(src, names) {
  const have = (n) => new RegExp(`\\b${n}\\b[^;]*from "@/ui"`).test(src);
  const need = names.filter((n) => !have(n));
  if (!need.length) return src;
  const m = /import (?!type)\{([^}]*)\} from "@\/ui";/.exec(src);
  if (m) {
    const list = [...m[1].split(",").map((s) => s.trim()).filter(Boolean), ...need];
    return src.replace(m[0], `import { ${list.join(", ")} } from "@/ui";`);
  }
  const line = `import { ${need.join(", ")} } from "@/ui";\n`;
  const isVue = /<script/.test(src);
  if (isVue) return src.replace(/(<script[^>]*>\n)/, `$1${line}`);
  return line + src;
}

const root = process.argv[2];
let n = 0;
for (const p of walk(root)) {
  if (SKIP.some((r) => r.test(p))) continue;
  let s = readFileSync(p, "utf8");
  const before = s;
  for (const [re, rep] of RULES) s = s.replace(re, rep);
  if (s !== before) {
    s = addImport(s, ["craftName"]);
    writeFileSync(p, s);
    n++;
    console.log(p);
  }
}
console.log(n, "files");
