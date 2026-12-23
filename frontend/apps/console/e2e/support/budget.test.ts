import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vite-plus/test";
import { OVER_BUDGET, type OverBudget } from "./budget-allowlist.ts";
import {
  BUDGETS,
  chooseWorkers,
  classOf,
  judge,
  percentiles,
  relativeFile,
  type BudgetClass,
  type TestRef,
} from "./budget.ts";
import { skipProblem } from "./skips.ts";

const here = dirname(fileURLToPath(import.meta.url));
const ref = (over: Partial<TestRef> = {}): TestRef => ({
  project: "desktop",
  file: "now.e2e.ts",
  title: "shows the fleet",
  tags: [],
  ...over,
});

describe("classOf", () => {
  it.each<[string, readonly string[], BudgetClass]>([
    ["desktop", [], "journey"],
    ["desktop-serial", [], "journey"],
    ["a11y-phone-member", [], "a11y"],
    ["scale", [], "scale"],
    ["setup", [], "setup"],
    ["crawl", [], "crawl"],
    ["crawl", ["@confirm"], "confirm"],
    ["desktop-serial", ["@mutate"], "mutate"],
  ])("%s %j is %s", (project, tags, expected) => expect(classOf(project, tags)).toBe(expected));
});

describe("judge", () => {
  it("passes under warn, flags warn, fails over the budget", () => {
    expect(judge(ref(), 2_900).kind).toBe("ok");
    expect(judge(ref(), 3_100)).toMatchObject({ kind: "warn", message: null });
    expect(judge(ref(), 5_000).kind).toBe("warn");
    const over = judge(ref(), 5_001);
    expect(over.kind).toBe("over");
    expect(over.message).toContain("over budget");
  });

  it("uses the class of the project", () => {
    expect(judge(ref({ project: "a11y-desktop-admin" }), 7_000).message).toBeNull();
    expect(judge(ref({ project: "a11y-desktop-admin" }), 8_100).kind).toBe("over");
    expect(judge(ref({ tags: ["@mutate"] }), 15_000).message).toBeNull();
  });

  const entry: OverBudget = {
    finding: "QA-401",
    project: "scale",
    file: "scale/x.perf.ts",
    title: "Fleet · 500",
    ceilingMs: 40_000,
  };
  const known = ref({ project: "scale", file: "scale/x.perf.ts", title: "Fleet · 500" });

  it("lets an allowlisted test run over its budget up to its ceiling", () => {
    expect(judge(known, 33_000, [entry])).toMatchObject({ kind: "allowlisted", message: null });
  });

  it("fails an allowlisted test over its ceiling", () => {
    expect(judge(known, 41_000, [entry]).message).toContain("QA-401 ceiling");
  });

  it("fails a stale entry: the test now fits its class budget", () => {
    const verdict = judge(known, 9_000, [entry]);
    expect(verdict.kind).toBe("stale");
    expect(verdict.message).toContain("QA-401 is stale");
  });
});

describe("chooseWorkers", () => {
  it("is half the cores between 2 and 3", () => {
    expect(chooseWorkers(8, 1, undefined)).toEqual({ workers: 3, why: "chosen" });
    expect(chooseWorkers(4, 1, undefined).workers).toBe(2);
    expect(chooseWorkers(32, 1, undefined).workers).toBe(3);
    expect(chooseWorkers(2, 0, undefined).workers).toBe(2);
  });
  it("drops to 2 above 0.75 x cores of load", () => {
    expect(chooseWorkers(8, 6.1, undefined)).toEqual({ workers: 2, why: "loaded" });
    expect(chooseWorkers(8, 5.9, undefined).workers).toBe(3);
  });
  it("lets E2E_WORKERS win and ignores nonsense", () => {
    expect(chooseWorkers(8, 20, "6")).toEqual({ workers: 6, why: "E2E_WORKERS" });
    expect(chooseWorkers(8, 1, "abc").workers).toBe(3);
    expect(chooseWorkers(8, 1, "").workers).toBe(3);
  });
});

describe("percentiles", () => {
  it("takes the nearest rank", () => {
    expect(percentiles([])).toEqual({ median: 0, p95: 0 });
    expect(percentiles([5, 1, 3])).toEqual({ median: 3, p95: 5 });
    const hundred = Array.from({ length: 100 }, (_, i) => i + 1);
    expect(percentiles(hundred)).toEqual({ median: 50, p95: 95 });
  });
});

describe("relativeFile", () => {
  it("keeps the path under e2e/", () => {
    expect(relativeFile("/w/frontend/apps/console/e2e/scale/fleet-scale.perf.ts")).toBe(
      "scale/fleet-scale.perf.ts",
    );
  });
});

describe("skipProblem", () => {
  it("accepts a stated reason and refuses a silent skip", () => {
    expect(skipProblem([{ type: "skip", description: "no dashboard on this mission" }])).toBeNull();
    expect(skipProblem([{ type: "skip" }])).toContain("no reason");
    expect(skipProblem([{ type: "skip", description: "  " }])).toContain("no reason");
    expect(skipProblem([])).toContain("no skip annotation");
  });
});

describe("the allowlist", () => {
  it("names a finding in the audit ledger and a test that exists, while the ledger exists", () => {
    const root = join(here, "../../../../..");
    const audit = [join(root, "docs/qa/AUDIT.md")].find((file) => existsSync(file));
    const text = audit === undefined ? null : readFileSync(audit, "utf8");
    for (const entry of OVER_BUDGET) {
      if (text !== null) expect(text, entry.finding).toContain(`## ${entry.finding}:`);
      const spec = join(here, "..", entry.file);
      expect(existsSync(spec), entry.file).toBe(true);
      expect(readFileSync(spec, "utf8"), `${entry.file} has ${entry.title}`).toContain(entry.title);
      expect(entry.ceilingMs, entry.finding).toBeGreaterThan(BUDGETS.journey.fail);
    }
  });
});

describe("the budgets match docs/qa/targets.json", () => {
  it("per-test seconds agree", () => {
    const file = join(here, "../../../../../docs/qa/targets.json");
    if (!existsSync(file)) return;
    const targets = JSON.parse(readFileSync(file, "utf8")) as {
      test_performance: { per_test_s: Record<string, { fail: number; warn: number }> };
    };
    for (const name of [
      "journey",
      "a11y",
      "scale",
      "setup",
      "mutate",
      "crawl",
      "confirm",
    ] as const) {
      const want = targets.test_performance.per_test_s[name];
      expect(BUDGETS[name], name).toEqual({
        fail: (want?.fail ?? 0) * 1000,
        warn: (want?.warn ?? 0) * 1000,
      });
    }
  });
});
