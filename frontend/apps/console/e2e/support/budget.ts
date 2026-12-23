import { OVER_BUDGET, type OverBudget } from "./budget-allowlist.ts";

/**
 * Per-test time budgets for the browser suite (qa T1 design, DEC-T1-1). A test never picks its own
 * budget: the class comes from its project, plus an `@mutate` tag. `docs/qa/targets.json`
 * `test_performance` carries the same numbers (`budget.test.ts` checks it).
 */
export type BudgetClass = "journey" | "a11y" | "scale" | "setup" | "mutate" | "crawl" | "confirm";

/** Milliseconds. Over `warn` is printed; over `fail` fails the test. */
export const BUDGETS: Readonly<Record<BudgetClass, Readonly<{ warn: number; fail: number }>>> = {
  journey: { warn: 3_000, fail: 5_000 },
  a11y: { warn: 5_000, fail: 8_000 },
  scale: { warn: 6_000, fail: 10_000 },
  setup: { warn: 1_000, fail: 5_000 },
  mutate: { warn: 10_000, fail: 20_000 },
  // DEC-D1-1: the crawler's per-visit fail budget is 20 s.
  crawl: { warn: 5_000, fail: 20_000 },
  // A confirmation visit takes 20 warm and 20 cold loads (crawl `run.sh --confirm`), D1 6.2.
  confirm: { warn: 60_000, fail: 120_000 },
};

/** Annotation the budget fixture leaves: the time it judged, in ms (the reporter prefers it). */
export const BUDGET_MS = "budget-ms";

/** The test tag for tests that write permanent state (revisions, versions); they get the mutate budget. */
export const MUTATE_TAG = "@mutate";
/** The tag of a crawl confirmation visit (20 loads); it gets the confirm budget. */
export const CONFIRM_TAG = "@confirm";

export function classOf(project: string, tags: readonly string[]): BudgetClass {
  if (tags.includes(MUTATE_TAG)) return "mutate";
  if (tags.includes(CONFIRM_TAG)) return "confirm";
  if (project === "setup") return "setup";
  if (project === "scale") return "scale";
  if (project === "crawl" || project === "crawl-prepare") return "crawl";
  if (project.startsWith("a11y-")) return "a11y";
  return "journey";
}

/**
 * Wall-clock budget per project at the default worker count, in seconds (DEC-T1-1). `scale` depends
 * on the sizes run: 1,000 only is the routine run.
 */
export const WALL_BUDGET_S: Readonly<Record<string, number>> = {
  desktop: 30,
  "desktop-serial": 15,
  "a11y-desktop-admin": 50,
  "a11y-desktop-member": 50,
  "a11y-phone-admin": 40,
  "a11y-phone-member": 40,
};
export const SCALE_WALL_BUDGET_S = { routine: 60, full: 120 } as const;
export const RUN_BUDGET_S = { routine: 180, full: 300 } as const;

export type TestRef = Readonly<{
  project: string;
  /** Path relative to `e2e/`, e.g. `scale/fleet-scale.perf.ts`. */
  file: string;
  title: string;
  tags: readonly string[];
}>;

export type Verdict = Readonly<{
  kind: "ok" | "warn" | "allowlisted" | "over" | "over-ceiling" | "stale";
  /** Why the test fails; null when it does not. */
  message: string | null;
  budget: BudgetClass;
}>;

/** The path of a spec relative to `e2e/`, for allowlist keys. */
export function relativeFile(absolute: string): string {
  const at = absolute.lastIndexOf("/e2e/");
  return at < 0 ? absolute : absolute.slice(at + "/e2e/".length);
}

export function entryFor(
  ref: TestRef,
  allowlist: readonly OverBudget[] = OVER_BUDGET,
): OverBudget | undefined {
  return allowlist.find(
    (entry) =>
      entry.project === ref.project && entry.file === ref.file && entry.title === ref.title,
  );
}

/**
 * Judges one test's time. Strict, as every known-finding list (docs/qa/strategy.md, known findings): a test with an
 * allowlist entry that now fits its class budget is `stale` and fails until the entry is removed.
 */
export function judge(
  ref: TestRef,
  ms: number,
  allowlist: readonly OverBudget[] = OVER_BUDGET,
): Verdict {
  const budget = classOf(ref.project, ref.tags);
  const { warn, fail } = BUDGETS[budget];
  const entry = entryFor(ref, allowlist);
  const seconds = (n: number) => `${(n / 1000).toFixed(1)} s`;
  if (entry !== undefined) {
    if (ms <= fail)
      return {
        kind: "stale",
        budget,
        message: `${entry.finding} is stale: this test took ${seconds(ms)}, within its ${seconds(fail)} ${budget} budget. Remove the entry from e2e/support/budget-allowlist.ts.`,
      };
    if (ms > entry.ceilingMs)
      return {
        kind: "over-ceiling",
        budget,
        message: `over its ${entry.finding} ceiling: ${seconds(ms)} > ${seconds(entry.ceilingMs)} (the known time can only get better)`,
      };
    return { kind: "allowlisted", budget, message: null };
  }
  if (ms > fail)
    return {
      kind: "over",
      budget,
      message: `over budget: ${seconds(ms)} > ${seconds(fail)} (${budget}). Make the test faster; only a finding in docs/qa/AUDIT.md puts it on the allowlist.`,
    };
  return { kind: ms > warn ? "warn" : "ok", budget, message: null };
}

/** Median and nearest-rank p95 of a list of numbers; 0 for an empty list. */
export function percentiles(values: readonly number[]): { median: number; p95: number } {
  if (values.length === 0) return { median: 0, p95: 0 };
  const sorted = [...values].sort((a, b) => a - b);
  const at = (q: number) =>
    sorted[Math.min(sorted.length - 1, Math.ceil(q * sorted.length) - 1)] ?? 0;
  return { median: at(0.5), p95: at(0.95) };
}

/**
 * The worker count: half the cores, between 2 and 3, and 2 when the machine is busy (1-minute load
 * above 0.75 x cores). `E2E_WORKERS` wins. DEC-T1-1 said 4; T2's sweep on this 8-core machine
 * (DEC-T2-1) found the knee at 3: at 4 and 6 the server is the shared part, per-test times double
 * and tests go over their budgets.
 */
export function chooseWorkers(
  cpus: number,
  load1: number,
  override: string | undefined,
): { workers: number; why: "E2E_WORKERS" | "loaded" | "chosen" } {
  const forced = Number(override);
  if (override !== undefined && override !== "" && Number.isInteger(forced) && forced > 0)
    return { workers: forced, why: "E2E_WORKERS" };
  if (load1 > 0.75 * cpus) return { workers: 2, why: "loaded" };
  return { workers: Math.min(3, Math.max(2, Math.floor(cpus / 2))), why: "chosen" };
}
