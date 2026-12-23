import type { Page } from "@playwright/test";

/**
 * POSTs that change nothing: opening a dashboard records a view (`.../views`), and the Add
 * spacecraft review step asks the server for a dry-run preview (`config/preview`). Any other write
 * a screen makes on its own is a visit failure.
 */
export const READ_ONLY_POSTS = /\/(dashboards\/[^/]+\/views|config\/preview)$/;

/** What on the page says "you can't see this": the step-up form, or a forbidden empty state. */
export async function pageGate(page: Page): Promise<string[]> {
  const found: string[] = [];
  const stepUp = await page.getByText("Confirm your password", { exact: true }).count();
  if (stepUp > 0) found.push("step-up");
  const forbidden = await page
    .locator("#main")
    // The two sentences ApRemote's forbidden state says (its default, and `forbidden-text` on the org panels).
    .getByText(/You don't have access to this\.|Org admins see this\./)
    .count();
  if (forbidden > 0) found.push("forbidden-text");
  return found;
}
