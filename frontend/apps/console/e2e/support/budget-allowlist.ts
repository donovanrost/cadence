/** One test that is over its class budget today, because of a finding in docs/qa/AUDIT.md. */
export type OverBudget = Readonly<{
  /** The finding id; there is no entry without one (docs/qa/strategy.md, known findings). */
  finding: `QA-${number}`;
  project: string;
  /** Path relative to `e2e/`. */
  file: string;
  /** The test's own title (`testInfo.title`). */
  title: string;
  /** Today's measured worst plus 25%: the test may not get slower than the finding says. */
  ceilingMs: number;
}>;

/**
 * Strict and shrink-only. An entry whose test now fits its class budget fails the run as stale;
 * an entry whose test no longer exists fails `budget.test.ts`. The repair node for the finding
 * removes the entry. Nothing is added without a finding.
 */
export const OVER_BUDGET: readonly OverBudget[] = [];
