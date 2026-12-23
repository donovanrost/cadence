import { mkdirSync, writeFileSync } from "node:fs";
import { cpus, loadavg } from "node:os";
import { join } from "node:path";
import type {
  FullConfig,
  FullResult,
  Reporter,
  TestCase,
  TestResult,
} from "@playwright/test/reporter";
import {
  chooseWorkers,
  classOf,
  judge,
  percentiles,
  relativeFile,
  BUDGET_MS,
  SCALE_WALL_BUDGET_S,
  WALL_BUDGET_S,
  type Verdict,
} from "./budget.ts";
import { skipProblem } from "./skips.ts";

type Row = Readonly<{
  project: string;
  file: string;
  title: string;
  status: TestResult["status"];
  ms: number;
  startedAt: number;
  endedAt: number;
  verdict: Verdict;
  skip: string | null;
}>;

/**
 * Prints the test-time summary (qa T1 design section 9) and writes `<outputDir>/budget.json`.
 * It fails the run for a test over budget even when the spec bypassed the budget fixture, for a
 * stale allowlist entry, for a skip with no stated reason, and (at the default workers) for a
 * project over its wall budget.
 */
export default class BudgetReporter implements Reporter {
  private readonly rows: Row[] = [];
  private config: FullConfig | null = null;
  private load1 = 0;
  private startedAt = 0;

  onBegin(config: FullConfig): void {
    this.config = config;
    this.load1 = loadavg()[0] ?? 0;
    this.startedAt = Date.now();
  }

  onTestEnd(test: TestCase, result: TestResult): void {
    const project = test.parent.project()?.name ?? "";
    const file = relativeFile(test.location.file);
    const ref = { project, file, title: test.title, tags: test.tags };
    const fixtureMs = Number(
      test.annotations.find((annotation) => annotation.type === BUDGET_MS)?.description,
    );
    const ms = Number.isFinite(fixtureMs) ? fixtureMs : result.duration;
    const skipped = result.status === "skipped";
    this.rows.push({
      project,
      file,
      title: test.title,
      status: result.status,
      ms: result.duration,
      startedAt: result.startTime.getTime(),
      endedAt: result.startTime.getTime() + result.duration,
      // A test that did not pass says its own failure; a skipped one has no time to judge.
      verdict:
        result.status === "passed"
          ? judge(ref, ms)
          : { kind: "ok", message: null, budget: classOf(project, test.tags) },
      skip: skipped ? skipProblem(test.annotations) : null,
    });
  }

  async onEnd(result: FullResult): Promise<{ status: "failed" } | undefined> {
    const workers = this.config?.workers ?? 0;
    const { why } = chooseWorkers(cpus().length, this.load1, process.env["E2E_WORKERS"]);
    const text: string[] = [];
    const failures: string[] = [];
    const projects = [...new Set(this.rows.map((row) => row.project))].sort();

    const header = `Run: workers=${workers} (${why}); load 1m at start=${this.load1.toFixed(2)}; cpus=${cpus().length}`;
    text.push("", "BUDGET-SUMMARY", header);
    text.push(
      "| Project | Tests | Wall | Median | p95 | Slowest (ms, test) | warn | fail | allowlisted |",
    );
    const summary = projects.map((project) => {
      const rows = this.rows.filter((row) => row.project === project);
      const ran = rows.filter((row) => row.status !== "skipped");
      const times = ran.map((row) => row.ms);
      const { median, p95 } = percentiles(times);
      const slowest = ran.reduce<Row | null>((a, b) => (a === null || b.ms > a.ms ? b : a), null);
      const wall = ran.length
        ? (Math.max(...ran.map((r) => r.endedAt)) - Math.min(...ran.map((r) => r.startedAt))) / 1000
        : 0;
      const count = (kind: Verdict["kind"][]) =>
        rows.filter((row) => kind.includes(row.verdict.kind)).length;
      const budgetS = wallBudget(project, rows);
      const over = budgetS !== null && wall > budgetS;
      // Wall budgets hold at the default workers only (a 2-worker or forced run is slower by design).
      if (over && why === "chosen")
        failures.push(`${project}: wall ${wall.toFixed(0)} s is over its ${budgetS} s budget`);
      text.push(
        `| ${project} | ${ran.length} | ${wall.toFixed(0)} s${budgetS === null ? "" : ` / ${budgetS} s${over ? " OVER" : ""}`} | ${median.toFixed(0)} | ${p95.toFixed(0)} | ${slowest ? `${slowest.ms.toFixed(0)} ${slowest.file}: ${slowest.title}` : "-"} | ${count(["warn"])} | ${count(["over", "over-ceiling", "stale"])} | ${count(["allowlisted"])} |`,
      );
      return { project, tests: ran.length, wallS: wall, medianMs: median, p95Ms: p95, budgetS };
    });

    for (const row of this.rows) {
      if (row.verdict.message !== null)
        failures.push(`${row.project} ${row.file}: ${row.title}: ${row.verdict.message}`);
      if (row.skip !== null)
        failures.push(
          `${row.project} ${row.file}: ${row.title}: skipped without a reason: ${row.skip}`,
        );
    }
    const warns = this.rows.filter((row) => row.verdict.kind === "warn");
    for (const row of warns)
      text.push(`warn: ${row.project} ${row.file}: ${row.title} ${row.ms.toFixed(0)} ms`);

    const skips = new Map<string, number>();
    for (const row of this.rows)
      if (row.status === "skipped") skips.set(row.project, (skips.get(row.project) ?? 0) + 1);
    const silent = this.rows.filter((row) => row.skip !== null).length;
    text.push(
      `Skips: ${[...skips].map(([p, n]) => `${p} ${n}`).join(", ") || "none"}; every skip states its reason: ${silent === 0 ? "yes" : `NO (${silent})`}`,
    );

    const wallS = (Date.now() - this.startedAt) / 1000;
    text.push(`Total wall (this invocation): ${wallS.toFixed(0)} s`);
    if (failures.length > 0) text.push("", "BUDGET FAILURES", ...failures.map((f) => `  ${f}`));
    console.log(text.join("\n"));

    const dir = this.config?.projects[0]?.outputDir;
    if (dir !== undefined) {
      mkdirSync(dir, { recursive: true });
      writeFileSync(
        join(dir, "budget.json"),
        `${JSON.stringify({ header, workers, why, load1: this.load1, wallS, summary, failures, tests: this.rows }, null, 2)}\n`,
      );
    }
    return failures.length > 0 && result.status === "passed" ? { status: "failed" } : undefined;
  }

  printsToStdio(): boolean {
    return false;
  }
}

function wallBudget(project: string, rows: readonly Row[]): number | null {
  if (project === "scale") {
    const sizes = process.env["E2E_SCALE_SIZES"] ?? "";
    return rows.length > 0 && sizes.includes("500")
      ? SCALE_WALL_BUDGET_S.full
      : SCALE_WALL_BUDGET_S.routine;
  }
  return WALL_BUDGET_S[project] ?? null;
}
