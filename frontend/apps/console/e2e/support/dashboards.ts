import { expect, type Locator, type Page } from "@playwright/test";
import { missionPath, openConsole } from "./console.ts";
import { DEMO } from "./env.ts";
import { ANY_STATE, waitForScreen } from "./screen.ts";

/**
 * Opening a dashboard records a view (`POST …/dashboards/:id/views`). The a11y passes are
 * read-only on real data, so the view record is aborted at the route and never reaches the
 * server (the viewer doesn't wait on it). Registered after guardReadOnly, so it logs the same way.
 */
export async function holdViewRecords(page: Page): Promise<void> {
  await page.route(/\/dashboards\/[^/]+\/views$/, async (route) => {
    if (route.request().method() !== "POST") return route.fallback();
    console.log(`a11y read-only: blocked POST ${new URL(route.request().url()).pathname}`);
    return route.abort("aborted");
  });
}

/**
 * A list screen's first row link, or null when the list is empty. Desktop lists rows in a table;
 * under 768px the directory is a row list named `rows` (DirectoryRows.vue), so look in both.
 */
export async function firstRowLink(
  page: Page,
  rest: string,
  rows = "Dashboards",
): Promise<Locator | null> {
  await openConsole(page, missionPath(rest), "domcontentloaded");
  await waitForScreen(page, undefined, ANY_STATE);
  const main = page.getByRole("main");
  const link = main
    .getByRole("table")
    .getByRole("link")
    .or(main.getByRole("list", { name: rows, exact: true }).getByRole("link"))
    .first();
  return (await link.count()) === 0 ? null : link;
}

/**
 * The path of the directory's first dashboard (the row the screen lists first), or null on a mission
 * with none. Read from the directory's own endpoint with the page's session, so no screen is loaded
 * to find it.
 */
export async function firstDashboardPath(page: Page): Promise<string | null> {
  const response = await page.request.get(
    `/api/v1/missions/${DEMO.missionId}/dashboards?sort=updated&page=1`,
  );
  expect(response.ok(), "the dashboard directory is readable").toBe(true);
  const body: unknown = await response.json();
  const rows = isRecord(body) && isRecord(body["data"]) ? body["data"]["dashboards"] : null;
  const first = Array.isArray(rows) ? (rows[0] as unknown) : null;
  if (first === null || first === undefined) return null;
  const id = isRecord(first) ? first["id"] : null;
  expect(typeof id, "a directory row has an id").toBe("string");
  return missionPath(`telemetry/dashboards/${String(id)}`);
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}
