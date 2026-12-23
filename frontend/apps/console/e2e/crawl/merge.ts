// Merges test-results/crawl/visits/*.json into the crawl report (D1 section 8): the committed
// `.json` (summaries only) and readable `.md` under var/qa/crawl/, and the raw per-visit files
// (every load) under ~/qa-artifacts/crawl/<id>/, outside git (docs/qa/strategy.md). Run by run.sh with Node's
// type stripping: erasable TypeScript only.
import { execFileSync } from "node:child_process";
import {
  copyFileSync,
  existsSync,
  mkdirSync,
  readdirSync,
  readFileSync,
  writeFileSync,
} from "node:fs";
import { homedir, loadavg } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { compare, renderComparison } from "./compare.ts";
import { crawlEnv } from "./config.ts";
import { conditionOf, isAged } from "./conditions.ts";
import { CRAWL_KNOWN, forViewport } from "./known-findings.ts";
import { countsOf, SCHEMA, type Conditions, type Report, type VisitRecord } from "./record.ts";
import { compactVisit, renderMarkdown, summarise } from "./report.ts";
import { loadTargets } from "./targets.ts";

const here = dirname(fileURLToPath(import.meta.url));
const consoleDir = resolve(here, "../..");
const repo = resolve(consoleDir, "../../..");
const wallS = Number(process.argv[2] ?? "0");
const workers = Number(process.argv[3] ?? "1");
const env = crawlEnv(process.env);

const dir = join(consoleDir, "test-results/crawl/visits");
const visits: VisitRecord[] = readdirSync(dir)
  .filter((f) => f.endsWith(".json"))
  .map((f) => JSON.parse(readFileSync(join(dir, f), "utf8")) as VisitRecord)
  .sort((a, b) => (a.persona + a.id).localeCompare(b.persona + b.id));

const read = <T>(path: string): T | null =>
  existsSync(path) ? (JSON.parse(readFileSync(path, "utf8")) as T) : null;
const inventory = read<{ skipped: unknown[]; unfillable: unknown[]; condition?: string }>(
  join(consoleDir, "e2e/.crawl/inventory.json"),
) ?? { skipped: [], unfillable: [] };
const stack = read<Record<string, unknown>>(join(repo, "var/stack/measure.json"));
const preflight = read<Record<string, unknown>>(join(consoleDir, "e2e/.crawl/preflight.json"));
const loaded = loadTargets(repo);
const condition = conditionOf(stack, loaded.targets, env.condition);
const git = (args: string[]) => execFileSync("git", args, { cwd: repo, encoding: "utf8" }).trim();
const stamp = new Date()
  .toISOString()
  .replace(/[-:]/g, "")
  .replace(/\.\d+Z$/, "Z");
const text = (value: unknown, fallback: string): string =>
  typeof value === "string" || typeof value === "number" ? String(value) : fallback;
const profile = text(stack?.["profile"], "dev");
const count = text(stack?.["spacecraftCount"], "");
const label = `${env.viewport === "phone" ? "phone" : profile === "reference" ? "ref" : profile}${count}`;
const id = `crawl-${stamp}-${label}-${env.mode}`;

const conditions: Conditions = {
  condition,
  serverSpacecraft: stack === null ? null : Number(stack["spacecraftCount"] ?? 0),
  clientScaledTo: null,
  scaledEndpoints: [],
  history: text(stack?.["history"], "unknown"),
  viewport: env.viewport === "phone" ? "390x844" : "1512x1000",
  faro: env.faro,
  graded: true,
  coldLoads: env.coldLoads,
  coldClasses: env.coldClasses,
  warmLoads: env.warmLoads,
  console: preflight?.["production"] === true ? "production build" : "not confirmed as production",
};
const report: Report = {
  schema: SCHEMA,
  id,
  startedAt: new Date().toISOString(),
  wallS,
  workers,
  commit: git(["rev-parse", "--short", "HEAD"]),
  mode: env.mode,
  conditions,
  environment: {
    ...preflight,
    load1End: Math.round((loadavg()[0] ?? 0) * 100) / 100,
    workers,
    targets: { file: loaded.file, version: loaded.version, sha256: loaded.sha256 },
  },
  stack,
  counts: countsOf(visits, inventory.skipped.length, inventory.unfillable.length),
  visits,
};

const out = resolve(repo, process.env["CRAWL_OUT"] ?? "var/qa/crawl");
mkdirSync(out, { recursive: true });
const suffix = `-${label}-${env.mode}.json`;
const explicit = process.env["CRAWL_COMPARE"];
const previous =
  explicit ??
  readdirSync(out)
    .filter((f) => f.startsWith("crawl-") && f.endsWith(suffix))
    .sort()
    .map((f) => join(out, f))
    .at(-1);
const prev = previous === undefined ? null : read<Report>(previous);
const forced = process.env["CRAWL_COMPARE_FORCE"] === "1";
const comparison =
  prev === null
    ? ""
    : renderComparison(compare(report, prev, forced), previous?.split("/").pop() ?? "", forced);

const file = join(out, `${id}.json`);
// The committed report is one visit per line: readable in a diff, and about 1 kB a visit.
// The summary in the JSON keeps the keys and values; chains and slowest requests are in the .md.
const lean = (list: ReturnType<typeof summarise>["offenders"]) =>
  list.map(({ visit, persona, class: cls, check, value, limit, blame, requestId }) => ({
    visit,
    persona,
    class: cls,
    check,
    value: typeof value === "string" ? value.slice(0, 80) : value,
    limit,
    blame,
    requestId,
  }));
const full = summarise(visits);
const summary = {
  ...full,
  offenders: lean(full.offenders),
  knownFindings: lean(full.knownFindings),
};
const head = JSON.stringify({ ...report, visits: undefined }, null, 2).replace(/\n}$/, "");
writeFileSync(
  file,
  `${head},\n  "summary": ${JSON.stringify(summary)},\n  "visits": [\n${visits.map((v) => `    ${JSON.stringify(compactVisit(v))}`).join(",\n")}\n  ]\n}\n`,
);
writeFileSync(
  join(out, `${id}.md`),
  renderMarkdown(report, forViewport(CRAWL_KNOWN, env.viewport, isAged(stack)), comparison),
);

// Raw data, outside git: every load of every visit.
const raw = join(process.env["CRAWL_RAW"] ?? join(homedir(), "qa-artifacts/crawl"), id);
mkdirSync(raw, { recursive: true });
for (const f of readdirSync(dir)) copyFileSync(join(dir, f), join(raw, f));
writeFileSync(join(raw, "report-full.json"), `${JSON.stringify(report, null, 1)}\n`);
console.log(`[crawl] ${file}`);
console.log(`[crawl] raw ${raw}`);
console.log(JSON.stringify(report.counts));
