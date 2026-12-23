// The e2e runner (qa T2, DEC-T1-1): `pnpm test:e2e` (routine) or `pnpm test:e2e:full`. Run it from
// frontend/apps/console under `mise exec --` against a stack that is up. It runs everything except
// `scale` in one pooled invocation, then `scale` alone on one worker (its timings must not share
// the machine with other browsers), reads each invocation's test-results/budget.json, and fails
// when a run is over its wall budget (routine 3 min, full 5 min, DEC-T1-1) at the default workers.
//
//   --full                  the milestone run: all four a11y projects, scale at 500 and 1,000
//   --a11y=diagonal|full    default auto: all four when the diff touches a11y specs, the shell or the kit
//   --base=<ref>            the ref the diff is taken against (default $E2E_DIFF_BASE, $GATE_BASE, origin/develop)
//   --plan                  print the plan and stop
//   anything else           passed to the pooled `playwright test` (for example --grep or --repeat-each=3)
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { planRun, type A11yChoice } from "./support/run-plan.ts";

const RUN_BUDGET_S = { routine: 180, full: 300 } as const;
const args = process.argv.slice(2);
const flag = (name: string) => args.find((a) => a.startsWith(`--${name}=`))?.split("=")[1];
const mode = args.includes("--full") ? "full" : "routine";
const a11y = (flag("a11y") ?? "auto") as A11yChoice;
const base =
  flag("base") ?? process.env["E2E_DIFF_BASE"] ?? process.env["GATE_BASE"] ?? "origin/develop";
const passthrough = args.filter(
  (a) => !["--full", "--plan"].includes(a) && !/^--(a11y|base)=/.test(a),
);

function git(...gitArgs: string[]): string[] | null {
  const result = spawnSync("git", gitArgs, { encoding: "utf8" });
  return result.status === 0 ? result.stdout.split("\n").filter(Boolean) : null;
}
/** Paths changed on this branch since `base`, and in the working tree; null when git can't say. */
function changedFiles(): string[] | null {
  const committed = git("diff", "--name-only", `${base}...HEAD`);
  const working = git("diff", "--name-only", "HEAD");
  const untracked = git("ls-files", "--others", "--exclude-standard");
  return committed === null || working === null
    ? null
    : [...committed, ...working, ...(untracked ?? [])];
}

const plan = planRun({ mode, a11y, changed: changedFiles() });
console.log(`[e2e] ${mode} run; a11y: ${plan.a11yWhy} (diff base ${base})`);
console.log(`[e2e] pooled: ${plan.projects.join(", ")}`);
console.log(`[e2e] scale (alone, 1 worker): sizes ${plan.scale.sizes}, loads ${plan.scale.loads}`);
if (args.includes("--plan")) process.exit(0);

const playwright = "../../node_modules/.bin/playwright";
const budgetFile = "test-results/budget.json";
const runs: {
  name: string;
  wallS: number;
  status: number | null;
  why?: string;
  budget?: unknown;
}[] = [];

function invoke(name: string, playwrightArgs: string[], env: Record<string, string>): number {
  const started = Date.now();
  const result = spawnSync(playwright, ["test", ...playwrightArgs], {
    stdio: "inherit",
    env: { ...process.env, ...env },
  });
  const wallS = (Date.now() - started) / 1000;
  if (existsSync(budgetFile)) {
    const budget = JSON.parse(readFileSync(budgetFile, "utf8")) as { why?: string };
    runs.push({
      name,
      wallS,
      status: result.status,
      ...(budget.why ? { why: budget.why } : {}),
      budget,
    });
    mkdirSync("test-results-budget", { recursive: true });
    cpSync(budgetFile, `test-results-budget/${name}.json`);
  } else runs.push({ name, wallS, status: result.status });
  return result.status ?? 1;
}

const started = Date.now();
const pooled = invoke(
  "pooled",
  [...plan.projects.map((p) => `--project=${p}`), ...passthrough],
  {},
);
const scale = invoke("scale", ["--project=scale"], {
  E2E_SCALE_SIZES: plan.scale.sizes,
  E2E_SCALE_LOADS: plan.scale.loads,
});
const wallS = (Date.now() - started) / 1000;
const budgetS = RUN_BUDGET_S[mode];
// Only a run at the default workers is held to the wall budget: 2 workers under load, or a forced count, is slower by design.
const enforced = runs.every((r) => r.why === "chosen");
const over = wallS > budgetS;

mkdirSync("test-results", { recursive: true });
writeFileSync(budgetFile, `${JSON.stringify({ mode, plan, wallS, budgetS, runs }, null, 2)}\n`);
console.log(
  `\n[e2e] ${mode} run: ${wallS.toFixed(0)} s against a ${budgetS} s budget${over ? (enforced ? " OVER" : " (over; not enforced: workers were forced or reduced for load)") : ""}; pooled exit ${pooled}, scale exit ${scale}`,
);
process.exit(pooled !== 0 || scale !== 0 || (over && enforced) ? 1 : 0);
