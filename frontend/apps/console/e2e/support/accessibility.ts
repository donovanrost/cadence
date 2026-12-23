import AxeBuilder from "@axe-core/playwright";
import { expect, type Page } from "@playwright/test";

type AxeViolations = Awaited<ReturnType<AxeBuilder["analyze"]>>["violations"];

interface AccessibilityOptions {
  /** CSS selectors to leave out, e.g. a third-party canvas. Prefer fixing over excluding. */
  readonly exclude?: readonly string[];
}

/**
 * axe's WCAG 2.x A/AA violations for the page as it is shown. Only violations are collected
 * (`resultTypes`), so axe does not build the node lists of every passing and inapplicable rule, and
 * legacy mode runs it in the page itself instead of finishing the run in a second blank page (the
 * console has no cross-origin frames). The rules are the same.
 */
export async function axeViolations(
  page: Page,
  exclude: readonly string[] = [],
): Promise<AxeViolations> {
  let builder = new AxeBuilder({ page })
    .withTags(["wcag2a", "wcag2aa", "wcag21a", "wcag21aa"])
    .options({ resultTypes: ["violations"] })
    .setLegacyMode(true);
  for (const selector of exclude) builder = builder.exclude(selector);
  return (await builder.analyze()).violations;
}

/**
 * Runs axe against the current page for WCAG 2.x A/AA (includes 4.5:1 text contrast).
 * Call after the screen has rendered real data, not while it is still loading.
 */
export async function expectAccessible(
  page: Page,
  options: AccessibilityOptions = {},
): Promise<void> {
  const violations = await axeViolations(page, options.exclude);
  const summary = violations.map((violation) => ({
    rule: violation.id,
    impact: violation.impact,
    help: violation.help,
    targets: violation.nodes.slice(0, 5).map((node) => node.target.join(" ")),
  }));
  expect(summary, "axe WCAG A/AA violations").toEqual([]);
}
