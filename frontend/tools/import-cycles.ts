// Runtime import cycles in the console's source, found from the import graph.
// A cycle through an api entry (`api.ts` or anything under an `api/` folder) can make a reader
// undefined at load ("read is not a function"), so none may exist. Type-only imports are erased
// at build time and are not edges. Run `node tools/import-cycles.ts [--all]` to list cycles.
import { readdir, readFile } from "node:fs/promises";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const SOURCE = /\.(?:ts|vue)$/;
const TEST = /\.(?:test|spec)\.ts$|\/__tests__\//;
const IMPORT =
  /(?:^|\n)\s*(import|export)\s+(type\s+)?([^;'"]*?)\s*from\s*["']([^"']+)["']|(?:^|\n)\s*import\s*["']([^"']+)["']/g;

export type ImportGraph = ReadonlyMap<string, readonly string[]>;

async function walk(dir: string, out: string[] = []): Promise<string[]> {
  for (const entry of await readdir(dir, { withFileTypes: true })) {
    const path = join(dir, entry.name);
    if (entry.isDirectory()) {
      if (entry.name !== "node_modules") await walk(path, out);
    } else if (SOURCE.test(entry.name) && !TEST.test(path)) out.push(path);
  }
  return out;
}

/** True when nothing remains at runtime: a `type` statement, or only `type` named bindings. */
function typeOnly(keyword: string, typeKeyword: string | undefined, clause: string): boolean {
  if (typeKeyword) return true;
  const named = /^\{([^}]*)\}$/.exec(clause.trim());
  if (!named || keyword !== "import") return false;
  const names = (named[1] ?? "")
    .split(",")
    .map((n) => n.trim())
    .filter(Boolean);
  return names.length > 0 && names.every((n) => n.startsWith("type "));
}

function resolveSpecifier(
  spec: string,
  from: string,
  srcRoot: string,
  files: ReadonlySet<string>,
): string | undefined {
  let base: string;
  if (spec.startsWith("@/")) base = join(srcRoot, spec.slice(2));
  else if (spec.startsWith(".")) base = resolve(dirname(from), spec);
  else return undefined;
  return [base, `${base}.ts`, `${base}.vue`, join(base, "index.ts")].find((c) => files.has(c));
}

/** File → the files it imports at runtime, for every non-test `.ts`/`.vue` under `srcRoot`. */
export async function importGraph(srcRoot: string): Promise<ImportGraph> {
  const files = new Set(await walk(srcRoot));
  const graph = new Map<string, string[]>();
  for (const file of files) {
    const text = await readFile(file, "utf8");
    const edges = new Set<string>();
    for (const m of text.matchAll(IMPORT)) {
      const [, keyword = "", typeKeyword, clause = "", fromSpec, bareSpec] = m;
      if (fromSpec !== undefined && typeOnly(keyword, typeKeyword, clause)) continue;
      const spec = fromSpec ?? bareSpec;
      const target = spec === undefined ? undefined : resolveSpecifier(spec, file, srcRoot, files);
      if (target && target !== file) edges.add(target);
    }
    graph.set(file, [...edges]);
  }
  return graph;
}

/** Strongly connected components of more than one node (Tarjan), each a cycle group. */
export function cycleGroups(graph: ImportGraph): string[][] {
  type State = { index: number; low: number; on: boolean };
  let counter = 0;
  const stack: string[] = [];
  const state = new Map<string, State>();
  const groups: string[][] = [];
  function visit(node: string): void {
    const s: State = { index: counter, low: counter, on: true };
    state.set(node, s);
    counter += 1;
    stack.push(node);
    for (const next of graph.get(node) ?? []) {
      const seen = state.get(next);
      if (!seen) {
        visit(next);
        s.low = Math.min(s.low, state.get(next)?.low ?? s.low);
      } else if (seen.on) s.low = Math.min(s.low, seen.index);
    }
    if (s.low === s.index) {
      const group: string[] = [];
      let member: string | undefined;
      do {
        member = stack.pop();
        if (member === undefined) break;
        const m = state.get(member);
        if (m) m.on = false;
        group.push(member);
      } while (member !== node);
      if (group.length > 1) groups.push(group);
    }
  }
  for (const node of graph.keys()) if (!state.has(node)) visit(node);
  return groups;
}

export function isApiEntry(file: string): boolean {
  return file.endsWith("/api.ts") || file.includes("/api/");
}

function relativeGroups(groups: string[][], srcRoot: string): string[][] {
  return groups.map((g) => g.map((f) => relative(srcRoot, f)).sort());
}

/** Cycle groups that include an api entry, as sorted paths relative to `srcRoot`. */
export async function apiCycles(srcRoot: string): Promise<string[][]> {
  const groups = cycleGroups(await importGraph(srcRoot)).filter((g) => g.some(isApiEntry));
  return relativeGroups(groups, srcRoot);
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const srcRoot = resolve(dirname(fileURLToPath(import.meta.url)), "../apps/console/src");
  const all = process.argv.includes("--all");
  const groups = all
    ? relativeGroups(cycleGroups(await importGraph(srcRoot)), srcRoot)
    : await apiCycles(srcRoot);
  for (const g of groups) console.log(`cycle (${g.length} files):\n  ${g.join("\n  ")}`);
  console.log(`${groups.length} cycle group(s)${all ? "" : " through api entries"}`);
}
