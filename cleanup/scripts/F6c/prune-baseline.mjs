// Drop the request-outside-api baseline entries (rule ignores + migration-baselines.json) whose
// file no longer exists or no longer calls request*. Only touches entries outside the F6b folders.
import fs from "node:fs";
import path from "node:path";
const root = path.resolve(new URL("../../..", import.meta.url).pathname, "frontend");
const F6B = /features\/(contacts|scheduling|planning|replan|resolutions)\//;
const REQ = /\b(request|requestPage|requestPageMeta|requestWithMeta)\(/;
const gone = (rel) => {
  if (rel.includes("*") || !/src\/(features|shell)\//.test(rel)) return false;
  if (F6B.test(rel)) return false;
  const f = path.join(root, rel);
  return !fs.existsSync(f) || !REQ.test(fs.readFileSync(f, "utf8"));
};
const rule = path.join(root, "ast-grep/rules/request-outside-api.yml");
let t = fs.readFileSync(rule, "utf8");
t = t.split("\n").filter((l) => {
  const m = l.match(/^\s*"(apps\/console\/src\/[^"]+)",\s*$/);
  return !(m && gone(m[1]));
}).join("\n");
fs.writeFileSync(rule, t);
const mb = path.join(root, "ast-grep/migration-baselines.json");
let j = fs.readFileSync(mb, "utf8");
const o = JSON.parse(j);
const before = o["request-outside-api"].length;
o["request-outside-api"] = o["request-outside-api"].filter((e) => !gone(e));
fs.writeFileSync(mb, JSON.stringify(o, null, 2) + "\n");
console.log(before, "->", o["request-outside-api"].length);
